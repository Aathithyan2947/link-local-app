// Razorpay checkout on the device (payments phase 2): the app opens Razorpay's native sheet, the
// payment is made there, and the app confirms it with the server.
//
// Runs against the :4003 test backend (local test database, PAYMENTS_MODE=razorpay with Razorpay
// TEST keys; scratchpad pay3/testenv.sh), never production:
//   flutter test integration_test/razorpay_checkout_test.dart -d <test-simulator-udid> \
//     --dart-define=API_BASE_URL=http://localhost:4003/api/v1 \
//     --dart-define=IT_API_BASE=http://localhost:4003/api/v1
// Razorpay's sheet is native, outside Flutter: while the test waits on it, complete the payment
// in the simulator (Netbanking → any bank → Success on the test bank page), by hand or with idb.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/home/presentation/home_shell.dart';
import 'package:link_local/features/payments/data/payment_charge.dart';
import 'package:link_local/features/payments/presentation/payment_method_screen.dart';
import 'package:link_local/features/payments/presentation/payment_success_screen.dart';

import 'support/harness.dart';

void main() {
  initIntegrationTest();

  testWidgets('Make Payment through Razorpay checkout is confirmed and recorded', (tester) async {
    final api = TestApi();
    final stamp = uniqueStamp();
    final buyer = await api.createMember(
      name: 'Razorpay Buyer',
      email: 'rzp.buyer.${stamp.letters}@example.com',
      mobile: uniqueMobile(),
    );
    // A Make Payment booking to the seed provider (profile 7), as the provider page creates it.
    final order = TestApi.ok(
      await api.send('POST', '/orders/direct-payment', token: buyer.token, body: {'spProfileId': 7, 'amount': 105}),
      'direct payment order',
    )['data'] as Map<String, dynamic>;
    final orderId = order['id'] as int;

    await launchApp(tester);
    await loginWithEmail(tester, buyer.email, buyer.password);
    // Straight to the payment screen for that booking (how it's reached is covered elsewhere).
    Navigator.of(tester.element(find.byType(HomeShell))).push(MaterialPageRoute<bool>(
      builder: (_) => PaymentMethodScreen(charge: orderCharge(orderId), total: 105),
    ));
    await pumpUntil(tester, find.byType(PaymentMethodScreen), reason: 'the payment screen opens');
    await tapOn(tester, find.text('Net Banking'));
    await screenshot(tester, 'rzp_1_method');
    await tapOn(tester, find.text('Next'), settle: const Duration(seconds: 2));

    // Razorpay's sheet is on top now; the payment is made there.
    await pumpUntil(tester, find.byType(PaymentSuccessScreen),
        timeout: const Duration(minutes: 5), reason: 'the payment is made in Razorpay checkout and confirmed');
    await screenshot(tester, 'rzp_2_success');
    expect(find.text('₹105'), findsOneWidget);

    final saved = TestApi.ok(await api.send('GET', '/orders/$orderId', token: buyer.token), 'order')['data']
        as Map<String, dynamic>;
    expect(saved['status'], 'confirmed', reason: 'the booking is confirmed once paid');
    final payments = (saved['payments'] as List).cast<Map<String, dynamic>>();
    expect(payments.single['transactionRef'], startsWith('pay_'), reason: "recorded with Razorpay's payment id");
    expect(payments.single['paymentMethod'], 'net_banking');

    await tapOn(tester, find.text('Done'));
    await pumpUntilGone(tester, find.byType(PaymentMethodScreen));
  });
}
