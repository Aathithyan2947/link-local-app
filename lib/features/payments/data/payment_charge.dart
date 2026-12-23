import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import 'payments_repository.dart';
import 'razorpay_checkout.dart';

/// What is being paid for. The server works out the amount (the order's next payment, the
/// event's or group's fee after any coupon), so one payment flow serves orders, paid groups and
/// paid events alike.
class PaymentCharge {
  const PaymentCharge(this.purpose, this.entityId, {this.couponCode});

  /// `order`, `event` or `group`.
  final String purpose;
  final int entityId;
  final String? couponCode;
}

/// Pays an order's amount due (the advance first, then the balance).
PaymentCharge orderCharge(int orderId) => PaymentCharge('order', orderId);

/// Pays a paid group's joining fee; the backend makes the user a member only once it's paid.
PaymentCharge groupCharge(int groupId) => PaymentCharge('group', groupId);

/// Pays a paid event's fee; the backend adds the attendee only once it's paid.
PaymentCharge eventCharge(int eventId) => PaymentCharge('event', eventId);

enum PaymentOutcome {
  /// Paid and recorded.
  paid,

  /// The person closed checkout; nothing was taken.
  cancelled,

  /// The payment didn't go through; trying again may work.
  failed,

  /// Paid, but it couldn't be applied any more (full, cancelled…), so it's being refunded.
  refunded,

  /// Checkout finished but the bank hasn't confirmed yet; the server finishes it on its own.
  pending,
}

class PaymentResult {
  const PaymentResult(this.outcome, {this.message, this.amount});
  final PaymentOutcome outcome;
  final String? message;

  /// What the server charged, once known.
  final double? amount;
}

/// Razorpay checkout's names for the app's payment methods.
const _checkoutMethods = {'upi': 'upi', 'card': 'card', 'net_banking': 'netbanking'};

/// How long to wait for the bank after checkout closes, before calling it pending.
const _confirmTries = 8;
const _confirmGap = Duration(seconds: 2);

/// One payment, start to finish: the server starts it and works out the amount, Razorpay
/// checkout takes the money (the mock gateway just says yes), and the server checks it with
/// Razorpay before recording it. Never throws.
Future<PaymentResult> runPayment(WidgetRef ref, PaymentCharge charge, {required String method}) async {
  final repo = ref.read(paymentsRepositoryProvider);
  try {
    var intent = await repo.start(charge);
    if (!intent.isSettled) {
      final checkout = intent.checkout;
      if (checkout == null) {
        intent = await _awaitSettled(repo, intent);
      } else if (checkout.isMock) {
        intent = await repo.verify(intent.id, orderId: checkout.orderId);
      } else {
        final result = await ref.read(checkoutLauncherProvider).open({
          'key': checkout.keyId,
          'order_id': checkout.orderId,
          'amount': intent.amountPaise,
          'currency': 'INR',
          'name': checkout.name,
          'description': ?checkout.description,
          'prefill': {...checkout.prefill, 'method': ?_checkoutMethods[method]},
          'theme': {'color': '#0E7C4F'},
        });
        switch (result) {
          case CheckoutFailed(:final cancelled, :final message):
            return PaymentResult(cancelled ? PaymentOutcome.cancelled : PaymentOutcome.failed,
                message: message, amount: intent.amount);
          case CheckoutSucceeded(:final paymentId, :final orderId, :final signature):
            try {
              intent = await repo.verify(intent.id, orderId: orderId, paymentId: paymentId, signature: signature);
              intent = await _awaitSettled(repo, intent);
            } catch (e) {
              // The money may be taken: losing the connection now isn't a failed payment. The
              // server records it on its own (Razorpay tells it), so nobody should pay again.
              if (ApiException.from(e).network == null) rethrow;
              return PaymentResult(PaymentOutcome.pending, amount: intent.amount);
            }
        }
      }
    }
    return _resultOf(intent);
  } catch (e) {
    return PaymentResult(PaymentOutcome.failed, message: ApiException.from(e).message);
  }
}

/// Polls the server for a short while; the webhook or reconciliation records late payments.
Future<PaymentIntent> _awaitSettled(PaymentsRepository repo, PaymentIntent intent) async {
  for (var i = 0; i < _confirmTries && !intent.isSettled && intent.status != 'failed'; i++) {
    await Future<void>.delayed(_confirmGap);
    intent = await repo.fetch(intent.id);
  }
  return intent;
}

PaymentResult _resultOf(PaymentIntent intent) {
  if (intent.isPaid) return PaymentResult(PaymentOutcome.paid, amount: intent.amount);
  if (intent.notApplied || intent.status == 'refunded') {
    return PaymentResult(PaymentOutcome.refunded, message: intent.notAppliedReason, amount: intent.amount);
  }
  if (intent.status == 'failed') {
    return PaymentResult(PaymentOutcome.failed, message: intent.failureReason, amount: intent.amount);
  }
  return PaymentResult(PaymentOutcome.pending, amount: intent.amount);
}
