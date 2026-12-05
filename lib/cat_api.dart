import 'dart:async';
import 'dart:convert';
import 'dart:io';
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

    final description =
        _readText(json, 'description') ?? 'Описание недоступно.';
    final shifted = _shiftedDescriptionTail.firstMatch(description);
    final height = json['height'];
    if (shifted != null && height is Map<String, dynamic>) {
      final weight = json['weight'];
      final temperament = _readText(height, 'imperial');
      final home = _readText(height, 'metric');
      final dogs = weight is Map<String, dynamic>
          ? _readText(weight, 'metric')
          : null;
      // Some TheCatAPI records have CSV columns shifted into the wrong fields.
      if (temperament != null &&
          temperament.contains(',') &&
          home != null &&
          dogs != null &&
          _dogs.hasMatch(dogs)) {
        final care = _readText(json, 'temperament');
        return Breed(
          name: name,
          description: description.substring(0, shifted.start),
          traits: {
            'Темперамент': temperament,
            'Совместимость с собаками': dogs,
            'Особенности содержания': home,
            if (care != null && !care.startsWith('Not applicable'))
              'Уход': care,
          },
        );
      }
    }

    return Breed(
      name: name,
      description: description,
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

  static const _range = r'\d+(?:\.\d+)?-\d+(?:\.\d+)?';
  static final _shiftedDescriptionTail = RegExp(
    ',(?:$_range,){8}(?:$_range|Unknown)\$',
  );
  static final _dogs = RegExp(r'\bdogs?\b', caseSensitive: false);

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

  final http.Client _client;
  final String baseUrl;
  final String _apiKey;
  final Duration timeout;

  Future<Cat> nextCat({Uri? previousPhoto}) async {
    final images = await _list('/images/search', {
      'has_breeds': '1',
      'include_breeds': '1',
      'order': 'RAND',
      'limit': '5',
    });
    for (final image in images) {
      if (previousPhoto == null ||
          Uri.tryParse(_readText(image, 'url') ?? '') != previousPhoto) {
        return _parseCat(image);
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
    final data = await _list('/breeds');
    try {
      return data.map(Breed.fromJson).toList()
        ..sort((left, right) => left.name.compareTo(right.name));
    } on FormatException {
      throw const CatApiError('Не удалось прочитать список пород.');
    }
  }

  Future<Uint8List> photo(Uri url) async {
    final response = await _photoResponse(url);
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw const CatApiError('Сервис фотографий сейчас недоступен.');
    }

    try {
      final codec = await ui.instantiateImageCodec(response.bodyBytes);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      return response.bodyBytes;
    } on Exception {
      throw const CatApiError('Не удалось открыть фото кота.');
    }
  }

  Future<http.Response> _photoResponse(Uri url) async {
    for (var hop = 0; hop < 4; hop++) {
      final response = await _get(url);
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

  Future<List<Map<String, dynamic>>> _list(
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
      return data.map(_object).toList();
    } on FormatException {
      throw const CatApiError('Не удалось прочитать ответ сервиса.');
    }
  }

  Future<http.Response> _get(Uri uri, {Map<String, String>? headers}) async {
    final abort = Completer<void>();
    try {
      // Requests carry an API key only to the configured endpoint.
      final request = http.AbortableRequest(
        'GET',
        uri,
        abortTrigger: abort.future,
      )..followRedirects = false;
      if (headers != null) request.headers.addAll(headers);
      return await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      abort.complete();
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
