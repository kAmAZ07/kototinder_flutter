import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kototinder/cat_api.dart';
import 'package:kototinder/main.dart';

const _breed = Breed(
  name: 'Siamese',
  description: 'Chatty and curious.',
  traits: {
    'Происхождение': 'Thailand',
    'Темперамент': 'Curious',
    'Продолжительность жизни': '12–15',
  },
);

final _cat = Cat(
  photoUrl: Uri.parse('https://images.example.test/cat.png'),
  breed: _breed,
);

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
  '/x8AAwMCAO+aN1sAAAAASUVORK5CYII=',
);

class _FeedApi extends CatApi {
  _FeedApi() : super(client: MockClient((_) async => http.Response('', 500)));

  Future<Cat> Function() next = () async => _cat;
  int feedCalls = 0;
  int breedCalls = 0;

  @override
  Future<Cat> nextCat({Uri? previousPhoto}) {
    feedCalls++;
    return next();
  }

  @override
  Future<Uint8List> photo(Uri url) async => _png;

  @override
  Future<List<Breed>> breeds() async {
    breedCalls++;
    return [_breed];
  }
}

class _StalledBodyClient extends http.BaseClient {
  final cancelled = Completer<void>();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final abortable = request as http.AbortableRequest;
    final body = StreamController<List<int>>();
    abortable.abortTrigger?.then((_) {
      cancelled.complete();
      body.close();
    });
    return http.StreamedResponse(body.stream, 200);
  }
}

Finder _key(String value) => find.byKey(ValueKey(value));

void _hasLikes(int likes) {
  expect(
    find.descendant(of: _key('like_counter'), matching: find.text('$likes')),
    findsOneWidget,
  );
}

void main() {
  test('breed details recover valid traits from shifted TheCatAPI fields', () {
    final breed = Breed.fromJson({
      'name': 'Fixture breed',
      'description': 'Small, athletic cat.,6-9,15-23,5-8,13-20,4-9,1.8-4,3-7,1.4-3.2,12-15',
      'life_span': '1',
      'temperament': 'Not applicable - wild animal',
      'height': {
        'imperial': 'Active, Independent, Athletic',
        'metric': 'Requires an experienced owner.',
      },
      'weight': {'imperial': '4', 'metric': 'May not be safe with dogs.'},
    });

    expect(breed.description, 'Small, athletic cat.');
    expect(breed.traits, {
      'Темперамент': 'Active, Independent, Athletic',
      'Совместимость с собаками': 'May not be safe with dogs.',
      'Особенности содержания': 'Requires an experienced owner.',
    });
  });

  testWidgets('like is consumed once and Back preserves the current photo', (
    tester,
  ) async {
    final api = _FeedApi();
    addTearDown(api.close);
    await tester.pumpWidget(KototinderApp(api: api));
    await tester.pumpAndSettle();
    final card = _key('cat_card');
    final initialPhoto = tester
        .widget<Image>(find.descendant(of: card, matching: find.byType(Image)))
        .image;

    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.text(_breed.description), findsOneWidget);
    expect(tester.widget<Image>(find.byType(Image)).image, initialPhoto);
    await tester.pageBack();
    await tester.pumpAndSettle();
    _hasLikes(0);
    expect(
      tester
          .widget<Image>(
            find.descendant(of: card, matching: find.byType(Image)),
          )
          .image,
      initialPhoto,
    );
    expect(api.feedCalls, 1);

    final waiting = Completer<Cat>();
    api.next = () => waiting.future;
    await tester.tap(_key('like_button'));
    await tester.tap(_key('like_button'));
    await tester.tap(_key('dislike_button'));
    await tester.pump();
    expect(api.feedCalls, 2);
    _hasLikes(1);

    waiting.complete(_cat);
    await tester.pumpAndSettle();
    await tester.drag(card, const Offset(-180, 0));
    await tester.pumpAndSettle();
    expect(api.feedCalls, 3);
    _hasLikes(1);

    await tester.drag(card, const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(api.feedCalls, 4);
    _hasLikes(2);

    await tester.tap(_key('dislike_button'));
    await tester.pumpAndSettle();
    expect(api.feedCalls, 5);
    _hasLikes(2);
  });

  testWidgets('retry keeps the like count and the loaded catalog', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 570);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final api = _FeedApi();
    addTearDown(api.close);
    await tester.pumpWidget(KototinderApp(api: api));
    await tester.pumpAndSettle();

    await tester.tap(_key('breeds_tab'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_breed.name));
    await tester.pumpAndSettle();
    expect(find.text(_breed.description), findsOneWidget);
    expect(find.textContaining('Thailand'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Коты'));
    await tester.pumpAndSettle();
    api.next = () async => throw const CatApiError('Нет сети.');
    await tester.ensureVisible(_key('like_button'));
    await tester.tap(_key('like_button'));
    await tester.pumpAndSettle();
    expect(find.text('Нет сети.'), findsOneWidget);
    _hasLikes(1);

    api.next = () async => _cat;
    await tester.tap(_key('retry_button'));
    await tester.pumpAndSettle();
    expect(_key('cat_card'), findsOneWidget);
    _hasLikes(1);

    await tester.tap(_key('breeds_tab'));
    await tester.pumpAndSettle();
    expect(api.breedCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposing the screen ignores a late result', (tester) async {
    final waiting = Completer<Cat>();
    final api = _FeedApi()..next = () => waiting.future;
    addTearDown(api.close);
    await tester.pumpWidget(KototinderApp(api: api));
    await tester.pumpWidget(const SizedBox.shrink());
    waiting.complete(_cat);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('API maps failed responses and timeout to user-facing errors', () async {
    final cases = [
      (403, '', 'ключ доступа'),
      (503, '', 'недоступен'),
      (200, '[]', 'пустой список'),
      (200, '[{"breeds":[]}]', 'не указана порода'),
    ];
    for (final (status, body, message) in cases) {
      final api = CatApi(
        baseUrl: 'https://api.example.test/v1/',
        apiKey: 'fixture-key',
        client: MockClient((request) async {
          expect(request.url.path, '/v1/images/search');
          expect(request.url.queryParameters['has_breeds'], '1');
          expect(request.headers['x-api-key'], 'fixture-key');
          return http.Response(body, status);
        }),
      );
      addTearDown(api.close);
      await expectLater(
        api.nextCat(),
        throwsA(
          isA<CatApiError>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
    }

    final delayed = Completer<http.Response>();
    final api = CatApi(
      baseUrl: 'https://api.example.test/v1',
      timeout: const Duration(milliseconds: 5),
      client: MockClient((_) => delayed.future),
    );
    addTearDown(api.close);
    await expectLater(
      api.breeds(),
      throwsA(
        isA<CatApiError>().having(
          (e) => e.message,
          'message',
          contains('долго'),
        ),
      ),
    );
    delayed.complete(http.Response('[]', 200));
  });

  test('API skips the previously displayed photo in a random batch', () async {
    final api = CatApi(
      baseUrl: 'https://api.example.test/v1',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode([
            {
              'url': _cat.photoUrl.toString(),
              'breeds': [
                {'name': _breed.name},
              ],
            },
            {
              'url': 'https://images.example.test/next.png',
              'breeds': [
                {'name': 'Abyssinian'},
              ],
            },
          ]),
          200,
        ),
      ),
    );
    addTearDown(api.close);
    final next = await api.nextCat(previousPhoto: _cat.photoUrl);
    expect(next.breed.name, 'Abyssinian');
    expect(next.photoUrl, isNot(_cat.photoUrl));
  });

  test(
    'API reports a missing key, lost network and an invalid photo',
    () async {
      final noKey = CatApi(
        client: MockClient((_) async => throw StateError('Unexpected request')),
      );
      addTearDown(noKey.close);
      await expectLater(
        noKey.nextCat(),
        throwsA(
          isA<CatApiError>().having(
            (error) => error.message,
            'message',
            contains('нужен ключ'),
          ),
        ),
      );

      final api = CatApi(
        baseUrl: 'https://api.example.test/v1',
        client: MockClient((request) async {
          if (request.url == _cat.photoUrl) {
            return http.Response('broken image', 200);
          }
          throw http.ClientException('Network unavailable');
        }),
      );
      addTearDown(api.close);
      await expectLater(
        api.breeds(),
        throwsA(
          isA<CatApiError>().having(
            (error) => error.message,
            'message',
            contains('интернет'),
          ),
        ),
      );
      await expectLater(
        api.photo(_cat.photoUrl),
        throwsA(
          isA<CatApiError>().having(
            (error) => error.message,
            'message',
            contains('открыть фото'),
          ),
        ),
      );
    },
  );

  test('photo redirects stay on HTTPS and carry no API key', () async {
    final cdn = Uri.parse('https://cdn.example.test/photo.png');
    final requests = <Uri>[];
    final api = CatApi(
      apiKey: 'fixture-key',
      client: MockClient((request) async {
        expect(request.headers, isNot(contains('x-api-key')));
        requests.add(request.url);
        final destination = request.url == _cat.photoUrl
            ? cdn.toString()
            : 'http://cdn.example.test/photo.png';
        return http.Response('', 302, headers: {'location': destination});
      }),
    );
    addTearDown(api.close);
    await expectLater(api.photo(_cat.photoUrl), throwsA(isA<CatApiError>()));
    expect(requests, [_cat.photoUrl, cdn]);
  });

  test(
    'a stalled response body is cancelled after HTTP headers arrive',
    () async {
      final client = _StalledBodyClient();
      final api = CatApi(
        client: client,
        baseUrl: 'https://api.example.test/v1',
        timeout: const Duration(milliseconds: 5),
      );
      addTearDown(api.close);
      await expectLater(api.breeds(), throwsA(isA<CatApiError>()));
      await client.cancelled.future.timeout(const Duration(seconds: 1));
    },
  );
}
