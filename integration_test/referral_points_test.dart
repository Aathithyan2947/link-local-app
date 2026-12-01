// Referral points on the device: the points a referral earns are set per city in the admin
// portal, Home says so in points (not ₹), and the Referrals screen shows invites shared
// (BUG-050) and each friend's step: invite sent, signed up (points wait for verification),
// points earned — through the real app against the test backend.
//
// Run: see integration_test/support/harness.dart.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/home/presentation/home_feed_screen.dart';
import 'package:link_local/features/referrals/presentation/referrals_screen.dart';

import 'support/harness.dart';

const mumbai = 1;

void main() {
  initIntegrationTest();
  final api = TestApi();

  late SeededUser referrer;
  late String stamp;

  String mobile() => '9${List.generate(9, (_) => Random().nextInt(10)).join()}';

  Future<void> setMumbai(int? points) async => TestApi.ok(
      await api.send('PUT', '/admin/referral-points', token: await api.adminToken(), body: {'cityId': mumbai, 'points': points}),
      'Mumbai points $points');

  Future<int> joinWithCode(String label, String code) async {
    final reg = TestApi.ok(
        await api.send('POST', '/auth/register', body: {
          'name': 'Rf $label $stamp',
          'email': 'rf.$label.${uniqueStamp().digits}@example.com',
          'password': defaultPassword,
          'userType': 'resident',
          'referralCode': code,
        }),
        'register $label');
    return (reg['data']['user'] as Map<String, dynamic>)['id'] as int;
  }

  setUpAll(() async {
    stamp = uniqueStamp().letters;
    await setMumbai(200);
    referrer = await api.createMember(
        name: 'Rf Referrer $stamp', email: 'rf.ref.${uniqueStamp().digits}@example.com', apartment: 'Rf Towers $stamp');
    final code = TestApi.ok(await api.send('GET', '/referrals/mine', token: referrer.token), 'code')['data']['inviteCode'] as String;
    TestApi.ok(
        await api.send('POST', '/referrals/invite',
            token: referrer.token, body: {'name': 'Ravi Rf', 'phone': mobile(), 'channel': 'whatsapp'}),
        'invite');
    await joinWithCode('waiting', code);
    final verified = await joinWithCode('verified', code);
    TestApi.ok(
        await api.send('PATCH', '/admin/members/$verified/status', token: await api.adminToken(), body: {'isVerified': true}),
        'verify friend');
  });

  tearDownAll(() async => setMumbai(null));

  testWidgets('referral points: Home and My Referrals show the points set for the city', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, referrer.email, referrer.password);
    await pumpUntil(tester, find.descendant(of: find.byType(HomeFeedScreen), matching: find.byIcon(Icons.person)).hitTestable(),
        timeout: const Duration(seconds: 20), reason: 'Home has loaded its header');
    await pumpFor(tester, const Duration(seconds: 2));
    // The banner is further down a list that builds as it scrolls.
    await tester.scrollUntilVisible(find.text('Refer Now'), 400,
        scrollable: find.descendant(of: find.byType(HomeFeedScreen), matching: find.byType(Scrollable)).first);
    await pumpUntil(tester, find.text('Earn 200 points for every friend you refer'), reason: "Home's banner says Mumbai's points");
    expect(find.text('You get them once your friend joins with your code and is verified'), findsOneWidget);
    expect(find.textContaining('₹150'), findsNothing);
    await screenshot(tester, 'referral_home_banner');

    await tapOn(tester, find.text('Refer Now'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byType(ReferralsScreen), reason: 'Refer Now opens My Referrals');
    await pumpUntil(tester, find.text('Invites shared'), timeout: const Duration(seconds: 15), reason: 'the summary loads');
    expect(find.text('You earn 200 points when a friend joins with your code and is verified.'), findsOneWidget);
    expect(find.text('200'), findsWidgets, reason: 'points earned from the verified friend');
    await scrollIntoView(tester, find.text('Rf verified $stamp'));
    expect(find.text('Pending'), findsOneWidget, reason: 'the invite nobody has used yet');
    expect(find.text('Signed up · points when verified'), findsOneWidget);
    expect(find.text('+200 points'), findsOneWidget);
    await screenshot(tester, 'referral_screen_states');
    expect(find.byType(HomeFeedScreen, skipOffstage: false), findsOneWidget);
  });
}
