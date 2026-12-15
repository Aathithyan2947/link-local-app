import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// What Razorpay checkout reported when it closed.
sealed class CheckoutResult {
  const CheckoutResult();
}

class CheckoutSucceeded extends CheckoutResult {
  const CheckoutSucceeded({required this.paymentId, required this.orderId, required this.signature});
  final String paymentId;
  final String orderId;
  final String signature;
}

class CheckoutFailed extends CheckoutResult {
  const CheckoutFailed({required this.cancelled, this.message});

  /// The person closed checkout themselves.
  final bool cancelled;

  /// Razorpay's description of what went wrong, when it gave one.
  final String? message;
}

/// Opens the payment sheet. A seam so tests can stand in for the native plugin.
abstract class CheckoutLauncher {
  Future<CheckoutResult> open(Map<String, dynamic> options);
}

/// Razorpay Standard Checkout through razorpay_flutter.
class RazorpayCheckoutLauncher implements CheckoutLauncher {
  @override
  Future<CheckoutResult> open(Map<String, dynamic> options) {
    final razorpay = Razorpay();
    final done = Completer<CheckoutResult>();
    void finish(CheckoutResult r) {
      if (!done.isCompleted) done.complete(r);
    }

    razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse r) {
      final paymentId = r.paymentId, orderId = r.orderId, signature = r.signature;
      finish(paymentId == null || orderId == null || signature == null
          ? const CheckoutFailed(cancelled: false)
          : CheckoutSucceeded(paymentId: paymentId, orderId: orderId, signature: signature));
    });
    razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse r) {
      final message = _describe(r.message);
      final cancelled = r.code == Razorpay.PAYMENT_CANCELLED || (r.message ?? '').contains('payment_cancelled');
      finish(CheckoutFailed(cancelled: cancelled, message: message));
    });
    // External wallets aren't offered; treat one as backing out.
    razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse _) => finish(const CheckoutFailed(cancelled: true)));
    razorpay.open(options);
    return done.future.whenComplete(razorpay.clear);
  }

  /// Android sends Razorpay's error body as JSON; iOS sends the description itself.
  static String? _describe(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final j = jsonDecode(raw);
      final description = j is Map ? (j['error'] is Map ? j['error']['description'] : j['description']) : null;
      if (description is String && description.isNotEmpty) return description;
    } catch (_) {
      // Not JSON: already a description.
    }
    return raw;
  }
}

final checkoutLauncherProvider = Provider<CheckoutLauncher>((ref) => RazorpayCheckoutLauncher());
