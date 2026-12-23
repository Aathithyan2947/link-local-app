import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Why a request got no usable reply, as the member is told.
enum FailureKind {
  offline('N1', 'No internet connection. Check your mobile data or Wi-Fi and try again.'),
  unreachable('N2', "We can't reach Link Local right now. Please try again in a minute."),
  noReply('N3', "We didn't get a reply. Please try again."),

  /// The request may have been carried out, so sending it again could do it twice.
  noReplyCheckFirst('N3', "We didn't get a reply. Check if it went through before trying again."),
  insecure('N4', "Couldn't connect securely. Check your phone's date and time.");

  const FailureKind(this.code, this.text);
  final String code;
  final String text;
}

/// What went wrong underneath; its letter ends the code shown with the message, so a screenshot
/// from a tester says what happened.
enum FailureCause {
  lookup('D'), // the server's address couldn't be looked up (DNS)
  timeout('T'),
  dropped('C'), // the connection was refused or broke
  handshake('S'), // cut off while setting up the secure connection (some blocks look like this)
  certificate('X'),
  gateway('H'); // the load balancer answered that the server is down (502, 503, 504)

  const FailureCause(this.letter);
  final String letter;
}

/// How a request failed on its way: why, and whether it may have reached the server ([sent]).
class TransportError {
  const TransportError(this.cause, {required this.sent});
  final FailureCause cause;
  final bool sent;

  /// Null when [e] isn't a connection problem (the server answered, or the request was cancelled).
  static TransportError? of(DioException e) {
    if (e.response != null) return null;
    final error = e.error;
    return switch (e.type) {
      DioExceptionType.connectionTimeout => const TransportError(FailureCause.timeout, sent: false),
      DioExceptionType.connectionError =>
        TransportError(_isLookup(error) ? FailureCause.lookup : FailureCause.dropped, sent: false),
      DioExceptionType.badCertificate => const TransportError(FailureCause.certificate, sent: false),
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout =>
        const TransportError(FailureCause.timeout, sent: true),
      DioExceptionType.unknown => switch (error) {
          HandshakeException() => TransportError(
              '$error'.contains('CERTIFICATE_VERIFY_FAILED') ? FailureCause.certificate : FailureCause.handshake,
              sent: false),
          SocketException() when _isLookup(error) => const TransportError(FailureCause.lookup, sent: false),
          IOException() => const TransportError(FailureCause.dropped, sent: true),
          _ => null,
        },
      _ => null,
    };
  }

  static bool _isLookup(Object? error) => error is SocketException && error.message.contains('host lookup');
}

/// What to do when a request went out but no reply came back, so it may or may not have been
/// carried out.
enum NoReply {
  /// Sending it twice changes nothing: it's sent again without asking.
  resend,

  /// Not sent again by the app, but the member can simply try again.
  tryAgain,

  /// Repeating it could do it twice (a message, an order): the member checks first.
  checkFirst;

  static const _key = 'onNoReply';

  /// Request options for a call that isn't its method's default (see [of]).
  Options get options => Options(extra: {_key: this});

  /// Reads, and the API's PUTs (each sets a value), are safe to send again; anything else isn't
  /// unless its call says so.
  static NoReply of(RequestOptions r) =>
      r.extra[_key] as NoReply? ??
      (const {'GET', 'HEAD', 'PUT'}.contains(r.method.toUpperCase()) ? resend : checkFirst);
}

/// A failure worked out for the member.
class NetworkFailure {
  const NetworkFailure(this.kind, this.cause);
  final FailureKind kind;
  final FailureCause cause;

  static const _key = 'networkFailure';

  /// e.g. "No internet connection. … (N1D)"
  String get message => '${kind.text} (${kind.code}${cause.letter})';

  /// Kept with the request, where [of] finds it for the message.
  void attachTo(RequestOptions r) => r.extra[_key] = this;

  /// What was worked out for [e], or the best that can be said without checking the internet.
  /// Null when it wasn't a connection problem.
  static NetworkFailure? of(DioException e) {
    if (e.response == null) {
      if (e.requestOptions.extra[_key] case final NetworkFailure known) return known;
    }
    final status = e.response?.statusCode;
    // Our server always answers in JSON; these without it come from the load balancer.
    if (const {502, 503, 504}.contains(status) && e.response?.data is! Map) {
      return const NetworkFailure(FailureKind.unreachable, FailureCause.gateway);
    }
    final t = TransportError.of(e);
    return t == null ? null : explain(t, e.requestOptions, online: true);
  }

  static NetworkFailure explain(TransportError t, RequestOptions r, {required bool online}) {
    final checkFirst = t.sent && NoReply.of(r) == NoReply.checkFirst;
    final kind = switch (t.cause) {
      FailureCause.certificate => FailureKind.insecure,
      _ when checkFirst => FailureKind.noReplyCheckFirst,
      _ when !online => FailureKind.offline,
      _ => t.sent ? FailureKind.noReply : FailureKind.unreachable,
    };
    return NetworkFailure(kind, t.cause);
  }
}

/// Splits a message into its text and the code at its end, if it has one.
({String text, String? code}) splitFailureCode(String message) {
  final m = RegExp(r'^(.*) \((N\d[A-Z])\)$', dotAll: true).firstMatch(message);
  return m == null ? (text: message, code: null) : (text: m[1]!, code: m[2]);
}

/// Whether the phone has working internet, asked only after a request to our server failed: a
/// fetch of Google's empty connectivity page, as Android itself does. Nothing about the member
/// is sent. One answer serves every request that fails around the same time.
class InternetCheck {
  static final _page = Uri.parse('https://www.gstatic.com/generate_204');
  static const _reuseFor = Duration(seconds: 10);

  Future<bool>? _answer;
  DateTime? _askedAt;

  Future<bool> call() {
    final asked = _askedAt;
    if (_answer == null || asked == null || DateTime.now().difference(asked) > _reuseFor) {
      _askedAt = DateTime.now();
      _answer = _ask();
    }
    return _answer!;
  }

  Future<bool> _ask() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final request = await client.getUrl(_page);
      final response = await request.close().timeout(const Duration(seconds: 3));
      // A Wi-Fi sign-in page answers with something else.
      return response.statusCode == 204;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}

final internetCheckProvider = Provider<Future<bool> Function()>((_) => InternetCheck().call);
