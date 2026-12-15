import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/referrals/data/invite_rules.dart';
import 'package:link_local/features/referrals/data/referral_models.dart';
import 'package:link_local/features/referrals/data/referrals_repository.dart';
import 'package:link_local/features/referrals/presentation/referrals_screen.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);
}

class _Launcher extends UrlLauncherPlatform with MockPlatformInterfaceMixin {
  final launched = <String>[];
  bool opens = true;
  @override
  Future<bool> canLaunch(String url) async => true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add(url);
    return opens;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Referrals implements ReferralsRepository {
  final invites = <({String? name, String? phone})>[];
  final channels = <String?>[];
  @override
  Future<void> sendInvite({String? name, String? phone, String? channel}) async {
    invites.add((name: name, phone: phone));
    channels.add(channel);
  }
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

ReferralSummary _summary(List<Map<String, dynamic>> referred, {int dailySent = 0}) => ReferralSummary.fromJson({
  'inviteCode': 'AATH94894D',
  'invitedCount': referred.length,
  'dailyLimit': 500,
  'dailySent': dailySent,
  'pointsPerReferral': 200,
  'referred': referred,
});

/// Answers the system share sheet with [result]: '' = closed without sharing,
/// 'dev.fluttercommunity.plus/share/unavailable' = the phone can't tell, anything else = shared.
List<String?> _fakeShareSheet(WidgetTester tester, String result) {
  final shared = <String?>[];
  const channel = MethodChannel('dev.fluttercommunity.plus/share');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    shared.add((call.arguments as Map)['text'] as String?);
    return result;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  return shared;
}

Future<(_Referrals, _Launcher)> _open(WidgetTester tester,
    {List<Map<String, dynamic>> referred = const [], int dailySent = 0}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final repo = _Referrals();
  final launcher = _Launcher();
  UrlLauncherPlatform.instance = launcher;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(Dio()),
        authControllerProvider.overrideWith(_SignedOut.new),
        referralsRepositoryProvider.overrideWithValue(repo),
        referralsProvider.overrideWith((ref) async => _summary(referred, dailySent: dailySent)),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const ReferralsScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (repo, launcher);
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.text('Share'));
  await tester.pumpAndSettle();
}

Finder get _name => find.widgetWithText(TextField, 'Name (optional)');
Finder get _mobile => find.widgetWithText(TextField, 'Mobile number');
String _text(WidgetTester tester, Finder f) => tester.widget<TextField>(f).controller!.text;
VoidCallback? _sendButton(WidgetTester tester) =>
    tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Send via WhatsApp')).onPressed;

void main() {
  group('rules', () {
    test('mobile', () {
      expect(inviteMobileError('9876543210'), isNull);
      expect(inviteMobileError('+91 98765-43210'), isNull);
      expect(inviteMobileError('5876543210'), isNotNull, reason: 'Indian mobiles start 6–9');
      expect(inviteMobileError('98765'), isNotNull);
      expect(inviteMobileError('712345678999904940494040494'), isNotNull);
      expect(formatIndianMobile('9876543210'), '98765 43210');
    });
    test('name', () {
      expect(inviteNameError(''), isNull, reason: 'optional');
      expect(inviteNameError("Ravi K. D'Souza-Rao"), isNull);
      expect(inviteNameError('रवि कुमार'), isNull, reason: 'any alphabet');
      expect(inviteNameError('Ravi123'), 'Name can have letters and spaces only');
      expect(inviteNameError('a' * 51), 'Name can be at most 50 characters');
    });
  });

  group('invite sheet', () {
    testWidgets('the number stops at 10 digits (the long number from the report)', (tester) async {
      await _open(tester);
      await _openSheet(tester);
      await tester.enterText(_mobile, '712345678999904940494040494');
      await tester.pump();
      expect(_text(tester, _mobile), '7123456789');
    });

    testWidgets('a pasted "+91 98765-43210" becomes 9876543210, and is what gets sent', (tester) async {
      final (repo, launcher) = await _open(tester);
      await _openSheet(tester);
      await tester.enterText(_mobile, '+91 98765-43210');
      await tester.pump();
      expect(_text(tester, _mobile), '9876543210');

      await tester.tap(find.text('Send via WhatsApp'));
      await tester.pumpAndSettle();
      expect(launcher.launched.single, startsWith('https://wa.me/919876543210?text='));
      await tester.tap(find.text('Sent'));
      await tester.pumpAndSettle();
      expect(repo.invites.single.phone, '9876543210');
    });

    testWidgets('a number starting with 5, or too short, shows the error and Send stays off', (tester) async {
      await _open(tester);
      await _openSheet(tester);
      expect(_sendButton(tester), isNull, reason: 'nothing entered yet');

      await tester.enterText(_mobile, '5876543210');
      await tester.pump();
      expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);
      expect(_sendButton(tester), isNull);

      await tester.enterText(_mobile, '98765');
      await tester.pump();
      expect(_sendButton(tester), isNull);

      await tester.enterText(_mobile, '9876543210');
      await tester.pump();
      expect(find.text('Enter a valid 10-digit mobile number'), findsNothing);
      expect(_sendButton(tester), isNotNull);
    });

    testWidgets('the name stops at 50 characters and rejects digits', (tester) async {
      await _open(tester);
      await _openSheet(tester);
      await tester.enterText(_name, 'a' * 60);
      await tester.pump();
      expect(_text(tester, _name).length, 50);
      expect(find.text('50/50'), findsOneWidget, reason: 'the live counter');

      await tester.enterText(_name, 'Ravi123');
      await tester.enterText(_mobile, '9876543210');
      await tester.pump();
      expect(find.text('Name can have letters and spaces only'), findsOneWidget);
      expect(_sendButton(tester), isNull);
    });
  });

  group('people you referred', () {
    testWidgets('a number-only invite shows the number, not "Member"', (tester) async {
      await _open(tester, referred: [
        {'name': '9876543210', 'invitedName': null, 'phone': '9876543210', 'status': 'sent'},
      ]);
      expect(find.text('98765 43210'), findsOneWidget);
      expect(find.text('Member'), findsNothing);
    });

    testWidgets('a named invite shows the name, with the number beneath', (tester) async {
      await _open(tester, referred: [
        {'name': 'Ravi', 'invitedName': 'Ravi', 'phone': '9876543210', 'status': 'sent'},
      ]);
      expect(find.text('Ravi'), findsOneWidget);
      expect(find.textContaining('98765 43210 · Invite sent'), findsOneWidget);
    });

    testWidgets("someone who signed up with the code directly shows their name only", (tester) async {
      await _open(tester, referred: [
        {'name': 'Meena', 'profileName': 'Meena', 'status': 'complete_registration'},
      ]);
      expect(find.text('Meena'), findsOneWidget);
      expect(find.textContaining('Joined via your invite'), findsOneWidget);
      expect(find.textContaining('98'), findsNothing, reason: 'no phone shown');
    });
  });

  group('referral points (set per city by the admin; earned once the friend is verified)', () {
    testWidgets('says what a referral earns, and counts invites as shared (BUG-050)', (tester) async {
      await _open(tester);
      expect(find.text('Invites shared'), findsOneWidget);
      expect(find.text('People Invited'), findsNothing);
      expect(find.text('You earn 200 points when a friend joins with your code and is verified.'), findsOneWidget);
    });

    testWidgets('invite sent, signed up waiting for verification, and points earned', (tester) async {
      await _open(tester, referred: [
        {'name': 'Ravi', 'invitedName': 'Ravi', 'phone': '9876543210', 'status': 'sent'},
        {'name': 'Asha', 'profileName': 'Asha', 'status': 'partial_registration', 'pointsCredited': 0},
        {'name': 'Meena', 'profileName': 'Meena', 'status': 'complete_registration', 'pointsCredited': 200},
      ]);
      Finder tile(String name) => find.ancestor(of: find.text(name), matching: find.byType(Row)).first;
      expect(find.descendant(of: tile('Ravi'), matching: find.text('Pending')), findsOneWidget);
      expect(find.descendant(of: tile('Asha'), matching: find.text('Signed up')), findsOneWidget);
      expect(find.text('Signed up · points when verified'), findsOneWidget);
      expect(find.descendant(of: tile('Meena'), matching: find.text('+200 points')), findsOneWidget);
    });

    testWidgets('a referral from before points waited for verification still reads Registered', (tester) async {
      await _open(tester, referred: [
        {'name': 'Old', 'profileName': 'Old', 'status': 'complete_registration'},
      ]);
      expect(find.text('Registered'), findsNWidgets(2), reason: 'the tile chip and the stat label');
    });
  });

  group('BUG-050: an invite counts once it has gone out', () {
    Future<void> whatsApp(WidgetTester tester, {String name = 'Asha'}) async {
      await _openSheet(tester);
      await tester.enterText(_name, name);
      await tester.enterText(_mobile, '9876543210');
      await tester.pump();
      await tester.tap(find.text('Send via WhatsApp'));
      await tester.pumpAndSettle();
    }

    testWidgets('WhatsApp: nothing counts until they say it was sent', (tester) async {
      final (repo, launcher) = await _open(tester);
      await whatsApp(tester);
      expect(launcher.launched, hasLength(1), reason: 'WhatsApp opened');
      expect(repo.invites, isEmpty, reason: 'opening WhatsApp is not sending');
      expect(find.text('Did you send the invite?'), findsOneWidget);
      expect(find.text('It counts as shared once your WhatsApp message to Asha has gone.'), findsOneWidget);
      await tester.tap(find.text('Sent'));
      await tester.pumpAndSettle();
      expect(repo.invites.single, (name: 'Asha', phone: '9876543210'));
      expect(repo.channels, ['whatsapp']);
      expect(find.text('Invite shared'), findsOneWidget);
    });

    testWidgets('WhatsApp: "Not sent" (back without sending) counts nothing', (tester) async {
      final (repo, _) = await _open(tester);
      await whatsApp(tester);
      await tester.tap(find.text('Not sent'));
      await tester.pumpAndSettle();
      expect(repo.invites, isEmpty);
      expect(find.text('Invite shared'), findsNothing);
    });

    testWidgets("WhatsApp that doesn't open counts nothing and says so", (tester) async {
      final (repo, launcher) = await _open(tester);
      launcher.opens = false;
      await whatsApp(tester);
      expect(find.text("Couldn't open WhatsApp"), findsOneWidget);
      expect(find.text('Did you send the invite?'), findsNothing);
      expect(repo.invites, isEmpty);
    });

    testWidgets("at today's limit, WhatsApp isn't opened for a new number", (tester) async {
      final (repo, launcher) = await _open(tester, dailySent: 500);
      await whatsApp(tester);
      expect(launcher.launched, isEmpty);
      expect(find.text("You've reached today's referral limit of 500."), findsOneWidget);
      expect(repo.invites, isEmpty);
    });

    testWidgets("at today's limit, a number invited before can still be sent again", (tester) async {
      final (_, launcher) = await _open(tester,
          dailySent: 500, referred: [{'name': 'Asha', 'invitedName': 'Asha', 'phone': '9876543210', 'status': 'sent'}]);
      await whatsApp(tester);
      expect(launcher.launched, hasLength(1));
    });

    testWidgets('Share another way, closed without sharing: nothing counts', (tester) async {
      final (repo, _) = await _open(tester);
      final shared = _fakeShareSheet(tester, '');
      await _openSheet(tester);
      await tester.tap(find.text('Share another way'));
      await tester.pumpAndSettle();
      expect(shared.single, contains('AATH94894D'), reason: 'the share sheet opened with the code');
      expect(repo.invites, isEmpty);
    });

    testWidgets('Share another way, shared: counts once', (tester) async {
      final (repo, _) = await _open(tester);
      _fakeShareSheet(tester, 'com.whatsapp');
      await _openSheet(tester);
      await tester.tap(find.text('Share another way'));
      await tester.pumpAndSettle();
      expect(repo.channels, ['other']);
      expect(repo.invites.single.phone, isNull);
      expect(find.text('Invite shared'), findsOneWidget);
    });

    testWidgets("Share another way where the phone can't tell: asks, and counts only on Sent", (tester) async {
      final (repo, _) = await _open(tester);
      _fakeShareSheet(tester, 'dev.fluttercommunity.plus/share/unavailable');
      await _openSheet(tester);
      await tester.tap(find.text('Share another way'));
      await tester.pumpAndSettle();
      expect(find.text('It counts as shared once your message has gone.'), findsOneWidget);
      await tester.tap(find.text('Not sent'));
      await tester.pumpAndSettle();
      expect(repo.invites, isEmpty);
    });

    testWidgets('copying the code is not sharing it: nothing counts', (tester) async {
      final (repo, _) = await _open(tester);
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(find.text('Invite code copied'), findsOneWidget);
      expect(repo.invites, isEmpty);
    });
  });
}
