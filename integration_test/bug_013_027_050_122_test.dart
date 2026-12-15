// BUG-013, 027, 050 and 122 on the device, through the real app against the test backend:
//  * 013: a provider's page shows the member's own Order History with them (newest first, three,
//    Show All for the rest, a row opens Order Tracking); with none, the Figma empty state.
//  * 027: Guidelines opens a page of its own: green header, the group, bullets and numbered rules
//    lined up, scrolls to the last rule.
//  * 050: an invite counts only once it has gone out. Copy doesn't count; WhatsApp counts only on
//    "Sent" when the member is back; the share sheet counts only when the phone says it shared.
//    WhatsApp and the share sheet are outside the app, so they're stood in for (the URL is
//    captured; the share sheet answers "dismissed" or "shared"); the counts are the server's.
//  * 122: Host an Event's place list opens in view, and the field says the place is kept as typed.
//    Google suggestions aren't checked here: the test backend has no Google key.
//
// Run: see integration_test/support/harness.dart.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/discovery/presentation/create_event_screen.dart';
import 'package:link_local/features/discovery/presentation/group_guidelines_screen.dart';
import 'package:link_local/features/discovery/presentation/group_members_screen.dart';
import 'package:link_local/features/discovery/presentation/group_profile_screen.dart';
import 'package:link_local/features/discovery/presentation/service_provider_detail_screen.dart';
import 'package:link_local/features/home/presentation/home_feed_screen.dart';
import 'package:link_local/features/home/presentation/home_shell.dart';
import 'package:link_local/features/home/presentation/tabs/profile_tab.dart';
import 'package:link_local/features/orders/presentation/my_orders_screen.dart';
import 'package:link_local/features/orders/presentation/order_tracking_screen.dart';
import 'package:link_local/features/referrals/presentation/referrals_screen.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'support/harness.dart';

/// Stands in for WhatsApp: records the link the app opened.
class _Launcher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final launched = <String>[];
  @override
  Future<bool> canLaunch(String url) async => true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  initIntegrationTest();
  final api = TestApi();

  late String stamp;
  late SeededUser baker, buyer, newcomer, creator;
  late String groupTitle, guideTitle;
  late List<int> orderIds; // oldest first

  // 12 numbered rules (so "12." sits over "9."), bullets, a paragraph, and a last line to scroll to.
  const lastRule = 'Thank the volunteers who sweep the track.';
  final guidelines = [
    'Welcome, walkers! A few rules so everyone enjoys the mornings.',
    '- Be kind to everyone on the track',
    '• No selling or ads in the group',
    for (var i = 1; i <= 12; i++) '$i. Rule $i: share route changes early and keep posts about walking',
    lastRule,
  ].join('\n');

  setUpAll(() async {
    final s = uniqueStamp();
    stamp = s.letters;
    creator = await api.createMember(name: 'Qcreator $stamp', email: 'q.creator.${s.digits}@example.com');
    baker = await api.createMember(name: 'Qbaker $stamp', email: 'q.baker.${s.digits}@example.com');
    buyer = await api.createMember(name: 'Qbuyer $stamp', email: 'q.buyer.${s.digits}@example.com');
    newcomer = await api.createMember(name: 'Qnew $stamp', email: 'q.new.${s.digits}@example.com');

    // A Home baker (service type 1, "Shop name" is field 17) with one cake on the menu.
    for (final (method, path, body, what) in [
      ('PATCH', '/profiles/me/user-type', {'userType': 'service_provider'}, 'provider'),
      ('POST', '/profiles/me/service-types', {'subcategoryIds': [1]}, 'Home baker'),
      ('PUT', '/profiles/me/custom-fields', {
        'values': [
          {'fieldId': 17, 'value': 'Qbakes $stamp'},
          {'fieldId': 18, 'value': 'No'},
        ],
      }, 'baker questions'),
      ('POST', '/profiles/me/onboarding-complete', null, 'onboarding'),
    ]) {
      TestApi.ok(await api.send(method, path, token: baker.token, body: body), what);
    }
    final cake = TestApi.ok(
        await api.send('POST', '/profiles/me/products',
            token: baker.token, body: {'name': 'Chocolate Cake', 'price': 750, 'unit': 'piece'}),
        'cake')['data']['id'] as int;

    // Four orders from the buyer, a second apart so "newest first" is unambiguous.
    orderIds = [];
    for (var i = 0; i < 4; i++) {
      orderIds.add(TestApi.ok(
          await api.send('POST', '/orders', token: buyer.token, body: {
            'spProfileId': baker.profileId,
            'items': [
              {'productId': cake, 'quantity': i + 1},
            ],
            'deliveryType': 'pickup',
          }),
          'order $i')['data']['id'] as int);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
    }
    TestApi.ok(await api.send('POST', '/orders/${orderIds.last}/accept', token: baker.token), 'baker accepts');

    // Members reach the baker through a group they share.
    groupTitle = 'Qcakes $stamp';
    final groupId = await api.createGroup(creator, groupTitle, description: 'Cake lovers.');
    for (final u in [baker, buyer, newcomer]) {
      await api.joinGroup(u, groupId);
    }
    guideTitle = 'Qwalkers $stamp';
    await api.createGroup(creator, guideTitle, description: guidelines);
  });

  final providerPage = find.byType(ServiceProviderDetailScreen);
  Finder onProvider(Finder f) => find.descendant(of: providerPage, matching: f);

  /// Groups → the cake group → Members → the baker's page.
  Future<void> openBaker(WidgetTester tester) async {
    await openGroupFromGroupsTab(tester, groupTitle);
    await tapOn(tester, find.descendant(of: find.byType(GroupProfileScreen), matching: find.text('4 Members')),
        settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Total Members 4'), reason: 'Group Members loads');
    await tapOn(tester, find.descendant(of: find.byType(GroupMembersScreen), matching: find.text(baker.name)),
        settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, providerPage.hitTestable(), reason: "the baker's page opens");
    await pumpUntil(tester, onProvider(find.text('Order History')), timeout: const Duration(seconds: 20),
        reason: 'Order History is on the page');
  }

  testWidgets('013: the buyer sees their orders with this baker, newest first; Show All; a row opens it',
      (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, buyer.email, buyer.password);
    await openBaker(tester);
    await scrollIntoView(tester, onProvider(find.text('Order History')));
    final newest = orderIds.reversed.toList();
    for (final id in newest.take(3)) {
      await pumpUntil(tester, onProvider(find.text('Order #$id')), reason: 'order $id is listed');
    }
    expect(onProvider(find.text('Order #${newest[3]}')), findsNothing, reason: 'the fourth is behind Show All');
    final ys = [for (final id in newest.take(3)) tester.getTopLeft(onProvider(find.text('Order #$id'))).dy];
    expect(ys, [...ys]..sort(), reason: 'newest first');
    expect(
        tester.getTopLeft(onProvider(find.text('Order History'))).dy,
        greaterThan(tester.getTopLeft(onProvider(find.textContaining('Item List'))).dy),
        reason: 'under the Item List, as in the Figma');
    await scrollIntoView(tester, onProvider(find.text('Order #${newest[2]}')));
    await screenshot(tester, 'q013_order_history');

    // Show All: every order with this baker.
    final showAll = find.ancestor(of: onProvider(find.text('Order History')), matching: find.byType(Row)).first;
    await tapOn(tester, find.descendant(of: showAll, matching: find.text('Show All')),
        settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byType(MyOrdersScreen), reason: 'Show All opens the list');
    for (final id in newest) {
      await pumpUntil(tester, find.text('Order #$id'), reason: 'order $id in Show All');
    }
    expect(find.textContaining('Orders with'), findsOneWidget);
    await screenshot(tester, 'q013_show_all');
    await goBack(tester);
    await pumpUntilGone(tester, find.byType(MyOrdersScreen));

    // A row opens that order.
    await tapOn(tester, onProvider(find.text('Order #${newest.first}')), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byType(OrderTrackingScreen), reason: 'the row opens Order Tracking');
    expect(tester.widget<OrderTrackingScreen>(find.byType(OrderTrackingScreen)).orderId, newest.first);
    await screenshot(tester, 'q013_row_opens_tracking');
  });

  testWidgets('013: someone with no orders sees "You have no Order history with this Seller"', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, newcomer.email, newcomer.password);
    await openBaker(tester);
    await scrollIntoView(tester, onProvider(find.text('You have no Order history with this Seller')));
    expect(onProvider(find.textContaining('Order #')), findsNothing);
    await screenshot(tester, 'q013_empty');
  });

  testWidgets('027: Guidelines is a page: header, group, bullets and numbered rules lined up, scrolls to the end',
      (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, newcomer.email, newcomer.password);
    await openGroupFromGroupsTab(tester, guideTitle);
    await tapOn(tester, find.descendant(of: find.byType(GroupProfileScreen), matching: find.text('Guidelines')),
        settle: const Duration(milliseconds: 900));
    final page = find.byType(GroupGuidelinesScreen);
    await pumpUntil(tester, page, reason: 'Guidelines opens a page');
    expect(bottomSheet, findsNothing, reason: 'not a bottom sheet any more');
    Finder onPage(Finder f) => find.descendant(of: page, matching: f);
    expect(onPage(find.text('Guidelines')), findsOneWidget);
    expect(onPage(find.text(guideTitle)), findsOneWidget);
    expect(onPage(find.text('Created by ${creator.name}')), findsOneWidget);
    expect(onPage(find.text('•')), findsNWidgets(2), reason: '"-" and "•" lines are bullets');
    expect(onPage(find.textContaining('- Be kind')), findsNothing);
    final header = tester.getRect(onPage(find.text('Guidelines')));
    expect(header.top, greaterThan(viewPadding(tester).top), reason: 'below the status bar');
    await screenshot(tester, 'q027_guidelines_top');

    double textX(int n) =>
        tester.getTopLeft(onPage(find.text('Rule $n: share route changes early and keep posts about walking'))).dx;
    await scrollIntoView(tester, onPage(find.text('12.')));
    expect(textX(12), textX(9), reason: '"12." and "9." rules start at the same x');
    final last = onPage(find.text(lastRule));
    await scrollIntoView(tester, last);
    await pumpFor(tester, const Duration(milliseconds: 600));
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(screenSize(tester).height - viewPadding(tester).bottom),
        reason: 'the last line clears the home indicator');
    expect(tester.takeException(), isNull);
    await screenshot(tester, 'q027_guidelines_end');

    await tapOn(tester, onPage(find.byIcon(Icons.chevron_left)), settle: const Duration(milliseconds: 800));
    await pumpUntilGone(tester, page, reason: 'back closes Guidelines');
    expect(find.byType(GroupProfileScreen).hitTestable(), findsOneWidget, reason: 'back on Group Info');
  });

  testWidgets('050: Copy, WhatsApp "Not sent" and a dismissed share count nothing; "Sent" and a share count once',
      (tester) async {
    Future<Map<String, dynamic>> mine() async =>
        TestApi.ok(await api.send('GET', '/referrals/mine', token: newcomer.token), 'referrals')['data']
            as Map<String, dynamic>;
    final launcher = _Launcher();
    final realLauncher = UrlLauncherPlatform.instance;
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = realLauncher);
    var shareAnswer = '';
    const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(shareChannel, (_) async => shareAnswer);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(shareChannel, null));

    await launchApp(tester);
    await loginWithEmail(tester, newcomer.email, newcomer.password);
    final profileIcon = find.descendant(of: find.byType(HomeFeedScreen), matching: find.byIcon(Icons.person));
    await pumpUntil(tester, profileIcon.hitTestable(), reason: 'Home has loaded its header');
    await tapOn(tester, profileIcon, settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(ProfileTab).hitTestable(), reason: 'the Profile tab opens');
    await scrollIntoView(tester, find.text('My Referrals'));
    await tapOn(tester, find.text('My Referrals'), settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(ReferralsScreen), reason: 'My Referrals opens');
    await pumpUntil(tester, find.text('Invites shared'), reason: 'My Referrals loads');
    Finder tile(String label) => find.ancestor(of: find.text(label), matching: find.byType(Column)).first;
    Future<void> refresh() async {
      await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
      await pumpFor(tester, const Duration(milliseconds: 1500));
    }

    // Copy: the code is copied, nothing counts.
    await tapOn(tester, find.text('Copy'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Invite code copied'));
    await refresh();
    expect((await mine())['invitedCount'], 0, reason: 'copying is not sharing');
    expect(find.text('0/500 Used today'), findsOneWidget);

    Future<void> openWhatsApp() async {
      await tapOn(tester, find.widgetWithText(OutlinedButton, 'Share'), settle: const Duration(milliseconds: 800));
      await pumpUntil(tester, find.text('Invite a friend'));
      await tester.enterText(find.widgetWithText(TextField, 'Name (optional)'), 'Asha');
      await tester.enterText(find.widgetWithText(TextField, 'Mobile number'), '9876501234');
      await pumpFor(tester, const Duration(milliseconds: 300));
      await hideKeyboard(tester);
      await tapOn(tester, find.text('Send via WhatsApp'), settle: const Duration(milliseconds: 900));
      await pumpUntil(tester, find.text('Did you send the invite?'), reason: 'asked on the way back from WhatsApp');
    }

    // WhatsApp, back without sending.
    await openWhatsApp();
    expect(launcher.launched.single, startsWith('https://wa.me/919876501234?text='));
    await screenshot(tester, 'q050_did_you_send');
    await tapOn(tester, find.text('Not sent'), settle: const Duration(milliseconds: 900));
    await refresh();
    expect((await mine())['invitedCount'], 0, reason: '"Not sent" counts nothing');
    expect(find.descendant(of: tile('Invites shared'), matching: find.text('0')), findsOneWidget);

    // WhatsApp, sent.
    await openWhatsApp();
    await tapOn(tester, find.text('Sent'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('1/500 Used today'), timeout: const Duration(seconds: 15), reason: 'counted once');
    expect(find.descendant(of: tile('Invites shared'), matching: find.text('1')), findsOneWidget);
    expect(find.text('Asha'), findsOneWidget, reason: 'listed under People you referred');
    final afterSent = await mine();
    expect(afterSent['invitedCount'], 1);
    await screenshot(tester, 'q050_sent_counted');

    // The share sheet, closed without sharing, then shared.
    Future<void> shareAnotherWay() async {
      await tapOn(tester, find.widgetWithText(OutlinedButton, 'Share'), settle: const Duration(milliseconds: 800));
      await pumpUntil(tester, find.text('Share another way'));
      await tapOn(tester, find.text('Share another way'), settle: const Duration(milliseconds: 1200));
    }

    shareAnswer = '';
    await shareAnotherWay();
    await refresh();
    expect((await mine())['invitedCount'], 1, reason: 'closing the share sheet counts nothing');
    shareAnswer = 'net.whatsapp.WhatsApp.ShareExtension';
    await shareAnotherWay();
    await pumpUntil(tester, find.text('2/500 Used today'), timeout: const Duration(seconds: 15), reason: 'a share counts');
    expect((await mine())['invitedCount'], 2);
    await screenshot(tester, 'q050_share_counted');
  });

  testWidgets('122: the place list opens in view and the field says the place is kept as typed', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, newcomer.email, newcomer.password);
    await tapOn(tester, find.descendant(of: find.byType(HomeShell), matching: find.byIcon(Icons.add)),
        settle: const Duration(milliseconds: 700));
    await tapOn(tester, find.text('Host an Event'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byType(CreateEventScreen), reason: 'Host an Event opens');
    final location = find.widgetWithText(TextFormField, 'Location');
    await scrollIntoView(tester, location);
    await tester.showKeyboard(location);
    await tester.enterText(location, 'Vasai');
    await pumpFor(tester, const Duration(milliseconds: 1500));
    final asTyped = find.text('Use "Vasai" as typed');
    await pumpUntil(tester, asTyped, reason: 'the list opens');
    final visibleBottom = screenSize(tester).height - tester.view.viewInsets.bottom / tester.view.devicePixelRatio;
    expect(tester.getRect(asTyped).bottom, lessThanOrEqualTo(visibleBottom),
        reason: 'the list is in view, above the keyboard (inset ${tester.view.viewInsets.bottom})');
    expect(tester.getRect(location).top, greaterThanOrEqualTo(0), reason: 'the field is still in view');
    await screenshot(tester, 'q122_list_in_view');
    await tapOn(tester, asTyped, settle: const Duration(milliseconds: 700));
    await pumpUntil(tester, find.text('Saved as typed, without a map pin'), reason: 'it says how the place is kept');
    await screenshot(tester, 'q122_saved_as_typed');
  });
}
