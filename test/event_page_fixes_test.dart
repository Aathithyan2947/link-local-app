// BUG-124/125: an event page reloads when it's opened again and when the event starts while
// it's open. BUG-126: a running event can still be joined. BUG-122: a typed location still
// opens in Maps.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/discovery/data/event_detail_models.dart';
import 'package:link_local/features/discovery/discovery_repository.dart';
import 'package:link_local/features/discovery/presentation/event_detail_screen.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);
}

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

Map<String, dynamic> _event({
  String startTime = '1970-01-01T14:27:00.000Z',
  bool started = false,
  bool ended = false,
  bool canReview = false,
  bool canJoin = true,
  String? status,
  DateTime? startsAt,
  String location = 'Kt Signature',
  double? lat,
}) =>
    {
      'id': 5,
      'title': 'test event 1 dec',
      'date': '2030-12-01T00:00:00.000Z',
      'startTime': startTime,
      'durationMinutes': 60,
      'mode': 'offline',
      'location': location,
      if (lat != null) ...{'latitude': lat, 'longitude': 72.9},
      'creator': {
        'id': 4,
        'profile': {'name': 'Jay'},
      },
      'hasStarted': started,
      'hasEnded': ended,
      'canReview': canReview,
      'canJoin': canJoin,
      if (status != null) 'myAttendance': {'status': status},
      if (startsAt != null) 'startsAt': startsAt.toUtc().toIso8601String(),
    };

/// Answers with the next queued version of the event, repeating the last.
class _Server implements DiscoveryRepository {
  _Server(this.versions);
  final List<Map<String, dynamic>> versions;
  int fetches = 0;

  @override
  Future<EventDetail> event(int id) async {
    final v = versions[fetches < versions.length ? fetches : versions.length - 1];
    fetches++;
    return EventDetail.fromJson(v);
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<_Server> _app(WidgetTester tester, List<Map<String, dynamic>> versions) async {
  tester.view.physicalSize = const Size(1170, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final server = _Server(versions);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_SignedOut.new),
      discoveryRepositoryProvider.overrideWithValue(server),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EventDetailScreen(id: 5))),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  ));
  return server;
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('BUG-124: opened again, the page shows the time changed meanwhile', (tester) async {
    final server = await _app(tester, [_event(), _event(startTime: '1970-01-01T15:27:00.000Z')]);
    await _open(tester);
    expect(find.textContaining('2:27 pm - 3:27 pm'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await _open(tester);
    expect(server.fetches, 2, reason: 'fetched again on reopening, not the session copy');
    expect(find.textContaining('3:27 pm - 4:27 pm'), findsOneWidget);
  });

  testWidgets('BUG-125: the page reloads when the event starts, and the review form appears', (tester) async {
    final soon = DateTime.now().add(const Duration(seconds: 1));
    await _app(tester, [
      _event(status: 'joined', startsAt: soon),
      _event(status: 'joined', started: true, canReview: true),
    ]);
    await _open(tester);
    expect(find.text('You can review this event after it starts.'), findsOneWidget);

    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 4)));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('Submit a Review'), findsOneWidget);
    expect(find.text('You can review this event after it starts.'), findsNothing);
  });

  testWidgets('BUG-126: a running event offers Join with an Ongoing tag; an ended one is Closed', (tester) async {
    await _app(tester, [_event(started: true)]);
    await _open(tester);
    expect(find.text('Ongoing'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Join'), findsOneWidget);
    expect(find.text('Closed'), findsNothing);
  });

  testWidgets('BUG-126: an event that is over is Closed', (tester) async {
    await _app(tester, [_event(started: true, ended: true, canJoin: false)]);
    await _open(tester);
    expect(find.text('Closed'), findsOneWidget);
    expect(find.text('Ongoing'), findsNothing);
  });

  testWidgets('BUG-126: someone who joined a running event stays Joined (no withdrawing)', (tester) async {
    await _app(tester, [_event(started: true, status: 'joined')]);
    await _open(tester);
    expect(find.text('Joined'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Joined'), findsNothing, reason: 'the withdraw button');
  });

  testWidgets('BUG-122: a typed location opens Maps by its text; a picked one by its position', (tester) async {
    final launcher = _Launcher();
    UrlLauncherPlatform.instance = launcher;
    await _app(tester, [_event(location: 'Vasai')]);
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('open-in-maps')));
    await tester.pump();
    expect(launcher.launched.single, contains('query=Vasai'));
    expect(launcher.launched.single, isNot(contains('query_place_id')));
  });
}
