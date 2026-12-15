import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../storage/token_storage.dart';

/// Provides a configured [Dio] instance with auth + refresh interceptors.
final dioProvider = Provider<Dio>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);

  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.apiBaseUrl,
      // Generous timeouts so the first request can ride out a hosted backend
      // cold-start (free tiers can take ~30-60s to wake from idle).
      connectTimeout: const Duration(seconds: 45),
      receiveTimeout: const Duration(seconds: 60),
      contentType: 'application/json',
    ),
  );

  final refresher = _Refresher(dio, tokenStorage);

  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        var token = await tokenStorage.accessToken;
        // The access token lasts 15 minutes, so most launches start with an expired one. Renew
        // it before sending rather than after a 401: one round trip instead of two.
        if (token != null && token.isNotEmpty && accessTokenExpired(token) && refresher.mayRenewEarly) {
          if (await refresher.refresh()) token = await tokenStorage.accessToken;
        }
        if (token != null && token.isNotEmpty) {
          options.headers['Authorization'] = 'Bearer $token';
        }
        handler.next(options);
      },
      onError: (error, handler) async {
        // Cold-start tolerance: retry once on a connection/timeout error so the
        // first request after the backend wakes from idle doesn't surface as a failure.
        if ((error.type == DioExceptionType.connectionTimeout ||
                error.type == DioExceptionType.receiveTimeout ||
                error.type == DioExceptionType.connectionError) &&
            error.requestOptions.extra['timeoutRetried'] != true) {
          final req = error.requestOptions;
          req.extra['timeoutRetried'] = true;
          try {
            final response = await dio.fetch(req);
            return handler.resolve(response);
          } catch (_) {
            // fall through to surface the original error
          }
        }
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
          final refreshed = renewedMeanwhile || await refresher.refresh();
          if (refreshed) {
            req.extra['retried'] = true;
            final newToken = await tokenStorage.accessToken;
            req.headers['Authorization'] = 'Bearer $newToken';
            try {
              final response = await dio.fetch(req);
              return handler.resolve(response);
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

/// One token refresh at a time: requests that need one together share it.
class _Refresher {
  _Refresher(this._dio, this._storage);
  final Dio _dio;
  final TokenStorage _storage;
  Future<bool>? _inFlight;
  DateTime? _lastRenewed;

  /// Renewing before sending trusts the phone's clock. If it's far ahead, every fresh token
  /// already looks expired; renewing early at most once a minute keeps that from refreshing on
  /// every request (the 401 path still covers it).
  bool get mayRenewEarly =>
      _inFlight != null || _lastRenewed == null || DateTime.now().difference(_lastRenewed!) > const Duration(minutes: 1);

  Future<bool> refresh() => _inFlight ??= _tryRefresh(_dio, _storage).then((ok) {
        if (ok) _lastRenewed = DateTime.now();
        return ok;
      }).whenComplete(() => _inFlight = null);
}

Future<bool> _tryRefresh(Dio dio, TokenStorage storage) async {
  final refresh = await storage.refreshToken;
  if (refresh == null || refresh.isEmpty) return false;
  try {
    final raw = Dio(BaseOptions(
      baseUrl: AppConfig.apiBaseUrl,
      connectTimeout: const Duration(seconds: 45),
      receiveTimeout: const Duration(seconds: 60),
    ))
      // The same transport as the app's own client (so tests can answer it too).
      ..httpClientAdapter = dio.httpClientAdapter;
    final res = await raw.post('/auth/refresh', data: {'refreshToken': refresh});
    final access = res.data['data']?['accessToken'] as String?;
    if (access != null) {
      await storage.saveAccess(access);
      return true;
    }
  } catch (_) {}
  return false;
}
