// BUG-121 on the device: a host runs their event again as a child event (from My Events), sees
// the date locked once people joined, and an attendee's review adds up across the series —
// through the real app against the test backend.
//
// Reviews need events that have already happened, which the API can't create, so this file is
// seeded beforehand by scratchpad clone1/seed.py (it moves two dates into the past in the local
// test DB) and gets the seed's path:
//   flutter test integration_test/event_series_test.dart -d <simulator-udid> \
//     --dart-define=API_BASE_URL=http://localhost:4001/api/v1 --dart-define=SERIES_SEED=<seed_out.json>
//
// Run: see integration_test/support/harness.dart.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/discovery/presentation/create_event_screen.dart';
import 'package:link_local/features/discovery/presentation/event_detail_screen.dart';
import 'package:link_local/features/discovery/presentation/my_events_screen.dart';
import 'package:link_local/features/discovery/presentation/widgets/discover_cards.dart';
import 'package:link_local/features/home/presentation/home_feed_screen.dart';
import 'package:link_local/features/home/presentation/tabs/profile_tab.dart';

import 'support/harness.dart';

const seedPath = String.fromEnvironment('SERIES_SEED');

void main() {
  initIntegrationTest();
  final api = TestApi();
  final seed = jsonDecode(File(seedPath).readAsStringSync()) as Map<String, dynamic>;
  final stamp = seed['stamp'] as String;
  final password = seed['password'] as String;
  final pottery = seed['pottery'] as int;
  final child1 = seed['child1'] as int;
  final child2 = seed['child2'] as int;

  Future<String> tokenOf(String who) async =>
      TestApi.ok(await api.login((seed[who] as Map)['email'] as String, password), 'login $who')['data']
          ['accessToken'] as String;

  Future<Map<String, dynamic>> eventOf(String token, int id) async =>
      TestApi.ok(await api.send('GET', '/events/$id', token: token), 'event $id')['data'] as Map<String, dynamic>;

  Future<void> openMyEvents(WidgetTester tester, String who) async {
    await launchApp(tester);
    await loginWithEmail(tester, (seed[who] as Map)['email'] as String, password);
    final profileIcon = find.descendant(of: find.byType(HomeFeedScreen), matching: find.byIcon(Icons.person));
    await pumpUntil(tester, profileIcon.hitTestable(), reason: 'Home has loaded its header');
    await tapOn(tester, profileIcon, settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(ProfileTab).hitTestable(), reason: 'the Profile tab opens');
    await scrollIntoView(tester, find.text('My Events'));
    await tapOn(tester, find.text('My Events'), settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(MyEventsScreen), reason: 'My Events opens');
  }

  Finder card(String title) => find.ancestor(of: find.text(title), matching: find.byType(EventCard));

  testWidgets('121: the host creates a child event from My Events; a joined event keeps its date', (tester) async {
    await openMyEvents(tester, 'host');
    final potteryCard = card('Pc Pottery $stamp');
    await pumpUntil(tester, potteryCard, timeout: const Duration(seconds: 20), reason: 'the hosted event is listed');
    expect(find.descendant(of: potteryCard, matching: find.byKey(ValueKey('create-child-$pottery'))), findsOneWidget);
    await screenshot(tester, 'clone_my_events');

    // Someone joined, so Edit shows the date, time, place and price greyed out.
    await tapOn(tester, find.descendant(of: potteryCard, matching: find.text('Edit')),
        settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byKey(const ValueKey('lock-note')), timeout: const Duration(seconds: 15),
        reason: 'Edit explains the lock');
    expect(find.textContaining('People have joined'), findsOneWidget);
    expect(find.byKey(const ValueKey('locked-date')), findsOneWidget);
    expect(find.byKey(const ValueKey('locked-title')), findsNothing);
    await screenshot(tester, 'clone_edit_locked_after_join');
    await goBack(tester);

    await tapOn(tester, find.byKey(ValueKey('create-child-$pottery')), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.byType(CreateEventScreen), timeout: const Duration(seconds: 15),
        reason: 'the child event form opens');
    expect(find.text('Create a child event'), findsOneWidget);
    expect(find.text('Pc Pottery $stamp'), findsOneWidget, reason: 'filled from the main event');
    expect(find.byKey(const ValueKey('locked-title')), findsOneWidget);
    expect(find.text('Select'), findsOneWidget, reason: 'the host picks the new date');
    expect(find.text('6:00 PM'), findsOneWidget, reason: "the time starts as the main event's");
    await screenshot(tester, 'clone_child_form');

    // The 15th of next month, at the main event's time.
    await tapOn(tester, find.text('Select'), settle: const Duration(milliseconds: 600));
    await tapOn(tester, find.byTooltip('Next month'), settle: const Duration(milliseconds: 600));
    await tapOn(tester, find.descendant(of: find.byType(Dialog), matching: find.text('15')));
    await tapOn(tester, find.text('OK'), settle: const Duration(milliseconds: 600));
    await screenshot(tester, 'clone_child_form_filled');

    // The list builds lazily: the button exists only once scrolled near.
    await tester.scrollUntilVisible(find.text('Create Child Event'), 300,
        scrollable: find.descendant(of: find.byType(CreateEventScreen), matching: find.byType(Scrollable)).first);
    await tapOn(tester, find.text('Create Child Event'), settle: const Duration(milliseconds: 900));
    await pumpUntilGone(tester, find.byType(CreateEventScreen), timeout: const Duration(seconds: 20),
        reason: 'the child event is created');
    await pumpUntil(tester, find.byKey(ValueKey('series-date-$pottery')), timeout: const Duration(seconds: 20),
        reason: 'the new date links back to the main event');
    expect(find.byType(EventDetailScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('create-child-event')), findsOneWidget, reason: 'the host can add more dates');
    await screenshot(tester, 'clone_child_created');

    final main = await eventOf(await tokenOf('host'), pottery);
    final dates = (main['seriesEvents'] as List).cast<Map<String, dynamic>>();
    expect(dates, hasLength(2));
    final child = await eventOf(await tokenOf('host'), dates.firstWhere((d) => d['id'] != pottery)['id'] as int);
    expect(child['parentEventId'], pottery);
    expect(child['title'], 'Pc Pottery $stamp');
    expect(child['startTime'], '1970-01-01T18:00:00.000Z', reason: "kept the main event's time");
  });

  testWidgets('121: a review on one date adds up across the series and shows on every date', (tester) async {
    await openMyEvents(tester, 'attendee');
    // Past Events: the date they attended (closed). Events near you may list another date of it.
    final pastCard = find.ancestor(of: find.byType(EventStateChip), matching: card('Pc Baking $stamp'));
    await pumpUntil(tester, pastCard, timeout: const Duration(seconds: 20), reason: 'the attended date is in Past');
    await scrollIntoView(tester, pastCard.first);
    await tapOn(tester, pastCard.first, settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Reviews from every date of this event'), timeout: const Duration(seconds: 20),
        reason: 'the event page shows the series reviews');
    expect(find.text('Loved it'), findsOneWidget, reason: "the main event's review shows on this date");
    expect(find.textContaining('Attended '), findsOneWidget);
    expect(find.byKey(ValueKey('series-date-$child2')), findsOneWidget, reason: 'the upcoming date is offered');
    await screenshot(tester, 'series_reviews_before');

    await scrollIntoView(tester, find.text('Submit a Review'));
    await tapOn(tester, find.byIcon(Icons.star_border_rounded).at(3));
    await typeInto(tester, find.widgetWithText(TextField, 'Share your experience....'), 'Second date was great');
    await hideKeyboard(tester);
    await scrollIntoView(tester, find.widgetWithText(ElevatedButton, 'Submit'));
    await tapOn(tester, find.widgetWithText(ElevatedButton, 'Submit'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Update your review'), timeout: const Duration(seconds: 20),
        reason: 'the saved review stays in the form, to update');
    expect(find.text('Second date was great'), findsWidgets);
    await screenshot(tester, 'series_review_saved');

    final token = await tokenOf('attendee');
    final upcoming = await eventOf(token, child2);
    expect((upcoming['ratingAvg'] as num).toDouble(), 4.5, reason: '5 and 4 across the series');
    expect(upcoming['ratingCount'], 2);
    expect((await eventOf(token, child1))['myReview']['rating'], 4);

    await scrollIntoView(tester, find.byKey(ValueKey('series-date-$child2')));
    await tapOn(tester, find.byKey(ValueKey('series-date-$child2')), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('4.5(2)'), timeout: const Duration(seconds: 20),
        reason: 'the upcoming date carries the series rating');
    expect(find.text('Second date was great'), findsOneWidget);
    await screenshot(tester, 'series_upcoming_date_rating');
  });
}
