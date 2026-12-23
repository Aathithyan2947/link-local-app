import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../storage/token_storage.dart';
import 'network_failure.dart';
import 'retry_interceptor.dart';

/// The server is always running, so these only need to cover a slow connection.
BaseOptions _baseOptions() => BaseOptions(
      baseUrl: AppConfig.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
      contentType: 'application/json',
    );

/// Provides a configured [Dio] instance with retry, auth + refresh interceptors.
final dioProvider = Provider<Dio>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);
  final isOnline = ref.watch(internetCheckProvider);
  final policy = ref.watch(retryPolicyProvider);
  RetryInterceptor retries(Dio dio) => RetryInterceptor(dio, isOnline: isOnline, policy: policy);

  final dio = Dio(_baseOptions());

  final refresher = _Refresher(dio, tokenStorage, retries);

  dio.interceptors.add(retries(dio));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        var token = await tokenStorage.accessToken;
        // The access token lasts 15 minutes, so most launches start with an expired one. Renew
        // it before sending rather than after a 401: one round trip instead of two.
        if (token != null && token.isNotEmpty && accessTokenExpired(token) && refresher.mayRenewEarly) {
          final renewal = await refresher.refresh();
          // No connection: say so, instead of sending an expired login for the server to refuse.
          if (renewal.failure case final failure?) return handler.reject(_failedFor(options, failure));
          if (renewal.renewed) token = await tokenStorage.accessToken;
        }
        if (token != null && token.isNotEmpty) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        handler.next(options);
      },
      onError: (error, handler) async {
        // Attempt a single refresh on 401, then retry the original request. A token renewed
        // while this request was out is simply used; otherwise one refresh is shared by every
        // request that failed together.
        if (error.response?.statusCode == 401 &&
            error.requestOptions.extra['retried'] != true) {
          final req = error.requestOptions;
          final current = await tokenStorage.accessToken;
          final sentWith = req.headers['Authorization'];
          final renewedMeanwhile =
              sentWith != null && current != null && current.isNotEmpty && sentWith != 'Bearer $current';
          final renewal = renewedMeanwhile ? const _Renewal(renewed: true) : await refresher.refresh();
          if (renewal.failure case final failure?) return handler.next(_failedFor(req, failure));
          if (renewal.renewed) {
            req.extra['retried'] = true;
            try {
              final response = await dio.fetch(againOf(req));
              return handler.resolve(response);
            } on DioException catch (e) {
              return handler.next(e);
            } catch (_) {
              // fall through
            }
          }
        }
        handler.next(error);
      },
    ),
  );

  return dio;
});

/// Whether [jwt]'s `exp` is past, or within [leeway]. A token that can't be read counts as not
/// expired: the server decides, and a 401 still renews it.
bool accessTokenExpired(String jwt, {Duration leeway = const Duration(seconds: 30), DateTime? now}) {
  final parts = jwt.split('.');
  if (parts.length != 3) return false;
  try {
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
    final exp = payload is Map ? payload['exp'] : null;
    if (exp is! num) return false;
    final expiry = DateTime.fromMillisecondsSinceEpoch((exp * 1000).round(), isUtc: true);
    return !(now ?? DateTime.now()).toUtc().add(leeway).isBefore(expiry);
  } catch (_) {
    return false;
  }
}

/// [request], failed for the reason its login renewal did.
DioException _failedFor(RequestOptions request, DioException renewal) {
  NetworkFailure.of(renewal)?.attachTo(request);
  return DioException(requestOptions: request, type: renewal.type, error: renewal.error, message: renewal.message);
}

/// How a token refresh went: [failure] is set when the server couldn't be reached to ask, which
/// says nothing about the login.
class _Renewal {
  const _Renewal({this.renewed = false, this.failure});
  final bool renewed;
  final DioException? failure;
}

/// One token refresh at a time: requests that need one together share it.
class _Refresher {
  _Refresher(this._dio, this._storage, this._retries);
  final Dio _dio;
  final TokenStorage _storage;
  final RetryInterceptor Function(Dio dio) _retries;
  Future<_Renewal>? _inFlight;
  DateTime? _lastRenewed;

  /// Renewing before sending trusts the phone's clock. If it's far ahead, every fresh token
  /// already looks expired; renewing early at most once a minute keeps that from refreshing on
  /// every request (the 401 path still covers it).
  bool get mayRenewEarly =>
      _inFlight != null || _lastRenewed == null || DateTime.now().difference(_lastRenewed!) > const Duration(minutes: 1);

  Future<_Renewal> refresh() => _inFlight ??= _tryRefresh().then((r) {
        if (r.renewed) _lastRenewed = DateTime.now();
        return r;
      }).whenComplete(() => _inFlight = null);

  Future<_Renewal> _tryRefresh() async {
    final refresh = await _storage.refreshToken;
    if (refresh == null || refresh.isEmpty) return const _Renewal();
    try {
      final raw = Dio(_baseOptions())
        // The same transport as the app's own client (so tests can answer it too).
        ..httpClientAdapter = _dio.httpClientAdapter;
      raw.interceptors.add(_retries(raw));
      final res =
          await raw.post('/auth/refresh', data: {'refreshToken': refresh}, options: NoReply.resend.options);
      final access = res.data['data']?['accessToken'] as String?;
      if (access != null) {
        await _storage.saveAccess(access);
        return const _Renewal(renewed: true);
      }
    } on DioException catch (e) {
      if (NetworkFailure.of(e) != null) return _Renewal(failure: e);
    } catch (_) {}
    return const _Renewal();
  }
}
