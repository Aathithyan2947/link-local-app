// BUG-121: the host runs an event again as a child event; reviews add up across the series.
// The rules are the server's (lockedFields, canCreateChild, seriesEvents, myReview); these
// tests pin how the app shows them and what it sends.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/address/data/address_models.dart';
import 'package:link_local/features/address/data/address_repository.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/discovery/data/event_detail_models.dart';
import 'package:link_local/features/discovery/data/my_activity_models.dart';
import 'package:link_local/features/discovery/discovery_repository.dart';
import 'package:link_local/features/discovery/presentation/create_event_screen.dart';
import 'package:link_local/features/discovery/presentation/event_detail_screen.dart';
import 'package:link_local/features/discovery/presentation/my_events_screen.dart';
import 'package:link_local/features/discovery/presentation/widgets/discover_cards.dart';
import 'package:link_local/features/home/data/home_models.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);
}

/// What the server lets a child event change; the rest stays as the main event has it.
const _childLocks = {
  'title': 'main_event',
  'description': 'main_event',
  'photoUrl': 'main_event',
  'durationMinutes': 'main_event',
  'mode': 'main_event',
  'location': 'main_event',
  'onlineLink': 'main_event',
  'maxAttendees': 'main_event',
  'rawMaterials': 'main_event',
};

const _joinedLocks = {
  'date': 'joined',
  'startTime': 'joined',
  'mode': 'joined',
  'location': 'joined',
  'onlineLink': 'joined',
  'isPaid': 'joined',
  'price': 'joined',
};

Map<String, dynamic> _detail(int id,
        {bool host = false,
        int? parent,
        List<Map<String, dynamic>> series = const [],
        List<Map<String, dynamic>> ratings = const [],
        Map<String, String> locks = const {},
        Map<String, dynamic>? myReview,
        bool canReview = false,
        String status = ''}) =>
    {
      'id': id,
      'title': 'Pottery for beginners',
      'description': 'Learn to make clay pots',
      'date': '2030-11-01T00:00:00.000Z',
      'startTime': '1970-01-01T18:00:00.000Z',
      'durationMinutes': 60,
      'mode': 'offline',
      'location': 'Pai Nagar Hall',
      'maxAttendees': 20,
      'rawMaterials': [
        {'material': 'Apron'},
      ],
      'audience': 'city',
      'creator': {
        'id': 4,
        'profile': {'name': 'Asha'},
      },
      'isHost': host,
      'canCreateChild': host,
      'isChild': parent != null,
      'mainEventId': parent ?? id,
      'parentEventId': parent,
      'seriesEvents': series,
      'ratings': ratings,
      'ratingAvg': ratings.isEmpty ? null : 4.5,
      'ratingCount': ratings.length,
      'lockedFields': locks,
      'myReview': myReview,
      'canReview': canReview,
      'hasStarted': canReview,
      if (status.isNotEmpty) 'myAttendance': {'status': status},
    };

Map<String, dynamic> _date(int id, String date, {bool ended = false}) =>
    {'id': id, 'date': '${date}T00:00:00.000Z', 'startTime': '1970-01-01T18:00:00.000Z', 'hasEnded': ended};

class _Server implements DiscoveryRepository {
  _Server(this.details);
  final Map<int, Map<String, dynamic>> details;
  final clones = <({int id, Map<String, dynamic> data})>[];
  final edits = <Map<String, dynamic>>[];
  final reviews = <({int id, int rating, String? review})>[];
  Object? reject;

  @override
  Future<EventDetail> event(int id) async => EventDetail.fromJson(details[id]!);

  @override
  Future<int> cloneEvent(int id, Map<String, dynamic> data) async {
    clones.add((id: id, data: data));
    if (reject != null) throw reject!;
    details[77] = _detail(77, host: true, parent: id);
    return 77;
  }

  @override
  Future<void> updateEvent(int id, Map<String, dynamic> data) async => edits.add(data);

  @override
  Future<void> rateEvent(int id, {required int rating, String? review}) async =>
      reviews.add((id: id, rating: rating, review: review));

  @override
  Future<MyEvents> myEvents() async => MyEvents.fromJson({
        'hosted': [
          {'id': 1, 'title': 'Hosted upcoming', 'date': '2030-01-02', 'isHost': true},
          {'id': 2, 'title': 'Hosted over', 'date': '2030-01-03', 'isHost': true, 'hasStarted': true, 'hasEnded': true},
        ],
        'attending': [
          {'id': 3, 'title': 'Joined over', 'date': '2030-01-04', 'myStatus': 'joined', 'hasStarted': true, 'hasEnded': true},
        ],
      });

  @override
  Future<List<WorkshopItem>> events({String? q, bool upcoming = false}) async => [];

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<_Server> _open(WidgetTester tester, Widget screen, [Map<int, Map<String, dynamic>> details = const {}]) async {
  tester.view.physicalSize = const Size(1800, 6000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final server = _Server({...details});
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_SignedOut.new),
      discoveryRepositoryProvider.overrideWithValue(server),
      myProfileProvider.overrideWith((ref) => Completer<ProfileDetail>().future),
      myAddressProofProvider.overrideWith((ref) async => const AddressProofInfo(hasAddress: true, status: 'approved')),
    ],
    child: MaterialApp(theme: AppTheme.light, home: screen),
  ));
  await tester.pumpAndSettle();
  return server;
}

bool _isLocked(String field) => find.byKey(ValueKey('locked-$field')).evaluate().isNotEmpty;

/// Picks the 15th of next month (the time is already the main event's).
Future<void> _pickDate(WidgetTester tester) async {
  await tester.tap(find.text('Select'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Next month'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('15'));
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

Future<void> _tapButton(WidgetTester tester, String label) async {
  final button = find.widgetWithText(ElevatedButton, label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  group('BUG-121: event page', () {
    testWidgets('the host gets "Create a child event"; others see the other dates instead', (tester) async {
      final series = [_date(9, '2030-11-01'), _date(10, '2030-11-08'), _date(11, '2030-10-01', ended: true)];
      await _open(tester, const EventDetailScreen(id: 9), {
        9: _detail(9, host: true, series: series),
      });
      expect(find.byKey(const ValueKey('create-child-event')), findsOneWidget);

      await _open(tester, const EventDetailScreen(id: 10), {
        10: _detail(10, parent: 9, series: series),
        9: _detail(9, series: series),
      });
      expect(find.byKey(const ValueKey('create-child-event')), findsNothing);
      expect(find.text('Also on:'), findsOneWidget);
      expect(find.byKey(const ValueKey('series-date-9')), findsOneWidget);
      expect(find.byKey(const ValueKey('series-date-11')), findsNothing, reason: 'a date that is over is not offered');
      await tester.tap(find.byKey(const ValueKey('series-date-9')));
      await tester.pumpAndSettle();
      expect(find.byType(EventDetailScreen, skipOffstage: false), findsNWidgets(2), reason: 'another date opens that event');
    });

    testWidgets("reviews come from every date, each with the date attended; my review is there to update",
        (tester) async {
      final series = [_date(9, '2030-11-01'), _date(10, '2030-11-08')];
      final server = await _open(tester, const EventDetailScreen(id: 10), {
        10: _detail(10, parent: 9, series: series, canReview: true, status: 'joined', ratings: [
          {
            'rating': 5,
            'review': 'Loved it',
            'user': {
              'userType': 'resident',
              'profile': {'name': 'Ravi'},
            },
            'event': {'id': 9, 'date': '2030-11-01T00:00:00.000Z'},
          },
        ], myReview: {
          'eventId': 9,
          'rating': 3,
          'review': 'Good start',
        }),
      });
      expect(find.text('Reviews from every date of this event'), findsOneWidget);
      expect(find.text('Attended Fri, 1 Nov'), findsOneWidget);
      expect(find.text('Update your review'), findsOneWidget);
      expect(find.text('Good start'), findsOneWidget, reason: 'the form is filled with my review');
      expect(find.byIcon(Icons.star_rounded), findsWidgets);

      await tester.ensureVisible(find.widgetWithText(ElevatedButton, 'Update'));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
      await tester.pumpAndSettle();
      expect(server.reviews.single, (id: 10, rating: 3, review: 'Good start'));
    });

    testWidgets('one date on its own keeps the usual review text', (tester) async {
      await _open(tester, const EventDetailScreen(id: 9), {9: _detail(9, series: [_date(9, '2030-11-01')])});
      expect(find.text('Verified Reviews from your area'), findsOneWidget);
      expect(find.text('Also on:'), findsNothing);
    });
  });

  group('BUG-121: Create a child event', () {
    testWidgets("opens filled from the main event with only who sees it, date, time and price open; sends only those",
        (tester) async {
      final main = EventDetail.fromJson(_detail(9, host: true));
      final server = await _open(tester, CreateEventScreen(childOf: main));
      expect(find.text('Create a child event'), findsOneWidget);
      expect(find.byKey(const ValueKey('lock-note')), findsOneWidget);
      expect(find.text('Pottery for beginners'), findsOneWidget);
      for (final f in ['title', 'description', 'photoUrl', 'durationMinutes', 'mode', 'location', 'maxAttendees', 'rawMaterials']) {
        expect(_isLocked(f), isTrue, reason: '$f is copied from the main event');
      }
      for (final f in ['date', 'startTime', 'isPaid', 'price']) {
        expect(_isLocked(f), isFalse, reason: '$f can change');
      }
      expect(find.text('Select'), findsOneWidget, reason: 'the host picks the new date');
      expect(find.text('6:00 PM'), findsOneWidget, reason: "the time starts as the main event's");
      expect(find.text('Add item'), findsNothing);

      await _tapButton(tester, 'Create Child Event');
      expect(server.clones, isEmpty);
      expect(find.text('Pick a date'), findsOneWidget);

      await _pickDate(tester);
      await tester.tap(find.byKey(const ValueKey('paid-switch')));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Price (₹)'), '149');
      await _tapButton(tester, 'Create Child Event');

      expect(server.clones, hasLength(1));
      final sent = server.clones.single;
      expect(sent.id, 9);
      expect(sent.data.keys.toSet(), {'date', 'startTime', 'audience', 'isPaid', 'price'});
      expect(sent.data['isPaid'], isTrue);
      expect(sent.data['price'], 149);
      expect(sent.data['startTime'], '18:00');
      expect(find.byType(EventDetailScreen), findsOneWidget, reason: 'the new event opens');
      expect(find.byType(CreateEventScreen), findsNothing);
    });

    testWidgets("the server's refusal of the time shows under it", (tester) async {
      final server = await _open(tester, CreateEventScreen(childOf: EventDetail.fromJson(_detail(9, host: true))));
      final req = RequestOptions(path: '/events/9/clone');
      server.reject = DioException(
        requestOptions: req,
        response: Response(requestOptions: req, statusCode: 400, data: {
          'success': false,
          'message': 'You already host this event at that date and time',
          'details': {
            'startTime': ['You already host this event at that date and time'],
          },
        }),
        type: DioExceptionType.badResponse,
      );
      await _pickDate(tester);
      await _tapButton(tester, 'Create Child Event');
      expect(find.text('You already host this event at that date and time'), findsOneWidget);
      expect(find.byType(CreateEventScreen), findsOneWidget);
    });
  });

  group('BUG-121: editing with locks', () {
    testWidgets('a child event: only who sees it, date, time and price can change', (tester) async {
      final child = EventDetail.fromJson(_detail(10, host: true, parent: 9, locks: _childLocks));
      await _open(tester, CreateEventScreen(event: child));
      expect(find.text('Edit Event'), findsOneWidget);
      expect(find.textContaining('This is a child event'), findsOneWidget);
      expect(_isLocked('title'), isTrue);
      expect(_isLocked('date'), isFalse);
    });

    testWidgets('after people join, date, time, place and price are greyed out; the rest still saves',
        (tester) async {
      final soon = DateTime.now().add(const Duration(days: 3));
      final day = '${soon.year}-${soon.month.toString().padLeft(2, '0')}-${soon.day.toString().padLeft(2, '0')}';
      final event = EventDetail.fromJson({..._detail(9, host: true, locks: _joinedLocks), 'date': '${day}T00:00:00.000Z'});
      final server = await _open(tester, CreateEventScreen(event: event));
      expect(find.textContaining("People have joined, so the date, time, place and price can't be changed"),
          findsOneWidget);
      for (final f in ['date', 'startTime', 'mode', 'location', 'isPaid']) {
        expect(_isLocked(f), isTrue, reason: '$f is locked once people joined');
      }
      expect(_isLocked('title'), isFalse);
      await tester.enterText(find.widgetWithText(TextFormField, 'Description'), 'Bring your own clay');
      await _tapButton(tester, 'Save Changes');
      expect(server.edits.single['description'], 'Bring your own clay');
    });
  });

  testWidgets('BUG-121: My Events offers "Create a child event" on the host\'s cards, past ones too',
      (tester) async {
    await _open(tester, const MyEventsScreen(), {
      2: _detail(2, host: true),
    });
    Finder card(String title) => find.ancestor(of: find.text(title), matching: find.byType(EventCard));
    expect(find.descendant(of: card('Hosted upcoming'), matching: find.byKey(const ValueKey('create-child-1'))),
        findsOneWidget);
    expect(find.descendant(of: card('Hosted upcoming'), matching: find.text('Edit')), findsOneWidget);
    expect(find.descendant(of: card('Hosted over'), matching: find.byKey(const ValueKey('create-child-2'))),
        findsOneWidget);
    expect(find.byKey(const ValueKey('create-child-3')), findsNothing, reason: 'not on an event they only joined');

    await tester.tap(find.byKey(const ValueKey('create-child-2')));
    await tester.pumpAndSettle();
    expect(find.text('Create a child event'), findsOneWidget);
    expect(find.text('Pottery for beginners'), findsOneWidget);
  });
}
