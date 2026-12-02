// BUG-122 to BUG-127 on the device, through the real app against the test backend:
//  * 125/126: an event about to start: an attendee's open page turns into the review form when
//    it starts (no reopening); someone who hasn't joined sees Ongoing and can still join.
//  * 123/124: the Events list puts events still to come above finished ones; an event page
//    opened again shows a time the admin changed meanwhile; a typed place has Open in Maps.
//  * 127: Copy counts as an invite shared (once a day), and a friend who joins with the code
//    takes that share.
// Google place suggestions (122) aren't checked here: the test backend has no Google key.
//
// Run: see integration_test/support/harness.dart.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/discovery/presentation/discover_screen.dart';
import 'package:link_local/features/discovery/presentation/event_detail_screen.dart';
import 'package:link_local/features/discovery/presentation/widgets/discover_cards.dart';
import 'package:link_local/features/home/presentation/home_feed_screen.dart';
import 'package:link_local/features/home/presentation/tabs/profile_tab.dart';
import 'package:link_local/features/referrals/presentation/referrals_screen.dart';

import 'support/harness.dart';

void main() {
  initIntegrationTest();
  final api = TestApi();

  late SeededUser host, attendee, walkIn;
  late String stamp;
  late int startingSoon, later;
  late String startingSoonTitle, laterTitle;

  String two(int n) => n.toString().padLeft(2, '0');

  Future<int> hostEvent(String title, String date, String time, {String location = 'Vasai'}) async =>
      TestApi.ok(
          await api.send('POST', '/events', token: host.token, body: {
            'title': title,
            'description': 'A friendly hands-on session',
            'date': date,
            'startTime': time,
            'durationMinutes': 60,
            'mode': 'offline',
            'location': location,
            'audience': 'city',
          }),
          'host $title')['data']['id'] as int;

  setUpAll(() async {
    stamp = uniqueStamp().letters;
    host = await api.createMember(
        name: 'Bx Host $stamp', email: 'bx.host.${uniqueStamp().digits}@example.com', apartment: 'Bx Towers $stamp');
    attendee = await api.createMember(
        name: 'Bx Attendee $stamp', email: 'bx.att.${uniqueStamp().digits}@example.com', apartment: 'Bx Towers $stamp');
    walkIn = await api.createMember(
        name: 'Bx Walkin $stamp', email: 'bx.walk.${uniqueStamp().digits}@example.com', apartment: 'Bx Towers $stamp');

    // Starts about two minutes from now, India time (the event's wall clock).
    final at = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30 + 3));
    startingSoonTitle = 'Bx Soon $stamp';
    startingSoon = await hostEvent(
        startingSoonTitle, '${at.year}-${two(at.month)}-${two(at.day)}', '${two(at.hour)}:${two(at.minute)}');
    TestApi.ok(await api.send('POST', '/events/$startingSoon/join', token: attendee.token), 'attendee joins');

    final d = DateTime.now().add(const Duration(days: 3));
    laterTitle = 'Bx Later $stamp';
    later = await hostEvent(laterTitle, '${d.year}-${two(d.month)}-${two(d.day)}', '18:00', location: 'Kt Signature');
  });

  /// Bottom nav → Events → the Events tab of the list.
  Future<void> eventsTab(WidgetTester tester) async {
    await tapOn(tester, bottomNavItem(tester, 'Events'), settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(DiscoverScreen).hitTestable(), reason: 'the Events tab opens');
    await tapOn(tester, find.descendant(of: find.byType(DiscoverScreen), matching: find.text('Events')).first,
        settle: const Duration(milliseconds: 1200));
  }

  Finder card(String title) => find.ancestor(of: find.text(title), matching: find.byType(EventCard));

  /// The event page's own back arrow (no app bar).
  Future<void> leaveEvent(WidgetTester tester) async {
    await tapOn(tester, find.descendant(of: find.byType(EventDetailScreen), matching: find.byIcon(Icons.arrow_back)),
        settle: const Duration(milliseconds: 700));
  }

  /// Finds [title] with the list's search (the list is long and builds as it scrolls) and opens it.
  Future<void> openEvent(WidgetTester tester, String title) async {
    await eventsTab(tester);
    await typeInto(tester, find.descendant(of: find.byType(DiscoverScreen), matching: find.byType(TextField)), title);
    await hideKeyboard(tester);
    await pumpUntil(tester, card(title), timeout: const Duration(seconds: 20), reason: '$title is listed');
    await tapOn(tester, card(title).first, settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byType(EventDetailScreen), reason: '$title opens');
  }

  testWidgets('125: the attendee\'s open page turns into the review form when the event starts',
      timeout: const Timeout(Duration(minutes: 8)), (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, attendee.email, attendee.password);
    await openEvent(tester, startingSoonTitle);
    await pumpUntil(tester, find.text('You can review this event after it starts.'), reason: 'not started yet');
    await screenshot(tester, 'b125_before_start');

    // No reopening: the page reloads itself a moment after the start.
    await pumpUntil(tester, find.text('Submit a Review'), timeout: const Duration(minutes: 4),
        reason: 'the review form appears once it starts');
    expect(find.text('You can review this event after it starts.'), findsNothing);
    await scrollIntoView(tester, find.text('Submit a Review'));
    await tapOn(tester, find.byIcon(Icons.star_border_rounded).at(3));
    await scrollIntoView(tester, find.widgetWithText(ElevatedButton, 'Submit'));
    await tapOn(tester, find.widgetWithText(ElevatedButton, 'Submit'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Update your review'), timeout: const Duration(seconds: 20), reason: 'review saved');
    await screenshot(tester, 'b125_review_after_start');
    final mine = TestApi.ok(await api.send('GET', '/events/$startingSoon', token: attendee.token), 'event')['data'];
    expect(mine['myReview']['rating'], 4);
  });

  testWidgets('126: a running event shows Ongoing and can still be joined', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, walkIn.email, walkIn.password);
    await openEvent(tester, startingSoonTitle);
    await pumpUntil(tester, find.text('Ongoing'), reason: 'it is running');
    expect(find.text('Closed'), findsNothing);
    await screenshot(tester, 'b126_ongoing_join');
    await tapOn(tester, find.widgetWithText(ElevatedButton, 'Join'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('You have joined!'), timeout: const Duration(seconds: 20), reason: 'joined while running');
    await screenshot(tester, 'b126_joined_while_running');
  });

  testWidgets('123/124/122: list order, a changed time on reopening, Maps for a typed place', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, attendee.email, attendee.password);
    await eventsTab(tester);
    await pumpUntil(tester, find.byType(EventCard), timeout: const Duration(seconds: 20), reason: 'events listed');
    expect(find.descendant(of: find.byType(EventCard).first, matching: find.text('Closed')), findsNothing,
        reason: 'the list starts with events still open');
    await screenshot(tester, 'b123_events_top');
    // The full order (finished ones last, across pages) is pinned by the API check.

    await openEvent(tester, laterTitle);
    await pumpUntil(tester, find.textContaining('6:00 pm - 7:00 pm'), reason: 'the first time');
    await leaveEvent(tester);
    final laterCard = card(laterTitle);

    final d = DateTime.now().add(const Duration(days: 3));
    TestApi.ok(
        await api.send('PATCH', '/admin/events/$later/schedule',
            token: await api.adminToken(), body: {'date': '${d.year}-${two(d.month)}-${two(d.day)}', 'startTime': '19:30'}),
        'admin moves it');
    await scrollIntoView(tester, laterCard.first);
    await tapOn(tester, laterCard.first, settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.textContaining('7:30 pm - 8:30 pm'), timeout: const Duration(seconds: 15),
        reason: 'reopened, the page shows the new time');
    await screenshot(tester, 'b124_new_time_on_reopen');
    await leaveEvent(tester);

    await openEvent(tester, startingSoonTitle);
    await pumpUntil(tester, find.byKey(const ValueKey('open-in-maps')), reason: 'a typed place still opens in Maps');
    expect(find.text('Vasai'), findsOneWidget);
    await screenshot(tester, 'b122_typed_place_maps_link');
  });

  testWidgets('127: Copy counts as a share, once a day, and a friend who joins takes it', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, walkIn.email, walkIn.password);
    final profileIcon = find.descendant(of: find.byType(HomeFeedScreen), matching: find.byIcon(Icons.person));
    await pumpUntil(tester, profileIcon.hitTestable(), reason: 'Home has loaded its header');
    await tapOn(tester, profileIcon, settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(ProfileTab).hitTestable(), reason: 'the Profile tab opens');
    await scrollIntoView(tester, find.text('My Referrals'));
    await tapOn(tester, find.text('My Referrals'), settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(ReferralsScreen), reason: 'My Referrals opens');
    await pumpUntil(tester, find.text('Invites shared'), reason: 'the summary loads');

    Finder tile(String label) => find.ancestor(of: find.text(label), matching: find.byType(Column)).first;
    await tapOn(tester, find.text('Copy'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('1/500 Used today'), timeout: const Duration(seconds: 15), reason: 'the copy counted');
    expect(find.descendant(of: tile('Invites shared'), matching: find.text('1')), findsOneWidget);
    await tapOn(tester, find.text('Copy'), settle: const Duration(milliseconds: 1500));
    expect(find.text('1/500 Used today'), findsOneWidget, reason: 'a second copy the same day counts once');
    await screenshot(tester, 'b127_copy_counted');

    final code = TestApi.ok(await api.send('GET', '/referrals/mine', token: walkIn.token), 'code')['data']['inviteCode'];
    TestApi.ok(
        await api.send('POST', '/auth/register', body: {
          'name': 'Bx Friend $stamp',
          'email': 'bx.friend.${uniqueStamp().digits}@example.com',
          'password': defaultPassword,
          'userType': 'resident',
          'referralCode': code,
        }),
        'friend joins with the code');
    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await pumpUntil(tester, find.text('Bx Friend $stamp'), timeout: const Duration(seconds: 15), reason: 'refreshed list');
    expect(find.descendant(of: tile('Invites shared'), matching: find.text('1')), findsOneWidget,
        reason: 'the friend took the copied share');
    expect(find.descendant(of: tile('Registered'), matching: find.text('1')), findsOneWidget);
    await screenshot(tester, 'b127_friend_took_share');
  });
}
