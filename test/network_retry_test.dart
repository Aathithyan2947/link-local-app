// A dropped connection (2026-12-22): "Your internet seems to be a bit wonky" stood for every
// failure, after one retry with no pause. Now a request that got no reply is tried again after a
// pause, never when that could do something twice, and the message says what went wrong.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/network/network_failure.dart';
import 'package:link_local/core/network/retry_interceptor.dart';
import 'package:link_local/core/storage/token_storage.dart';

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

String _jwt(DateTime exp) {
  String part(Map<String, dynamic> m) => base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'sub': 5, 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

/// What the connection does with each try, in order; after the list, the last one repeats.
typedef _Try = FutureOr<ResponseBody> Function(RequestOptions o);

class _Connection implements HttpClientAdapter {
  _Connection(this.tries, {this.refresh});
  final List<_Try> tries;
  final _Try? refresh;
  final log = <String>[];
  final auth = <String?>[];
  final bodies = <int>[];

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (o.path == '/auth/refresh') {
      log.add('refresh');
      return refresh!(o);
    }
    log.add('${o.method} ${o.path}');
    auth.add(o.headers['Authorization'] as String?);
    if (body != null) bodies.add((await body.toList()).fold(0, (n, c) => n + c.length));
    final sent = log.where((l) => l != 'refresh').length;
    return tries[sent <= tries.length ? sent - 1 : tries.length - 1](o);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _reply(int status, Object body) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
ResponseBody _ok(RequestOptions _) => _reply(200, {'data': 'ok'});
Never _noSignal(RequestOptions o) =>
    throw DioException.connectionError(requestOptions: o, reason: 'x', error: const SocketException('Failed host lookup: api'));
Never _cannotConnect(RequestOptions o) =>
    throw DioException.connectionTimeout(requestOptions: o, timeout: const Duration(seconds: 15));
Never _noReply(RequestOptions o) =>
    throw DioException.receiveTimeout(requestOptions: o, timeout: const Duration(seconds: 30));

const _quick = RetryPolicy(pauses: [Duration(milliseconds: 5), Duration(milliseconds: 10)]);

Dio _client(HttpClientAdapter? connection,
    {bool online = true, _Tokens? tokens, RetryPolicy policy = _quick, void Function()? onCheck}) {
  final container = ProviderContainer(overrides: [
    tokenStorageProvider.overrideWithValue(tokens ?? _Tokens()),
    retryPolicyProvider.overrideWithValue(policy),
    internetCheckProvider.overrideWithValue(() async {
      onCheck?.call();
      return online;
    }),
  ]);
  addTearDown(container.dispose);
  final dio = container.read(dioProvider);
  if (connection != null) dio.httpClientAdapter = connection;
  return dio;
}

Future<ApiException> _failure(Future<void> Function() call) async {
  try {
    await call();
  } catch (e) {
    return ApiException.from(e);
  }
  fail('it went through');
}

void main() {
  group('riding out a short drop', () {
    test('a request that never left the phone goes out again after a pause, whatever it is', () async {
      final c = _Connection([_noSignal, _cannotConnect, _ok]);
      final started = Stopwatch()..start();
      final res = await _client(c).post('/messages', data: {'content': 'hi'});
      expect(res.statusCode, 200);
      expect(c.log, ['POST /messages', 'POST /messages', 'POST /messages']);
      expect(started.elapsedMilliseconds, greaterThanOrEqualTo(15), reason: 'both pauses were waited');
    });

    test('the pauses are 1 then 3 seconds, with no new try after 20', () {
      const p = RetryPolicy();
      expect(p.pauses, const [Duration(seconds: 1), Duration(seconds: 3)]);
      expect(p.stopAfter, const Duration(seconds: 20));
    });

    test('no new try once the time is up', () async {
      final c = _Connection([
        (o) async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          return _cannotConnect(o);
        },
      ]);
      final dio = _client(c,
          policy: const RetryPolicy(pauses: [Duration(milliseconds: 1), Duration(milliseconds: 1)], stopAfter: Duration(milliseconds: 20)));
      await _failure(() => dio.get('/home'));
      expect(c.log, hasLength(1));
    });

    test("a photo can be sent again (a form can't be, as it is)", () async {
      final c = _Connection([_noSignal, _ok]);
      final res = await _client(c).post('/profiles/me/photo',
          data: FormData.fromMap({'photo': MultipartFile.fromBytes(List.filled(5000, 7), filename: 'photo.jpg')}));
      expect(res.statusCode, 200);
      expect(c.bodies, hasLength(2));
      expect(c.bodies.last, c.bodies.first);
      expect(c.bodies.last, greaterThan(5000));
    });

    test("the server's own answer to a later try is the one shown", () async {
      final c = _Connection([_noSignal, (_) => _reply(409, {'message': 'Already registered'})]);
      final e = await _failure(() => _client(c).post('/auth/register'));
      expect(e.message, 'Already registered');
      expect(e.statusCode, 409);
      expect(c.log, hasLength(2));
    });
  });

  group('sent, but no reply', () {
    test('a message or an order is never sent twice, and the member is told to check', () async {
      for (final path in ['/messages', '/orders', '/posts']) {
        final c = _Connection([_noReply, _ok]);
        final e = await _failure(() => _client(c).post(path));
        expect(c.log, ['POST $path']);
        expect(e.message, "We didn't get a reply. Check if it went through before trying again. (N3T)");
      }
    });

    test('that holds with no internet too: it may still have gone through', () async {
      final e = await _failure(() => _client(_Connection([_noReply]), online: false).post('/orders'));
      expect(e.message, startsWith("We didn't get a reply. Check if it went through"));
    });

    test('reads, PUTs and calls marked safe are sent again', () async {
      for (final call in <Future<Response> Function(Dio)>[
        (d) => d.get('/home'),
        (d) => d.put('/posts/3/like'),
        (d) => d.post('/orders/quote', options: NoReply.resend.options),
      ]) {
        final c = _Connection([_noReply, _ok]);
        expect((await call(_client(c))).statusCode, 200);
        expect(c.log, hasLength(2));
      }
    });

    test("a sign-up code isn't asked for twice (only the newest works), but trying again is fine", () async {
      final c = _Connection([_noReply]);
      final e = await _failure(() => _client(c).post('/auth/otp/request', options: NoReply.tryAgain.options));
      expect(c.log, hasLength(1));
      expect(e.message, "We didn't get a reply. Please try again. (N3T)");
    });
  });

  group('what the member is told', () {
    test('no internet', () async {
      final e = await _failure(() => _client(_Connection([_noSignal]), online: false).get('/home'));
      expect(e.message, 'No internet connection. Check your mobile data or Wi-Fi and try again. (N1D)');
      expect(e.statusCode, isNull);
    });

    test("internet works, but our server can't be reached", () async {
      final e = await _failure(() => _client(_Connection([_cannotConnect])).get('/home'));
      expect(e.message, "We can't reach Link Local right now. Please try again in a minute. (N2T)");
    });

    test('a bad certificate (usually a wrong clock) is not retried', () async {
      final c = _Connection([
        (o) => throw DioException(
            requestOptions: o, error: const HandshakeException('CERTIFICATE_VERIFY_FAILED: certificate is not yet valid')),
      ]);
      final e = await _failure(() => _client(c).post('/auth/login'));
      expect(e.message, "Couldn't connect securely. Check your phone's date and time. (N4X)");
      expect(c.log, hasLength(1));
    });

    test('the load balancer saying the server is down', () async {
      final html = ResponseBody.fromString('<html>503</html>', 503, headers: {
        Headers.contentTypeHeader: ['text/html'],
      });
      final e = await _failure(() => _client(_Connection([(_) => html])).get('/home'));
      expect(e.message, "We can't reach Link Local right now. Please try again in a minute. (N2H)");
    });

    test("a fault on the server reads plainly, and the internet isn't checked for them", () async {
      var checks = 0;
      final c = _Connection([(_) => _reply(500, {'message': 'Internal server error'})]);
      final e = await _failure(() => _client(c, onCheck: () => checks++).get('/home'));
      expect(e.message, 'Something went wrong on our side. Please try again in a minute.');
      expect(e.network, isNull);
      expect(checks, 0);
      expect(c.log, hasLength(1));
    });

    test('screens with their own wording use it when there is no reason to give', () async {
      final offline = await _failure(() => _client(_Connection([_noSignal]), online: false).post('/messages'));
      expect(errorText(offline, fallback: 'Could not send'), startsWith('No internet connection.'));
      expect(errorText(ApiException('This event is full', statusCode: 400), fallback: 'Could not send'), 'This event is full',
          reason: "the server's reason helps");
      expect(errorText(StateError('x'), fallback: 'Could not send'), 'Could not send');
    });

    test("a Dio error shown as text reads as the member's message", () {
      final before = DioException.readableStringBuilder;
      addTearDown(() => DioException.readableStringBuilder = before);
      showFriendlyDioErrors();
      final o = RequestOptions(path: '/events');
      expect('${DioException.connectionTimeout(requestOptions: o, timeout: Duration.zero)}',
          startsWith("We can't reach Link Local right now."));
      expect(
          '${DioException.badResponse(statusCode: 403, requestOptions: o, response: Response(requestOptions: o, statusCode: 403, data: {'message': 'This profile is private'}))}',
          'This profile is private');
    });

    test('the code is split off only where there is one', () {
      expect(splitFailureCode('No internet. (N1D)'), (text: 'No internet.', code: 'N1D'));
      expect(splitFailureCode('Pick a slot (10 am)'), (text: 'Pick a slot (10 am)', code: null));
    });
  });

  group('an expired login', () {
    final old = _jwt(DateTime.now().subtract(const Duration(minutes: 5)));
    final fresh = _jwt(DateTime.now().add(const Duration(minutes: 15)));

    test('renewing it rides out a drop too', () async {
      var asked = 0;
      final c = _Connection([_ok], refresh: (o) => asked++ == 0 ? _noSignal(o) : _reply(200, {'data': {'accessToken': fresh}}));
      final tokens = _Tokens(access: old, refresh: 'r');
      expect((await _client(c, tokens: tokens).get('/home')).statusCode, 200);
      expect(c.log, ['refresh', 'refresh', 'GET /home']);
      expect(c.auth, ['Bearer $fresh']);
    });

    test("when it can't be renewed for lack of a connection, that's what is said, not that the login expired", () async {
      final c = _Connection([_ok], refresh: _noSignal);
      final e = await _failure(() => _client(c, tokens: _Tokens(access: old, refresh: 'r'), online: false).get('/auth/me'));
      expect(e.message, startsWith('No internet connection.'));
      expect(e.network, isNotNull);
      expect(c.log, ['refresh', 'refresh', 'refresh'], reason: "the request itself isn't sent with the old login");
    });

    test('the same when the server refuses the old token first', () async {
      final valid = _jwt(DateTime.now().add(const Duration(minutes: 9)));
      final c = _Connection([(_) => _reply(401, {'message': 'Invalid or expired token'})], refresh: _cannotConnect);
      final e = await _failure(() => _client(c, tokens: _Tokens(access: valid, refresh: 'r')).get('/auth/me'));
      expect(e.message, startsWith("We can't reach Link Local"));
    });

    test('a refresh the server refuses still ends as a 401', () async {
      final c = _Connection([(_) => _reply(401, {'message': 'Invalid or expired token'})],
          refresh: (_) => _reply(401, {'message': 'Invalid refresh token'}));
      final e = await _failure(() => _client(c, tokens: _Tokens(access: old, refresh: 'r')).get('/auth/me'));
      expect(e.statusCode, 401);
      expect(e.network, isNull);
    });

    test('signed out during the pause: the next try carries no old login', () async {
      final tokens = _Tokens(access: fresh, refresh: 'r');
      final c = _Connection([
        (o) {
          tokens.access = null;
          return _noSignal(o);
        },
        _ok,
      ]);
      await _client(c, tokens: tokens).get('/home');
      expect(c.auth, ['Bearer $fresh', null]);
    });
  });

  // What the real network library reports for each kind of failure, on this machine's sockets.
  group('real connections', () {
    late ServerSocket server;
    late List<String> got;

    /// Answers each connection with [on]; notes the first line of each request.
    Future<String> listen(void Function(Socket s) on) async {
      got = [];
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((s) {
        s.listen((bytes) {
          got.add(latin1.decode(bytes).split('\r\n').first);
          on(s);
        }, onError: (_) {});
      });
      return 'http://127.0.0.1:${server.port}';
    }

    test('refused', () async {
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = free.port;
      await free.close();
      final e = await _failure(() => _client(null).post('http://127.0.0.1:$port/messages', data: {'a': 1}));
      expect(e.message, endsWith('(N2C)'));
    });

    test("an address that can't be looked up", () async {
      final e = await _failure(() => _client(null, online: false).get('http://nowhere.invalid/home'));
      expect(e.message, endsWith('(N1D)'));
    });

    test('dropped after a POST was sent: once only, and "check first"', () async {
      final url = await listen((s) => s.destroy());
      final e = await _failure(() => _client(null).post('$url/orders', data: {'a': 1}));
      expect(got, ['POST /orders HTTP/1.1']);
      expect(e.message, "We didn't get a reply. Check if it went through before trying again. (N3C)");
    });

    test('dropped during a GET: tried again, and it goes through', () async {
      var n = 0;
      final url = await listen((s) {
        if (n++ == 0) return s.destroy();
        s.write('HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: 13\r\nconnection: close\r\n\r\n{"data":"ok"}');
        s.close();
      });
      final res = await _client(null).get('$url/home');
      expect(res.data, {'data': 'ok'});
      expect(got, hasLength(2));
    });

    test('a server that never answers', () async {
      final url = await listen((_) {});
      final dio = _client(null)..options.receiveTimeout = const Duration(milliseconds: 200);
      final e = await _failure(() => dio.post('$url/posts', data: {'a': 1}));
      expect(got, hasLength(1));
      expect(e.message, endsWith('(N3T)'));
    });

    test('cut off while setting up the secure connection: not blamed on the clock', () async {
      final url = await listen((s) => s.destroy());
      final e = await _failure(() => _client(null).post('${url.replaceFirst('http', 'https')}/auth/login'));
      expect(e.message, "We can't reach Link Local right now. Please try again in a minute. (N2S)");
    });
  });
}
