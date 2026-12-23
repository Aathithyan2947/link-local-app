import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'network_failure.dart';

/// How long to wait before each new try, and when to stop starting new ones.
class RetryPolicy {
  const RetryPolicy({
    this.pauses = const [Duration(seconds: 1), Duration(seconds: 3)],
    this.stopAfter = const Duration(seconds: 20),
  });
  final List<Duration> pauses;
  final Duration stopAfter;
}

final retryPolicyProvider = Provider<RetryPolicy>((_) => const RetryPolicy());

/// Rides out short connection drops: a request that got no reply is tried again after a pause,
/// unless it may have reached the server and sending it twice could do it twice ([NoReply]).
/// When it still fails, works out why, for the message the member sees ([NetworkFailure]).
class RetryInterceptor extends Interceptor {
  RetryInterceptor(this._dio, {required this.isOnline, this.policy = const RetryPolicy()});
  final Dio _dio;
  final Future<bool> Function() isOnline;
  final RetryPolicy policy;

  static const _timer = 'retryTimer';
  static const _retrying = 'retrying';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra[_timer] ??= Stopwatch()..start();
    // A file can take a while to go up on mobile data, and the server stores it before answering.
    if (options.data is FormData) {
      options
        ..sendTimeout = const Duration(minutes: 3)
        ..receiveTimeout = const Duration(seconds: 60);
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final request = err.requestOptions;
    // The tries below come back through here; they're counted by the loop that sent them.
    if (TransportError.of(err) == null || request.extra[_retrying] == true) return handler.next(err);
    request.extra[_retrying] = true;
    final timer = request.extra[_timer] as Stopwatch?;
    var last = err;
    for (final pause in policy.pauses) {
      if (!_maySendAgain(last) || (timer != null && timer.elapsed > policy.stopAfter)) break;
      await Future<void>.delayed(pause);
      if (request.cancelToken?.isCancelled ?? false) break;
      try {
        return handler.resolve(await _dio.fetch(againOf(request)));
      } on DioException catch (e) {
        last = e;
        if (TransportError.of(e) == null) return handler.next(e); // it got through: the server's own answer
      } catch (_) {
        break; // couldn't be sent again as it was
      }
    }
    request.extra[_retrying] = false;
    final problem = TransportError.of(last);
    if (problem != null) {
      NetworkFailure.explain(problem, request, online: await _online(problem)).attachTo(last.requestOptions);
    }
    handler.next(last);
  }

  static bool _maySendAgain(DioException e) {
    final t = TransportError.of(e);
    if (t == null || t.cause == FailureCause.certificate) return false;
    return !t.sent || NoReply.of(e.requestOptions) == NoReply.resend;
  }

  Future<bool> _online(TransportError t) async => t.cause == FailureCause.certificate || await isOnline();
}

/// [request], ready to go out once more: signed with the login at the time it's sent, and with
/// its files rewound (a form can be sent only once).
RequestOptions againOf(RequestOptions request) {
  request.headers.remove('Authorization');
  final data = request.data;
  if (data is FormData) request.data = data.clone();
  return request;
}
