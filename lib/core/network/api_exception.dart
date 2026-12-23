import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'network_failure.dart';

/// Normalised API error with a user-presentable message.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.details, this.code, this.network, this.isGeneric = false});

  /// Shown when there is nothing better to say. No reason from a bug in the app or a fault in the
  /// server ever reaches the member: it means nothing to them.
  static const somethingWrong = 'Something went wrong. Please try again.';
  static const serverFault = 'Something went wrong on our side. Please try again in a minute.';

  final String message;
  final int? statusCode;
  final Object? details;

  /// The server's stable name for the error, when it sends one (e.g. [addressProofRequired]).
  final String? code;

  /// Set when the request got no usable reply; [message] then says why (no internet, server
  /// unreachable, …).
  final NetworkFailure? network;

  /// [message] says nothing about what happened, so a screen's own words are better.
  final bool isGeneric;

  /// The member must upload an address proof first (BUG-084).
  static const addressProofRequired = 'ADDRESS_PROOF_REQUIRED';

  factory ApiException.fromDio(DioException e) {
    final network = NetworkFailure.of(e);
    if (network != null) {
      return ApiException(network.message, statusCode: e.response?.statusCode, network: network);
    }
    final response = e.response;
    if (response != null) {
      final data = response.data;
      final status = response.statusCode ?? 0;
      if (status >= 500) return ApiException(serverFault, statusCode: status, isGeneric: true);
      String? message;
      Object? details;
      String? code;
      if (data is Map) {
        details = data['details'];
        if (data['code'] is String) code = data['code'] as String;
        if (data['message'] is String) message = data['message'] as String;
        // Prefer a specific field-level validation reason (e.g. "Please enter a valid
        // email address") over a generic "Validation failed".
        final fieldMsg = _firstFieldError(details);
        if (fieldMsg != null) message = fieldMsg;
      }
      return ApiException(message ?? somethingWrong,
          statusCode: status, details: details, code: code, isGeneric: message == null);
    }
    return ApiException(somethingWrong, isGeneric: true);
  }

  /// Whatever a repository threw, as an [ApiException] — some repositories pass Dio's errors
  /// through unconverted.
  factory ApiException.from(Object e) {
    if (e is ApiException) return e;
    if (e is DioException) return ApiException.fromDio(e);
    // Not from the server: a fault in the app. Its text is for us, so it goes to the log.
    debugPrint('Unexpected error: $e');
    return ApiException(somethingWrong, isGeneric: true);
  }

  /// Each field the server rejected, with its message (zod `fieldErrors`).
  Map<String, String> get fieldErrors {
    final d = details;
    if (d is! Map) return const {};
    return {for (final key in d.keys) '$key': ?fieldError('$key')};
  }

  /// The server's message for one field (zod `fieldErrors`), so a form can show it under
  /// that field instead of a generic banner. Null when the server didn't flag the field.
  String? fieldError(String field) {
    final d = details;
    if (d is Map) {
      final v = d[field];
      if (v is List && v.isNotEmpty && v.first is String) return v.first as String;
      if (v is String && v.isNotEmpty) return v;
    }
    return null;
  }

  /// Pulls the first human-readable message out of a zod `flatten().fieldErrors`-shaped
  /// details map (`{ email: ["..."], password: ["..."] }`).
  static String? _firstFieldError(Object? details) {
    if (details is Map) {
      for (final v in details.values) {
        if (v is List && v.isNotEmpty && v.first is String) return v.first as String;
        if (v is String && v.isNotEmpty) return v;
      }
    }
    return null;
  }

  @override
  String toString() => message;
}

/// What to tell the member when [error] stopped something: the connection problem, or the reason
/// the server gave ("This event is full"). With neither, [fallback] ("Could not join event").
/// Use this, never `'$error'`, which can be a developer's text.
String errorText(Object error, {String? fallback}) {
  final e = ApiException.from(error);
  return e.isGeneric ? fallback ?? e.message : e.message;
}

/// Many repositories let Dio's errors through, and some screens show an error as text: this
/// makes that text the member's message instead of Dio's own wording.
void showFriendlyDioErrors() => DioException.readableStringBuilder = (e) => ApiException.fromDio(e).message;
