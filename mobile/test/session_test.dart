import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tracker_mobile/api_client.dart';
import 'package:tracker_mobile/app_session.dart';
import 'package:tracker_mobile/token_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: 'storage_unavailable');
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'unavailable browser storage supports login, refresh, and logout in memory',
    () async {
      final store = TokenStore(null, true);
      var refreshes = 0;
      final api = ApiClient(
        store,
        client: MockClient((request) async {
          switch (request.url.path) {
            case '/api/auth/status':
              return http.Response('{"required":true}', 200);
            case '/api/auth/login':
            case '/api/auth/refresh':
              final refresh = request.url.path.endsWith('refresh');
              if (refresh) refreshes++;
              return http.Response(
                jsonEncode({
                  'access_token': refresh ? 'new' : 'old',
                  'refresh_token': refresh ? 'rotated' : 'original',
                  'access_expires_at': 2000000000,
                }),
                200,
              );
            case '/api/projects':
              return request.headers['Authorization'] == 'Bearer new'
                  ? http.Response('[]', 200)
                  : http.Response('{}', 401);
            case '/api/auth/logout':
              return http.Response('', 204);
            default:
              throw StateError('Unexpected endpoint');
          }
        }),
      );
      final session = AppSession(store, client: api);
      await session.restore();
      expect(session.error, isNull);
      expect(await session.signIn('test', 'test'), isNull);
      expect(session.signedIn, isTrue);
      expect(store.isPersistent, isFalse);
      await Future.wait([api.projects(), api.projects()]);
      expect(refreshes, 1);
      expect((await store.read())!.accessToken, 'new');
      // A new page starts without credentials when persistence is unavailable.
      expect(await TokenStore(null, true).read(), isNull);
      await session.signOut();
      expect(await store.read(), isNull);
      expect(session.signedIn, isFalse);
      session.dispose();
    },
  );

  test(
    'invalid login response is not mislabeled as a storage failure',
    () async {
      final store = TokenStore(null, true);
      final api = ApiClient(
        store,
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      final session = AppSession(store, client: api);
      expect(
        await session.signIn('test', 'test'),
        contains('invalid login response'),
      );
      expect(session.signedIn, isFalse);
      session.dispose();
    },
  );

  test('native secure-storage failures are not silently ignored', () async {
    await expectLater(
      TokenStore(null, false).read(),
      throwsA(isA<PlatformException>()),
    );
  });
}
