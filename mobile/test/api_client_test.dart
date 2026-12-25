import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tracker_mobile/api_client.dart';
import 'package:tracker_mobile/models.dart';
import 'test_support.dart';

const oldTokens = AuthTokens(
  accessToken: 'old',
  refreshToken: 'refresh',
  accessExpiresAt: 1,
);
void main() {
  test('history pages keep local days intact with equal timestamps', () async {
    final rows = List.generate(
      62,
      (i) => {
        'id': 62 - i,
        'title': 'Session',
        'tags': [],
        'project_id': 1,
        'start_time': i < 40
            ? '2026-04-04T12:00:00+00:00'
            : '2026-03-01T10:00:00Z',
        'end_time': '2026-04-04T13:00:00Z',
        'paused_seconds': 0,
      },
    );
    final api = ApiClient(
      MemoryTokens(),
      client: MockClient((request) async {
        final query = request.url.queryParameters;
        expect(query['project_id'], '1');
        final id = int.parse(query['before_id'] ?? '63');
        if (id == 23) expect(query['before'], rows.first['start_time']);
        return http.Response(
          jsonEncode({
            'entries': rows
                .where((r) => (r['id'] as int) < id)
                .take(int.parse(query['limit']!))
                .toList(),
          }),
          200,
        );
      }),
    );
    final first = await api.history(projectId: 1);
    expect(first.rows, hasLength(40));
    expect(first.more, isTrue);
    final second = await api.history(projectId: 1, before: first.rows.last);
    expect(second.rows, hasLength(22));
    expect(second.more, isFalse);
    expect((await api.history(projectId: 1, minimum: 50)).rows, hasLength(62));
    api.close();
  });
  test(
    'two clients retain login when another tab rotates shared tokens',
    () async {
      final store = MemoryTokens()..value = oldTokens;
      var refreshCount = 0;
      Future<http.Response> respond(http.Request request) async {
        if (request.url.path.endsWith('/refresh')) {
          refreshCount++;
          if (refreshCount > 1) return http.Response('{}', 401);
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return http.Response(
            jsonEncode({
              'access_token': 'new',
              'refresh_token': 'rotated',
              'access_expires_at': 2000000000,
            }),
            200,
          );
        }
        return request.headers['Authorization'] == 'Bearer new'
            ? http.Response('[]', 200)
            : http.Response('{}', 401);
      }

      final first = ApiClient(store, client: MockClient(respond));
      final second = ApiClient(store, client: MockClient(respond));
      await Future.wait([first.projects(), second.projects()]);
      expect(refreshCount, 2);
      expect(store.value?.refreshToken, 'rotated');
      first.close();
      second.close();
    },
  );
  test(
    'public servers work without stored credentials and correct the clock',
    () async {
      final api = ApiClient(
        MemoryTokens(),
        client: MockClient((request) async {
          expect(request.headers.containsKey('Authorization'), isFalse);
          return http.Response(
            '[]',
            200,
            headers: {'x-server-time': '1795532400000'},
          );
        }),
      );
      expect(await api.projects(), isEmpty);
      expect(
        api.serverNow.millisecondsSinceEpoch,
        closeTo(1795532400000, 1000),
      );
      api.close();
    },
  );
  test('parallel expired requests rotate credentials once and retry', () async {
    final store = MemoryTokens()..value = oldTokens;
    var refreshCount = 0;
    final api = ApiClient(
      store,
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/refresh') {
          refreshCount++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return http.Response(
            jsonEncode({
              'access_token': 'new',
              'refresh_token': 'new-refresh',
              'access_expires_at': 99,
            }),
            200,
          );
        }
        return request.headers['Authorization'] == 'Bearer new'
            ? http.Response('[]', 200)
            : http.Response('{"detail":"Expired"}', 401);
      }),
    );
    await Future.wait([api.projects(), api.projects(), api.projects()]);
    expect(refreshCount, 1);
    expect(store.value?.accessToken, 'new');
    api.close();
  });
  test('rejected refresh clears credentials and returns to login', () async {
    final store = MemoryTokens()..value = oldTokens;
    var signedOut = false;
    final api =
        ApiClient(
            store,
            client: MockClient(
              (_) async => http.Response('{"detail":"Expired"}', 401),
            ),
          )
          ..onUnauthorized = () async {
            signedOut = true;
          };
    await expectLater(api.projects(), throwsA(isA<ApiUnauthorizedException>()));
    expect(store.value, isNull);
    expect(signedOut, isTrue);
    api.close();
  });
  test(
    'offline failure preserves credentials and login reports actual error',
    () async {
      final store = MemoryTokens()..value = oldTokens;
      final offline = ApiClient(
        store,
        client: MockClient((_) async => throw http.ClientException('Offline')),
      );
      await expectLater(
        offline.projects(),
        throwsA(isA<ApiNetworkException>()),
      );
      expect(store.value, oldTokens);
      offline.close();
      final api = ApiClient(
        store,
        client: MockClient(
          (_) async =>
              http.Response('{"detail":"Invalid username or password"}', 401),
        ),
      );
      await expectLater(
        api.login('a', 'b'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.message,
            'message',
            'Invalid username or password',
          ),
        ),
      );
      api.close();
    },
  );
  test(
    'paused and finished durations exclude pauses and never go negative',
    () {
      Entry entry({String? end, String? paused, double seconds = 0}) => Entry(
        id: 1,
        title: 'Focus',
        startTime: '2026-11-24T10:00:00+03:00',
        endTime: end,
        projectId: 1,
        pausedAt: paused,
        pausedSeconds: seconds,
        tags: [],
      );
      final now = DateTime.parse('2026-11-24T12:00:00+03:00');
      expect(
        entry(
          end: '2026-11-24T11:00:00+03:00',
          seconds: 900,
        ).durationSeconds(now),
        2700,
      );
      expect(
        entry(
          paused: '2026-11-24T10:30:00+03:00',
          seconds: 300,
        ).durationSeconds(now),
        1500,
      );
      expect(entry(seconds: 600).durationSeconds(now), 6600);
      expect(entry(seconds: 10000).durationSeconds(now), 0);
    },
  );
}
