import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/widgets/refresh_while_visible.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/profile/presentation/notification_settings_screen.dart';

class _Server implements ProfileRepository {
  final saved = <Map<String, bool>>[];
  bool broken = false;

  @override
  Future<Map<String, bool>> getNotificationPrefs() async => {
        'notifyApp': true,
        'notifyWhatsapp': true,
        'notifyEmail': true,
        'alertMessages': true,
        'alertOrders': true,
        'alertPayments': true,
        'alertComments': true,
        'alertEvents': false,
        'alertGroups': true,
      };

  @override
  Future<void> setNotificationPrefs(Map<String, bool> values) async {
    if (broken) throw DioException(requestOptions: RequestOptions(path: '/x'));
    saved.add(values);
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  testWidgets('comments, events and groups have their own switches; WhatsApp and email are gone', (tester) async {
    final server = _Server();
    await tester.pumpWidget(ProviderScope(
      overrides: [profileRepositoryProvider.overrideWithValue(server)],
      child: const MaterialApp(home: NotificationSettingsScreen()),
    ));
    await tester.pumpAndSettle();
    bool on(String label) => tester.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, label)).value;
    expect([on('Messages'), on('Comments & replies'), on('Events'), on('Groups')], [true, true, false, true]);
    expect(find.textContaining('Whatsapp'), findsNothing, reason: 'nothing is sent there yet');
    expect(find.textContaining('Email'), findsNothing);

    await tester.tap(find.text('Groups'));
    await tester.pumpAndSettle();
    expect(server.saved, [
      {'alertGroups': false}
    ]);
    expect(on('Groups'), isFalse);

    server.broken = true;
    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    expect(on('Events'), isFalse, reason: "it wasn't saved, so it goes back");
    expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
  });

  testWidgets('RefreshWhileVisible: only while its page is on screen, and at once on coming back', (tester) async {
    var refreshes = 0, returns = 0;
    await tester.pumpWidget(MaterialApp(
      home: RefreshWhileVisible(
        every: const Duration(seconds: 10),
        onRefresh: () => refreshes++,
        onReturn: () => returns++,
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const Scaffold(body: BackButton()))),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 21));
    expect(refreshes, 2);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 30));
    expect(refreshes, 2, reason: 'another page is over it');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(seconds: 30));
    expect(refreshes, 2, reason: 'the app is in the background');
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    expect((refreshes, returns), (2, 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    expect(refreshes, 2);
  });
}
