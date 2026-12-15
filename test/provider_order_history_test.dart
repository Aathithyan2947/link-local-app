// BUG-013: a provider's page shows the member's own Order History with them (Figma "Service
// Provider (Order History)"): under the Item List, newest first, three with "Show All", and
// "You have no Order history with this Seller" when there are none.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/discovery/data/sp_detail_models.dart';
import 'package:link_local/features/discovery/discovery_repository.dart';
import 'package:link_local/features/discovery/presentation/service_provider_detail_screen.dart';
import 'package:link_local/features/orders/data/order_models.dart';
import 'package:link_local/features/orders/data/orders_repository.dart';
import 'package:link_local/features/orders/presentation/my_orders_screen.dart';
import 'package:link_local/features/orders/presentation/order_tracking_screen.dart';

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);
}

/// Provider profile #5 (user 50), as a resident sees it.
ServiceProviderDetail _sp({bool hasMenu = true, String userType = 'service_provider'}) =>
    ServiceProviderDetail.fromJson({
      'id': 5,
      'name': 'Cake Corner',
      'hasMenu': hasMenu,
      'user': {'id': 50, 'userType': userType},
      if (hasMenu)
        'products': [
          {'id': 1, 'name': 'Chocolate Cake', 'price': 750},
        ],
    });

OrderModel _order(int id, {int sp = 5, required String placedAt, String status = 'delivered', List<String> items = const ['Chocolate Cake']}) =>
    OrderModel.fromJson({
      'id': id,
      'status': status,
      'spProfile': {'id': sp, 'name': sp == 5 ? 'Cake Corner' : 'Other Bakery'},
      'placedAt': placedAt,
      'items': [
        for (final (i, name) in items.indexed) {
          'id': i + 1,
          'product': {'name': name},
          'quantity': 2,
          'unitPrice': 500,
        },
      ],
      'payments': [
        {'id': id, 'amount': 1000, 'paymentStatus': 'paid'},
      ],
      'totalAmount': 1000,
    });

Future<void> _open(WidgetTester tester, ServiceProviderDetail sp, {List<OrderModel> orders = const []}) async {
  tester.view.physicalSize = const Size(1170, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox()); // a fresh scope for each case
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(Dio()),
        authControllerProvider.overrideWith(_SignedOut.new),
        serviceProviderDetailProvider.overrideWith((ref, id) async => sp),
        myOrdersProvider.overrideWith((ref) async => orders),
      ],
      child: const MaterialApp(home: ServiceProviderDetailScreen(id: 5)),
    ),
  );
  await tester.pumpAndSettle();
}

const _empty = 'You have no Order history with this Seller';

void main() {
  testWidgets('no orders with this seller: the Figma empty state, under the Item List', (tester) async {
    await _open(tester, _sp(), orders: [_order(4, sp: 9, placedAt: '2026-12-01T10:00:00Z')]);
    expect(find.text('Order History'), findsOneWidget);
    expect(find.text(_empty), findsOneWidget, reason: "another seller's order doesn't count");
    expect(find.text('Order #4'), findsNothing);
    expect(tester.getTopLeft(find.text('Order History')).dy,
        greaterThan(tester.getTopLeft(find.textContaining('Item List')).dy));
  });

  testWidgets('their orders with this seller: newest first, three, and Show All for the rest', (tester) async {
    await _open(tester, _sp(), orders: [
      _order(11, placedAt: '2026-11-01T10:00:00Z'),
      _order(14, placedAt: '2026-12-04T10:00:00Z', status: 'accepted', items: ['Chocolate Cake', 'Brownie', 'Cupcake']),
      _order(12, placedAt: '2026-11-20T10:00:00Z'),
      _order(13, placedAt: '2026-12-01T10:00:00Z'),
      _order(20, sp: 9, placedAt: '2026-12-05T10:00:00Z'),
    ]);
    expect(find.text(_empty), findsNothing);
    final shown = ['Order #14', 'Order #13', 'Order #12'];
    for (final o in shown) {
      expect(find.text(o), findsOneWidget);
    }
    expect(find.text('Order #11'), findsNothing, reason: 'the fourth is behind Show All');
    expect(find.text('Order #20'), findsNothing, reason: 'another seller');
    final ys = shown.map((o) => tester.getTopLeft(find.text(o)).dy).toList();
    expect(ys, [...ys]..sort(), reason: 'newest first');
    expect(find.text('4 Dec 2026 · Chocolate Cake x2, +2 more'), findsOneWidget);
    expect(find.text('₹1000'), findsNWidgets(3));

    await tester.tap(find.text('Show All').last);
    await tester.pumpAndSettle();
    expect(find.byType(MyOrdersScreen), findsOneWidget);
    expect(find.text('Orders with Cake Corner'), findsOneWidget);
    for (final o in ['Order #14', 'Order #13', 'Order #12', 'Order #11']) {
      await tester.scrollUntilVisible(find.text(o), 200);
      expect(find.text(o), findsOneWidget);
    }
    expect(find.text('Order #20'), findsNothing);
  });

  testWidgets('a row opens that order', (tester) async {
    await _open(tester, _sp(), orders: [_order(13, placedAt: '2026-12-01T10:00:00Z')]);
    expect(find.text('Show All'), findsOneWidget, reason: 'only the Item List one; three or fewer orders');
    await tester.tap(find.text('Order #13'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final tracking = tester.widget<OrderTrackingScreen>(find.byType(OrderTrackingScreen));
    expect(tracking.orderId, 13);
  });

  testWidgets("a service provider's page has it too, under Charges", (tester) async {
    await _open(tester, _sp(hasMenu: false));
    expect(find.text('Order History'), findsOneWidget);
    expect(find.text('You have no Order history with this provider'), findsOneWidget);
  });

  testWidgets("a resident's profile has none", (tester) async {
    await _open(tester, _sp(hasMenu: false, userType: 'resident'));
    expect(find.text('Order History'), findsNothing);
  });

  test('ordersWithProvider: only that provider, newest first, id breaking ties', () {
    final same = '2026-12-01T10:00:00Z';
    final list = ordersWithProvider([
      _order(1, placedAt: same),
      _order(2, sp: 9, placedAt: same),
      _order(3, placedAt: same),
      _order(4, placedAt: '2026-12-02T10:00:00Z'),
    ], 5);
    expect(list.map((o) => o.id), [4, 3, 1]);
  });
}
