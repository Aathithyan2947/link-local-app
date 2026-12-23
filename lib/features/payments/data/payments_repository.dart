import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/network/network_failure.dart';
import 'payment_charge.dart';

/// What the app opens checkout with: Razorpay's order and public key, or the mock gateway.
class PaymentCheckout {
  const PaymentCheckout({
    required this.gateway,
    required this.keyId,
    required this.orderId,
    required this.name,
    this.description,
    this.prefill = const {},
  });

  factory PaymentCheckout.fromJson(Map<String, dynamic> j) => PaymentCheckout(
        gateway: j['gateway'] as String,
        keyId: j['keyId'] as String,
        orderId: j['orderId'] as String,
        name: (j['name'] as String?) ?? 'LinkLocal',
        description: j['description'] as String?,
        prefill: {
          for (final e in ((j['prefill'] as Map?) ?? const {}).entries)
            if (e.value is String && (e.value as String).isNotEmpty) '${e.key}': e.value as String,
        },
      );

  /// `razorpay` or `mock` (no money moves: local and test servers).
  final String gateway;
  final String keyId;
  final String orderId;
  final String name;
  final String? description;
  final Map<String, String> prefill;

  bool get isMock => gateway == 'mock';
}

/// A payment the server started for an order, a paid event or a paid group
/// (`/payments/intents`). The server works out the amount.
class PaymentIntent {
  const PaymentIntent({
    required this.id,
    required this.status,
    required this.amountPaise,
    this.refundedPaise = 0,
    this.failureReason,
    this.checkout,
  });

  factory PaymentIntent.fromJson(Map<String, dynamic> j) => PaymentIntent(
        id: (j['id'] as num).toInt(),
        status: j['status'] as String,
        amountPaise: (j['amountPaise'] as num).toInt(),
        refundedPaise: (j['refundedPaise'] as num?)?.toInt() ?? 0,
        failureReason: j['failureReason'] as String?,
        checkout: j['checkout'] is Map ? PaymentCheckout.fromJson((j['checkout'] as Map).cast<String, dynamic>()) : null,
      );

  final int id;

  /// created → processing → paid | refunded | partially_refunded; or failed (can be paid again) | expired.
  final String status;
  final int amountPaise;
  final int refundedPaise;
  final String? failureReason;

  /// Only while the payment can still be made.
  final PaymentCheckout? checkout;

  double get amount => amountPaise / 100;

  /// The money arrived but the order, event or group couldn't take it any more (it filled up,
  /// was cancelled, the amount changed): the server refunds it.
  bool get notApplied => failureReason?.startsWith('Not applied') ?? false;

  /// Paid and recorded on the order, event or group.
  bool get isPaid => (status == 'paid' || status == 'partially_refunded') && !notApplied;

  /// Recorded on the server, one way or the other: nothing more for the app to do.
  bool get isSettled => isPaid || notApplied || status == 'refunded';

  /// Why the server couldn't apply it, without the "Not applied: " prefix.
  String? get notAppliedReason => notApplied ? failureReason!.replaceFirst(RegExp(r'^Not applied:\s*'), '') : null;
}

class PaymentsRepository {
  PaymentsRepository(this._dio);
  final Dio _dio;

  /// Starts (or picks up) the payment for [charge].
  Future<PaymentIntent> start(PaymentCharge charge) async {
    final res = await _dio.post('/payments/intents', data: {
      'purpose': charge.purpose,
      'entityId': charge.entityId,
      if (charge.couponCode != null && charge.couponCode!.isNotEmpty) 'couponCode': charge.couponCode,
    }, options: NoReply.tryAgain.options); // nothing is charged yet
    return PaymentIntent.fromJson(res.data['data'] as Map<String, dynamic>);
  }

  /// Tells the server checkout finished; it checks the payment with Razorpay before recording it.
  Future<PaymentIntent> verify(int id, {required String orderId, String paymentId = '', String? signature}) async {
    final res = await _dio.post('/payments/intents/$id/verify', data: {
      'gatewayOrderId': orderId,
      'gatewayPaymentId': paymentId,
      'signature': ?signature,
    }, options: NoReply.resend.options); // the server records a payment once, however often it's told
    return PaymentIntent.fromJson(res.data['data'] as Map<String, dynamic>);
  }

  Future<PaymentIntent> fetch(int id) async {
    final res = await _dio.get('/payments/intents/$id');
    return PaymentIntent.fromJson(res.data['data'] as Map<String, dynamic>);
  }
}

final paymentsRepositoryProvider = Provider<PaymentsRepository>((ref) => PaymentsRepository(ref.watch(dioProvider)));
