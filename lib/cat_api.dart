import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

class Breed {
  const Breed({
    required this.name,
    required this.description,
    required this.traits,
  });

  factory Breed.fromJson(Map<String, dynamic> json) {
    final name = _readText(json, 'name');
    if (name == null) throw const FormatException('Missing breed name');

    return Breed(
      name: name,
      description: _readText(json, 'description') ?? 'Описание недоступно.',
      traits: {
        for (final (label, key) in const [
          ('Происхождение', 'origin'),
          ('Темперамент', 'temperament'),
          ('Продолжительность жизни', 'life_span'),
          ('Группа пород', 'breed_group'),
        ])
          if (_readText(json, key) case final String value) label: value,
      },
    );
  }

  final String name;
  final String description;
  final Map<String, String> traits;
}

class Cat {
  const Cat({required this.photoUrl, required this.breed});

  final Uri photoUrl;
  final Breed breed;
}

class CatApiError implements Exception {
  const CatApiError(this.message);

  final String message;
}

class _BodyTimeout extends CatApiError {
  const _BodyTimeout(super.message);
}

class CatApi {
  CatApi({
    http.Client? client,
    this.baseUrl = const String.fromEnvironment(
      'CAT_API_BASE_URL',
      defaultValue: _defaultBaseUrl,
    ),
    String apiKey = const String.fromEnvironment('CAT_API_KEY'),
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client(),
       _apiKey = apiKey.trim();

  static const _defaultBaseUrl = 'https://api.thecatapi.com/v1';
  static const _breedPageSize = 5;
  static const _photoChunkSize = 8 * 1024;
  static const _smallPhotoChunkSize = 1024;
  static const _bodyTimeout = Duration(seconds: 7);
  static const _parallelTransfers = 4;
  static const _maxPhotoSize = 8 * 1024 * 1024;
  static final _contentRange = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');

  final http.Client _client;
  final String baseUrl;
  final String _apiKey;
  final Duration timeout;
  int _catalogPageSize = _breedPageSize;
  int _imageChunkSize = _photoChunkSize;

  Future<Cat> nextCat({Uri? previousPhoto}) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final (images, _) = await _list('/images/search', {
        'has_breeds': '1',
        'include_breeds': '1',
        'order': 'RAND',
        'limit': '1',
      });
      for (final image in images) {
        if (previousPhoto == null ||
            Uri.tryParse(_readText(image, 'url') ?? '') != previousPhoto) {
          return _parseCat(image);
        }
      }
    }
    throw const CatApiError('Сервис пока не вернул нового кота.');
  }

  Cat _parseCat(Map<String, dynamic> image) {
    final breeds = image['breeds'];
    if (breeds is! List || breeds.isEmpty) {
      throw const CatApiError('Для этого кота не указана порода.');
    }

    final photoUrl = Uri.tryParse(_readText(image, 'url') ?? '');
    if (photoUrl == null ||
        photoUrl.scheme != 'https' ||
        !photoUrl.hasAuthority) {
      throw const CatApiError('Кот пришёл без доступного фото.');
    }
    try {
      return Cat(
        photoUrl: photoUrl,
        breed: Breed.fromJson(_object(breeds.first)),
      );
    } on FormatException {
      throw const CatApiError('Для этого кота не удалось прочитать породу.');
    }
  }

  Future<List<Breed>> breeds() async {
    try {
      return await _readBreeds(_catalogPageSize);
    } on _BodyTimeout {
      if (_catalogPageSize == 1) rethrow;
      _catalogPageSize = 1;
      return _readBreeds(_catalogPageSize);
    }
  }

  Future<List<Breed>> _readBreeds(int pageSize) async {
    final (data, total) = await _breedPage(0, pageSize);
    if (total != null && total > data.length) {
      final pageCount = (total / data.length).ceil();
      for (var start = 1; start < pageCount; start += _parallelTransfers) {
        final count = min(_parallelTransfers, pageCount - start);
        final pages = await Future.wait(
          List.generate(
            count,
            (offset) => _breedPage(start + offset, pageSize),
          ),
        );
        for (final (items, _) in pages) {
          data.addAll(items);
        }
      }
    }

    try {
      return data.map(Breed.fromJson).toList()
        ..sort((left, right) => left.name.compareTo(right.name));
    } on FormatException {
      throw const CatApiError('Не удалось прочитать список пород.');
    }
  }

  Future<(List<Map<String, dynamic>>, int?)> _breedPage(
    int page,
    int pageSize,
  ) {
    return _list('/breeds', {'limit': '$pageSize', 'page': '$page'});
  }

  Future<Uint8List> photo(Uri url) async {
    final bytes = await _downloadPhoto(url);
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      return bytes;
    } on Exception {
      throw const CatApiError('Не удалось открыть фото кота.');
    }
  }

  Future<Uint8List> _downloadPhoto(Uri url) async {
    try {
      return await _photoBytes(url, _imageChunkSize);
    } on _BodyTimeout {
      if (_imageChunkSize == _smallPhotoChunkSize) rethrow;
      _imageChunkSize = _smallPhotoChunkSize;
      return _photoBytes(url, _imageChunkSize);
    }
  }

  Future<Uint8List> _photoBytes(Uri url, int chunkSize) async {
    final first = await _photoResponse(url, 0, chunkSize - 1);
    if (first.statusCode == 200 && first.bodyBytes.isNotEmpty) {
      return first.bodyBytes;
    }

    final total = _readPhotoRange(first, 0, chunkSize - 1);
    if (total > _maxPhotoSize) {
      throw const CatApiError('Фото слишком большое для загрузки.');
    }
    final bytes = BytesBuilder(copy: false)..add(first.bodyBytes);
    final etag = first.headers['etag'];

    for (var start = bytes.length; start < total;) {
      final count = min(
        _parallelTransfers,
        ((total - start) / chunkSize).ceil(),
      );
      final chunks = await Future.wait(
        List.generate(count, (offset) async {
          final from = start + offset * chunkSize;
          final to = min(total - 1, from + chunkSize - 1);
          final chunk = await _photoResponse(url, from, to);
          if (_readPhotoRange(chunk, from, to) != total ||
              (etag != null && chunk.headers['etag'] != etag)) {
            throw const CatApiError('Фото изменилось во время загрузки.');
          }
          return chunk.bodyBytes;
        }),
      );
      for (final chunk in chunks) {
        bytes.add(chunk);
      }
      start = bytes.length;
    }
    return bytes.takeBytes();
  }

  int _readPhotoRange(http.Response response, int start, int end) {
    final range = _contentRange.firstMatch(
      response.headers['content-range'] ?? '',
    );
    if (response.statusCode == 206 && range != null) {
      final from = int.tryParse(range.group(1) ?? '');
      final to = int.tryParse(range.group(2) ?? '');
      final total = int.tryParse(range.group(3) ?? '');
      if (from == start &&
          total != null &&
          to != null &&
          to == min(total - 1, end) &&
          to >= start &&
          response.bodyBytes.length == to - start + 1) {
        return total;
      }
    }
    throw const CatApiError('Сервис фотографий вернул неполное фото.');
  }

  Future<http.Response> _photoResponse(Uri url, int start, int end) async {
    for (var hop = 0; hop < 4; hop++) {
      final response = await _getPhotoRange(url, start, end);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }

      final location = response.headers['location'];
      final redirect = location == null ? null : Uri.tryParse(location);
      final target = redirect == null ? null : url.resolveUri(redirect);
      if (target == null ||
          target == url ||
          target.scheme != 'https' ||
          target.host.isEmpty) {
        break;
      }
      url = target;
    }
    throw const CatApiError('Не удалось получить фото по безопасному адресу.');
  }

  Future<http.Response> _getPhotoRange(Uri url, int start, int end) async {
    final smallRange = end - start < _smallPhotoChunkSize;
    final headers = {
      'range': 'bytes=$start-$end',
      'accept-encoding': 'identity',
    };
    try {
      return await _get(url, headers: headers, freshConnection: smallRange);
    } on _BodyTimeout {
      if (!smallRange) rethrow;
      return _get(url, headers: headers, freshConnection: true);
    }
  }

  Future<(List<Map<String, dynamic>>, int?)> _list(
    String path, [
    Map<String, String>? query,
  ]) async {
    final base = Uri.tryParse(baseUrl);
    if (base == null || base.scheme != 'https' || base.host.isEmpty) {
      throw const CatApiError('Для сервера нужен корректный HTTPS-адрес.');
    }
    if (base.host == 'api.thecatapi.com' && _apiKey.isEmpty) {
      throw const CatApiError('Для работы с TheCatAPI нужен ключ доступа.');
    }

    final uri = base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}$path',
      queryParameters: query,
    );
    final response = await _get(
      uri,
      freshConnection: query?['limit'] == '1',
      headers: {if (_apiKey.isNotEmpty) 'x-api-key': _apiKey},
    );
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const CatApiError(
        'Сервис отклонил запрос. Проверьте ключ доступа.',
      );
    }
    if (response.statusCode == 429) {
      throw const CatApiError(
        'Сервис получил слишком много запросов. Повторите позже.',
      );
    }
    if (response.statusCode != 200) {
      throw const CatApiError('Сервис сейчас недоступен. Попробуйте ещё раз.');
    }
    if (response.bodyBytes.isEmpty) {
      throw const CatApiError('Сервис вернул пустой ответ.');
    }

    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! List) throw const FormatException('Expected list');
      if (data.isEmpty) throw const CatApiError('Сервис вернул пустой список.');
      final total = int.tryParse(response.headers['pagination-count'] ?? '');
      return (data.map(_object).toList(), total);
    } on FormatException {
      throw const CatApiError('Не удалось прочитать ответ сервиса.');
    }
  }

  Future<http.Response> _get(
    Uri uri, {
    Map<String, String>? headers,
    bool freshConnection = false,
  }) async {
    final abort = Completer<void>();
    var awaitingBody = false;
    try {
      // Requests carry an API key only to the configured endpoint.
      final request =
          http.AbortableRequest('GET', uri, abortTrigger: abort.future)
            ..followRedirects = false
            // A stalled connection also affected its next small response on Android.
            ..persistentConnection = !freshConnection;
      if (headers != null) request.headers.addAll(headers);
      final response = await _client.send(request).timeout(timeout);
      awaitingBody = true;
      final bodyTimeout = timeout < _bodyTimeout ? timeout : _bodyTimeout;
      return await http.Response.fromStream(response).timeout(bodyTimeout);
    } on TimeoutException {
      abort.complete();
      if (awaitingBody) {
        if (headers?.containsKey('range') ?? false) {
          throw const _BodyTimeout(
            'Фото не скачалось до конца. Попробуйте ещё раз.',
          );
        }
        throw const _BodyTimeout(
          'Сервис начал ответ, но не передал данные вовремя.',
        );
      }
      throw const CatApiError('Сервис долго не отвечает. Попробуйте ещё раз.');
    } on TlsException {
      throw const CatApiError('Не удалось установить защищённое соединение.');
    } on http.ClientException {
      throw const CatApiError('Не удалось подключиться. Проверьте интернет.');
    }
  }

  void close() => _client.close();
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('Expected JSON object');
}

String? _readText(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) return null;
  return value.trim();
}
