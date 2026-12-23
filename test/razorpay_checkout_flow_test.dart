import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/network/network_failure.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/payments/data/payment_charge.dart';
import 'package:link_local/features/payments/data/payments_repository.dart';
import 'package:link_local/features/payments/data/razorpay_checkout.dart';
import 'package:link_local/features/payments/presentation/payment_failed_screen.dart';
import 'package:link_local/features/payments/presentation/payment_method_screen.dart';
import 'package:link_local/features/payments/presentation/payment_notice_screen.dart';
import 'package:link_local/features/payments/presentation/payment_success_screen.dart';

PaymentIntent _intent(String status, {String gateway = 'razorpay', String? reason, int amount = 25000}) => PaymentIntent(
      id: 9,
      status: status,
      amountPaise: amount,
      failureReason: reason,
      checkout: status == 'created' || status == 'failed'
          ? PaymentCheckout(
              gateway: gateway,
              keyId: gateway == 'mock' ? 'mock' : 'rzp_test_key',
              orderId: 'order_1',
              name: 'LinkLocal',
              description: 'Order #12',
              prefill: const {'contact': '+919800000001', 'email': 'a@b.in'},
            )
          : null,
    );

/// Answers like the backend's /payments/intents endpoints.
class _Server implements PaymentsRepository {
  _Server({required this.started, this.verified, this.fetched = const []});
  PaymentIntent started;
  PaymentIntent? verified;
  List<PaymentIntent> fetched;
  final starts = <PaymentCharge>[];
  final verifies = <Map<String, String?>>[];
  int fetches = 0;
  /// Thrown instead of answering verify, when set.
  Object? verifyError;

  @override
  Future<PaymentIntent> start(PaymentCharge charge) async {
    starts.add(charge);
    return started;
  }

  @override
  Future<PaymentIntent> verify(int id, {required String orderId, String paymentId = '', String? signature}) async {
    verifies.add({'orderId': orderId, 'paymentId': paymentId, 'signature': signature});
    if (verifyError != null) throw verifyError!;
    return verified!;
  }

  @override
  Future<PaymentIntent> fetch(int id) async => fetched[(fetches++).clamp(0, fetched.length - 1)];
}

/// Stands in for Razorpay's sheet: answers each open with the next scripted result.
class _Sheet implements CheckoutLauncher {
  _Sheet(this.results);
  final List<CheckoutResult> results;
  final opened = <Map<String, dynamic>>[];

  @override
  Future<CheckoutResult> open(Map<String, dynamic> options) async {
    opened.add(options);
    return results[opened.length - 1];
  }
}

const _ok = CheckoutSucceeded(paymentId: 'pay_1', orderId: 'order_1', signature: 'sig');

/// Opens the payment flow from a caller screen and returns what the flow popped with.
Future<List<bool?>> _open(WidgetTester tester, _Server server, _Sheet sheet) async {
  final results = <bool?>[];
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      paymentsRepositoryProvider.overrideWithValue(server),
      checkoutLauncherProvider.overrideWithValue(sheet),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => results.add(await Navigator.of(context).push<bool>(MaterialPageRoute(
              builder: (_) => PaymentMethodScreen(charge: orderCharge(12), total: 250),
            ))),
            child: const Text('Pay'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Pay'));
  await tester.pumpAndSettle();
  return results;
}

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.text('Next'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a Razorpay payment is verified with its signature and reported as paid', (tester) async {
    final server = _Server(started: _intent('created'), verified: _intent('paid'));
    final sheet = _Sheet([_ok]);
    final results = await _open(tester, server, sheet);
    await tester.tap(find.text('Net Banking'));
    await tester.pump();
    await _next(tester);

    expect(server.starts.single.purpose, 'order');
    expect(server.starts.single.entityId, 12);
    final options = sheet.opened.single;
    expect(options['key'], 'rzp_test_key');
    expect(options['order_id'], 'order_1');
    expect(options['amount'], 25000);
    expect((options['prefill'] as Map)['method'], 'netbanking', reason: 'checkout opens on the chosen method');
    expect((options['prefill'] as Map)['contact'], '+919800000001');
    expect(server.verifies.single, {'orderId': 'order_1', 'paymentId': 'pay_1', 'signature': 'sig'});

    expect(find.byType(PaymentSuccessScreen), findsOneWidget);
    expect(find.text('₹250'), findsOneWidget, reason: "the server's amount");
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('losing the connection after paying is "being confirmed", not a failed payment', (tester) async {
    const lost = NetworkFailure(FailureKind.noReply, FailureCause.timeout);
    final server = _Server(started: _intent('created'))..verifyError = ApiException(lost.message, network: lost);
    await _open(tester, server, _Sheet([_ok]));
    await _next(tester);
    expect(server.verifies, hasLength(1));
    expect(find.byType(PaymentNoticeScreen), findsOneWidget);
    expect(find.byType(PaymentFailedScreen), findsNothing, reason: 'it would invite paying twice');
  });

  testWidgets('a payment the server refuses to verify is still a failure', (tester) async {
    final server = _Server(started: _intent('created'))
      ..verifyError = ApiException('The payment could not be verified', statusCode: 400);
    await _open(tester, server, _Sheet([_ok]));
    await _next(tester);
    expect(find.byType(PaymentFailedScreen), findsOneWidget);
  });

  testWidgets('closing checkout keeps the method screen and records nothing', (tester) async {
    final server = _Server(started: _intent('created'));
    final results = await _open(tester, server, _Sheet([const CheckoutFailed(cancelled: true)]));
    await _next(tester);
    expect(find.byType(PaymentMethodScreen), findsOneWidget);
    expect(find.text('Payment cancelled'), findsOneWidget);
    expect(server.verifies, isEmpty);
    expect(results, isEmpty, reason: 'still on the method screen');
  });

  testWidgets("a declined payment shows Razorpay's reason, and Retry can still succeed", (tester) async {
    final server = _Server(started: _intent('created'), verified: _intent('paid'));
    final sheet = _Sheet([const CheckoutFailed(cancelled: false, message: 'Your bank declined the payment'), _ok]);
    final results = await _open(tester, server, sheet);
    await _next(tester);
    expect(find.byType(PaymentFailedScreen), findsOneWidget);
    expect(find.text('Your bank declined the payment'), findsOneWidget);

    await tester.tap(find.text('Retry Payment'));
    await tester.pumpAndSettle();
    expect(find.byType(PaymentSuccessScreen), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [true], reason: 'a successful retry reaches the screen that started the payment');
    expect(sheet.opened, hasLength(2));
  });

  testWidgets('the mock gateway confirms without opening checkout', (tester) async {
    final server = _Server(started: _intent('created', gateway: 'mock'), verified: _intent('paid'));
    final sheet = _Sheet([]);
    final results = await _open(tester, server, sheet);
    await _next(tester);
    expect(sheet.opened, isEmpty);
    expect(server.verifies.single, {'orderId': 'order_1', 'paymentId': '', 'signature': null});
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('a coupon that covers everything is paid without checkout', (tester) async {
    final server = _Server(started: _intent('paid', amount: 0));
    final sheet = _Sheet([]);
    final results = await _open(tester, server, sheet);
    await _next(tester);
    expect(sheet.opened, isEmpty);
    expect(server.verifies, isEmpty);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets("a payment the server couldn't apply says it's refunded and reports failure", (tester) async {
    final server = _Server(
      started: _intent('created'),
      verified: _intent('refunded', reason: 'Not applied: This event is full'),
    );
    final results = await _open(tester, server, _Sheet([_ok]));
    await _next(tester);
    expect(find.text('Payment Refunded'), findsOneWidget);
    expect(find.textContaining('This event is full'), findsOneWidget);
    expect(find.textContaining('Not applied'), findsNothing);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('a payment the bank has not confirmed is polled, then shown as processing', (tester) async {
    final server = _Server(
      started: _intent('created'),
      verified: _intent('processing'),
      fetched: [_intent('processing')],
    );
    final results = await _open(tester, server, _Sheet([_ok]));
    await tester.tap(find.text('Next'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pumpAndSettle();
    expect(server.fetches, greaterThan(3), reason: 'asks the server again before giving up');
    expect(find.text('Payment Processing'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [null], reason: 'neither paid nor failed: callers say nothing more');
  });

  testWidgets('a late confirmation while polling counts as paid', (tester) async {
    final server = _Server(
      started: _intent('created'),
      verified: _intent('processing'),
      fetched: [_intent('processing'), _intent('paid')],
    );
    final results = await _open(tester, server, _Sheet([_ok]));
    await tester.tap(find.text('Next'));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pumpAndSettle();
    expect(find.byType(PaymentSuccessScreen), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });
}
