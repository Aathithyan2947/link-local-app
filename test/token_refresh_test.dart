// Fewer round trips around the 15-minute access token (2026-12-05): an expired one is renewed
// before the request goes out (not after a 401), and requests that need a renewal together share
// one refresh.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/storage/token_storage.dart';

/// A JWT whose payload says it expires at [exp] (the signature isn't checked by the app).
String _jwt(DateTime exp, {String tag = 'a'}) {
  String part(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'sub': 5, 'tag': tag, 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

class _Tokens extends TokenStorage {
  _Tokens({this.access, this.refresh}) : super(const FlutterSecureStorage());
  String? access;
  String? refresh;
  @override
  Future<String?> get accessToken async => access;
  @override
  Future<String?> get refreshToken async => refresh;
  @override
  Future<void> saveAccess(String accessToken) async => access = accessToken;
}

/// The server: answers /auth/refresh with [fresh] (after [refreshDelay]), and any other path
/// with 200, or 401 when the token sent isn't [fresh] and [rejectOld] is set.
class _Server implements HttpClientAdapter {
  _Server({required this.fresh, this.rejectOld = false, this.refreshDelay = Duration.zero});
  final String fresh;
  final bool rejectOld;
  final Duration refreshDelay;
  final log = <String>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    final auth = o.headers['Authorization'] as String?;
    if (o.path == '/auth/refresh') {
      log.add('refresh');
      await Future<void>.delayed(refreshDelay);
      return _json(200, {
        'data': {'accessToken': fresh},
      });
    }
    final fresh_ = auth == 'Bearer $fresh';
    log.add('${o.method} ${o.path} ${fresh_ ? 'fresh' : auth == null ? 'none' : 'old'}');
    if (rejectOld && !fresh_) return _json(401, {'message': 'expired'});
    return _json(200, {'data': 'ok'});
  }

  ResponseBody _json(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      });

  @override
  void close({bool force = false}) {}
}

Dio _client(_Tokens tokens, _Server server) {
  final container = ProviderContainer(overrides: [tokenStorageProvider.overrideWithValue(tokens)]);
  addTearDown(container.dispose);
  return container.read(dioProvider)..httpClientAdapter = server;
}

void main() {
  final now = DateTime.now();
  final expired = _jwt(now.subtract(const Duration(minutes: 5)), tag: 'old');
  final fresh = _jwt(now.add(const Duration(minutes: 15)), tag: 'new');

  group('accessTokenExpired', () {
    test('past, or within 30 s of, its exp is expired', () {
      expect(accessTokenExpired(expired), isTrue);
      expect(accessTokenExpired(_jwt(now.add(const Duration(seconds: 10)))), isTrue, reason: 'about to expire');
      expect(accessTokenExpired(fresh), isFalse);
    });
    test("a token it can't read is left to the server", () {
      expect(accessTokenExpired('not-a-jwt'), isFalse);
      expect(accessTokenExpired('a.b.c'), isFalse);
      expect(accessTokenExpired('${base64Url.encode(utf8.encode('{}'))}.${base64Url.encode(utf8.encode('{"sub":1}'))}.s'),
          isFalse, reason: 'no exp');
    });
  });

  test('an expired token is renewed before the request: refresh, then one call (no 401 round trip)', () async {
    final tokens = _Tokens(access: expired, refresh: 'r1');
    final server = _Server(fresh: fresh, rejectOld: true);
    final res = await _client(tokens, server).get('/auth/me');
    expect(res.statusCode, 200);
    expect(server.log, ['refresh', 'GET /auth/me fresh']);
    expect(tokens.access, fresh);
  });

  test('a valid token goes straight out', () async {
    final server = _Server(fresh: fresh);
    await _client(_Tokens(access: fresh, refresh: 'r1'), server).get('/home');
    expect(server.log, ['GET /home fresh']);
  });

  test('several requests with an expired token share one refresh', () async {
    final tokens = _Tokens(access: expired, refresh: 'r1');
    final server = _Server(fresh: fresh, rejectOld: true, refreshDelay: const Duration(milliseconds: 50));
    final dio = _client(tokens, server);
    await Future.wait([dio.get('/auth/me'), dio.get('/home'), dio.get('/notifications/unread-count')]);
    expect(server.log.where((l) => l == 'refresh'), hasLength(1));
    expect(server.log.where((l) => l.endsWith(' fresh')), hasLength(3), reason: 'all three sent with the new token');
  });

  test('401s that arrive together (token rejected early) share one refresh and are retried', () async {
    // Looks valid to the phone, but the server says no (e.g. the phone's clock is behind).
    final looksValid = _jwt(now.add(const Duration(minutes: 10)), tag: 'revoked');
    final tokens = _Tokens(access: looksValid, refresh: 'r1');
    final server = _Server(fresh: fresh, rejectOld: true, refreshDelay: const Duration(milliseconds: 50));
    final dio = _client(tokens, server);
    final results = await Future.wait([dio.get('/a'), dio.get('/b'), dio.get('/c')]);
    expect(results.map((r) => r.statusCode), [200, 200, 200]);
    expect(server.log.where((l) => l == 'refresh'), hasLength(1));
  });

  test('no refresh token (signed out, or a wrong password at login): no refresh, the 401 stands', () async {
    final server = _Server(fresh: fresh, rejectOld: true);
    final dio = _client(_Tokens(), server);
    await expectLater(dio.post('/auth/login'), throwsA(isA<DioException>()));
    expect(server.log, ['POST /auth/login none']);
  });

  test('a phone clock far ahead (every token looks expired) renews early at most once a minute', () async {
    // The server still accepts the token; only the phone thinks it has expired.
    final tokens = _Tokens(access: expired, refresh: 'r1');
    final server = _Server(fresh: expired);
    final dio = _client(tokens, server);
    await dio.get('/a');
    await dio.get('/b');
    await dio.get('/c');
    expect(server.log.where((l) => l == 'refresh'), hasLength(1));
  });
}
