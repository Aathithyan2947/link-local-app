import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/payouts/data/payouts_repository.dart';
import 'package:link_local/features/payouts/presentation/payout_account_form_screen.dart';
import 'package:link_local/features/payouts/presentation/payouts_screen.dart';

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);
}

Map<String, dynamic> _account(String status, {List<Map<String, String>> requirements = const []}) => {
      'status': status,
      'legalName': 'Pooja Nair',
      'businessType': 'individual',
      'panLast4': '234F',
      'bankAccountLast4': '9012',
      'ifsc': 'HDFC0001234',
      'beneficiaryName': 'Pooja Nair',
      'requirements': requirements,
    };

Map<String, dynamic> _payout(int id, String status, {bool onHold = true, int reversed = 0}) => {
      'id': id,
      'label': 'Order #$id',
      'purpose': 'order',
      'paidAt': '2026-12-15T09:00:00.000Z',
      'grossPaise': 50000,
      'feePaise': 2500,
      'amountPaise': 47500,
      'reversedPaise': reversed,
      'status': status,
      'onHold': onHold,
      'releaseAt': '2026-12-22T09:00:00.000Z',
    };

/// Answers like the backend's /payouts endpoints.
class _Server implements PayoutsRepository {
  _Server(this.data);
  Map<String, dynamic> data;
  final setups = <Map<String, String?>>[];
  final bankChanges = <Map<String, String?>>[];
  DioException? refuse;

  @override
  Future<PayoutOverview> overview() async => PayoutOverview.fromJson(data);

  @override
  Future<PayoutOverview> setupAccount({
    required String legalName,
    required String businessType,
    required String pan,
    required String accountNumber,
    required String ifsc,
    String? beneficiaryName,
  }) async {
    if (refuse != null) throw refuse!;
    setups.add({'legalName': legalName, 'businessType': businessType, 'pan': pan, 'accountNumber': accountNumber, 'ifsc': ifsc, 'beneficiaryName': beneficiaryName});
    data = {...data, 'account': _account('under_review')};
    return PayoutOverview.fromJson(data);
  }

  @override
  Future<PayoutOverview> changeBank({required String accountNumber, required String ifsc, String? beneficiaryName}) async {
    bankChanges.add({'accountNumber': accountNumber, 'ifsc': ifsc, 'beneficiaryName': beneficiaryName});
    data = {...data, 'account': _account('under_review')};
    return PayoutOverview.fromJson(data);
  }
}

Map<String, dynamic> _overview({bool enabled = true, Map<String, dynamic>? account, List<Map<String, dynamic>> payouts = const []}) => {
      'enabled': enabled,
      'commissionPercent': 5,
      'account': account,
      'totals': {'awaitingAccountPaise': 47500, 'onHoldPaise': 0, 'releasedPaise': 0},
      'payouts': payouts,
    };

Future<void> _open(WidgetTester tester, _Server server) async {
  tester.view.physicalSize = const Size(1170, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_SignedOut.new),
      payoutsRepositoryProvider.overrideWithValue(server),
    ],
    child: MaterialApp(theme: AppTheme.light, home: const PayoutsScreen()),
  ));
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextFormField)), text);
}

void main() {
  test('PAN and IFSC checks match the server', () {
    expect(panError('ABCPE1234F', personal: true), isNull);
    expect(panError('abcpe1234f', personal: true), isNull);
    expect(panError('ABCDE1234F', personal: true), contains('4th letter'));
    expect(panError('ABCDE1234F', personal: false), isNull);
    expect(panError('ABCPE1234', personal: true), isNotNull);
    expect(ifscError('HDFC0001234'), isNull);
    expect(ifscError('HDFC1001234'), isNotNull, reason: 'the 5th character is always 0');
    expect(accountNumberError('12345678'), isNotNull);
    expect(accountNumberError('123456789012'), isNull);
  });

  testWidgets('payouts off: explains it, offers no bank form, still lists what was recorded', (tester) async {
    await _open(tester, _Server(_overview(enabled: false, payouts: [_payout(12, 'awaiting_account')])));
    expect(find.textContaining("Payouts aren't switched on yet"), findsOneWidget);
    expect(find.text('Add bank account'), findsNothing);
    expect(find.text('Order #12'), findsOneWidget);
    expect(find.text('Waiting for your bank details'), findsOneWidget);
    expect(find.text('₹475'), findsWidgets);
  });

  testWidgets('adding a bank account: field checks first, then sends upper-cased details', (tester) async {
    final server = _Server(_overview());
    await _open(tester, server);
    await tester.tap(find.text('Add bank account'));
    await tester.pumpAndSettle();

    await _fill(tester, 'payout-legal-name', 'Pooja Nair');
    await _fill(tester, 'payout-pan', 'abcde1234f');
    await _fill(tester, 'payout-account', '123456789012');
    await _fill(tester, 'payout-account-again', '123456789013');
    await _fill(tester, 'payout-ifsc', 'hdfc0001234');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add bank account'));
    await tester.pumpAndSettle();
    expect(find.textContaining('4th letter'), findsOneWidget);
    expect(find.text("The account numbers don't match"), findsOneWidget);
    expect(server.setups, isEmpty);

    await _fill(tester, 'payout-pan', 'abcpe1234f');
    await _fill(tester, 'payout-account-again', '123456789012');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add bank account'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tick the box'), findsOneWidget, reason: 'the terms must be agreed');
    expect(server.setups, isEmpty);

    await tester.tap(find.byKey(const Key('payout-agree')));
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add bank account'));
    await tester.pumpAndSettle();
    expect(server.setups.single, {
      'legalName': 'Pooja Nair',
      'businessType': 'individual',
      'pan': 'ABCPE1234F',
      'accountNumber': '123456789012',
      'ifsc': 'HDFC0001234',
      'beneficiaryName': null,
    });
    expect(find.byType(PayoutsScreen), findsOneWidget, reason: 'back on Payouts');
    expect(find.text('Bank ••••9012'), findsOneWidget);
    expect(find.text('Under review'), findsOneWidget);
  });

  testWidgets("Razorpay's refusal is shown on the form", (tester) async {
    final req = RequestOptions(path: '/payouts/account');
    final server = _Server(_overview())
      ..refuse = DioException(
        requestOptions: req,
        response: Response(requestOptions: req, statusCode: 400, data: {'success': false, 'message': 'Name on PAN does not match the bank account'}),
        type: DioExceptionType.badResponse,
      );
    await _open(tester, server);
    await tester.tap(find.text('Add bank account'));
    await tester.pumpAndSettle();
    await _fill(tester, 'payout-legal-name', 'Pooja Nair');
    await _fill(tester, 'payout-pan', 'ABCPE1234F');
    await _fill(tester, 'payout-account', '123456789012');
    await _fill(tester, 'payout-account-again', '123456789012');
    await _fill(tester, 'payout-ifsc', 'HDFC0001234');
    await tester.tap(find.byKey(const Key('payout-agree')));
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add bank account'));
    await tester.pumpAndSettle();
    expect(find.text('Name on PAN does not match the bank account'), findsOneWidget);
    expect(find.byType(PayoutAccountFormScreen), findsOneWidget, reason: 'stays to fix it');
  });

  testWidgets('a correction Razorpay asks for is shown, and only the bank account is asked again', (tester) async {
    final server = _Server(_overview(account: _account('needs_clarification', requirements: [
      {'field': 'settlements.account_number', 'reason': 'needs_clarification', 'description': 'Bank account name mismatch'},
    ])));
    await _open(tester, server);
    expect(find.text('Needs correction'), findsOneWidget);
    expect(find.text('• Bank account name mismatch'), findsOneWidget);
    await tester.tap(find.text('Update bank account'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('payout-pan')), findsNothing);
    await _fill(tester, 'payout-account', '99887766554');
    await _fill(tester, 'payout-account-again', '99887766554');
    await _fill(tester, 'payout-ifsc', 'icic0000123');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
    await tester.pumpAndSettle();
    expect(server.bankChanges.single, {'accountNumber': '99887766554', 'ifsc': 'ICIC0000123', 'beneficiaryName': 'Pooja Nair'});
  });

  test('each payout state reads plainly', () {
    PayoutItem p(String status, {bool onHold = true}) => PayoutItem.fromJson(_payout(1, status, onHold: onHold));
    expect(payoutStatusText(p('created')), startsWith('On hold until '));
    expect(payoutStatusText(p('processed', onHold: false)), 'Released to your bank');
    expect(payoutStatusText(p('awaiting_account')), 'Waiting for your bank details');
    expect(payoutStatusText(p('reversed')), 'Refunded to the buyer');
    expect(payoutStatusText(p('partially_reversed')), 'Partly refunded to the buyer');
  });
}
