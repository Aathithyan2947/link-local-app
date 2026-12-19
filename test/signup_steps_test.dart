import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/router/app_router.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/address/data/address_repository.dart';
import 'package:link_local/features/address/presentation/address_proof_gate.dart';
import 'package:link_local/features/address/presentation/address_verify_screen.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/auth/presentation/role_selection_screen.dart';
import 'package:link_local/features/reference/reference_models.dart';
import 'package:link_local/features/reference/reference_repository.dart';
import 'package:link_local/features/referrals/presentation/signup_referral_screen.dart';

/// Records referrals; the code "BADCODE" matches nobody, as the server answers.
class _Addresses implements AddressRepository {
  final referrals = <(String?, int?)>[];

  @override
  Future<void> setReferral({String? referralCode, int? referralSourceId}) async {
    if (referralCode == 'BADCODE') {
      throw ApiException("That referral code isn't valid. Check the member ID and try again.", statusCode: 400);
    }
    referrals.add((referralCode, referralSourceId));
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

/// A new member on the role step; records the role saved.
class _Auth extends AuthController {
  static final roles = <String>[];
  _Auth({this.hasAddress = true});
  final bool hasAddress;

  @override
  AuthState build() => AuthState(
        status: AuthStatus.authenticated,
        user: AppUser(id: 5, userType: 'resident', hasAddress: hasAddress, cityId: 1),
        signupUnfinished: true,
      );

  @override
  Future<void> setUserType(String userType, {bool offerServicesLater = false}) async => roles.add(userType);
}

/// [start] inside a router with the sign-up steps after it as placeholders, so a step's
/// `context.go` lands somewhere visible.
Future<_Addresses> _pump(WidgetTester tester, String start, Widget screen) async {
  tester.view.physicalSize = const Size(1800, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final addresses = _Addresses();
  Widget stub(String name) => Scaffold(body: Text('[$name]'));
  final router = GoRouter(initialLocation: start, routes: [
    GoRoute(path: start, builder: (_, _) => screen),
    for (final (path, name) in [
      (Routes.referral, 'referral'),
      (Routes.roleSelection, 'role'),
      (Routes.serviceCategory, 'services'),
      (Routes.verificationHold, 'hold'),
    ])
      if (path != start) GoRoute(path: path, builder: (_, _) => stub(name)),
  ]);
  _Auth.roles.clear();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      addressRepositoryProvider.overrideWithValue(addresses),
      authControllerProvider.overrideWith(_Auth.new),
      referralSourcesProvider.overrideWith((ref) async => const [ReferralSource(id: 3, source: 'friend', label: 'A friend')]),
    ],
    child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return addresses;
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label).last);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  group('Verify your Address', () {
    testWidgets('upload cards say what to upload, and the privacy note closes the page', (tester) async {
      await _pump(tester, Routes.verifyAddress, const AddressVerifyScreen());
      expect(find.text('Upload Utility bills'), findsOneWidget);
      expect(find.text('Upload any other address proof'), findsOneWidget);
      expect(find.text('Your documents stay private and secure with us. They are never shared publicly.'),
          findsOneWidget);
      expect(find.text('Got a referral code?'), findsNothing, reason: 'the referral has its own step now');
    });

    testWidgets('Submit now needs a proof; Skip goes on to the referral step', (tester) async {
      await _pump(tester, Routes.verifyAddress, const AddressVerifyScreen());
      await _tap(tester, 'Submit now');
      expect(find.text('Choose a proof to upload, or skip for now'), findsOneWidget);
      await _tap(tester, 'Skip for now');
      expect(find.text('[referral]'), findsOneWidget);
    });
  });

  group('Referral step', () {
    testWidgets('nothing filled in goes straight on', (tester) async {
      final addresses = await _pump(tester, Routes.referral, const SignupReferralScreen());
      await _tap(tester, 'Continue');
      expect(addresses.referrals, isEmpty);
      expect(find.text('[role]'), findsOneWidget);
    });

    testWidgets('a code is saved, then on to the role step', (tester) async {
      final addresses = await _pump(tester, Routes.referral, const SignupReferralScreen());
      await tester.enterText(find.byType(TextField), ' ASHA1F2E3D ');
      await _tap(tester, 'Continue');
      expect(addresses.referrals.single, ('ASHA1F2E3D', null));
      expect(find.text('[role]'), findsOneWidget);
    });

    testWidgets('a code that matches nobody is flagged under the field', (tester) async {
      final addresses = await _pump(tester, Routes.referral, const SignupReferralScreen());
      await tester.enterText(find.byType(TextField), 'BADCODE');
      await _tap(tester, 'Continue');
      expect(find.text("That referral code isn't valid. Check the member ID and try again."), findsOneWidget);
      expect(find.text('[role]'), findsNothing);
      expect(addresses.referrals, isEmpty);

      await _tap(tester, 'Skip for now');
      expect(find.text('[role]'), findsOneWidget, reason: 'it can still be skipped');
    });
  });

  group('Do you also provide special services?', () {
    testWidgets('one question; continuing without ticking it makes a resident', (tester) async {
      await _pump(tester, Routes.roleSelection, const RoleSelectionScreen());
      expect(find.text('Do you also provide special services that you can offer the community?'), findsOneWidget);
      expect(
          find.text(
              'Choose this if you are a home baker, tutor or medical services professional, legal professional etc.'),
          findsOneWidget);
      expect(find.text('Resident'), findsNothing, reason: 'no separate resident card any more');

      await _tap(tester, 'Continue');
      expect(_Auth.roles, ['resident']);
      expect(find.text('[hold]'), findsOneWidget);
    });

    testWidgets('ticking it makes a service provider, who then picks a service', (tester) async {
      await _pump(tester, Routes.roleSelection, const RoleSelectionScreen());
      await _tap(tester, 'Yes, I provide services');
      await _tap(tester, 'Continue');
      expect(_Auth.roles, ['service_provider']);
      expect(find.text('[services]'), findsOneWidget);
    });

    testWidgets('ticking it again undoes it', (tester) async {
      await _pump(tester, Routes.roleSelection, const RoleSelectionScreen());
      await _tap(tester, 'Yes, I provide services');
      await _tap(tester, 'Yes, I provide services');
      await _tap(tester, 'Continue');
      expect(_Auth.roles, ['resident']);
    });
  });

  testWidgets('a member who skipped the address is asked for it before an action, not for a proof',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [authControllerProvider.overrideWith(() => _Auth(hasAddress: false))],
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAddressProofRequired(context, action: 'join a group'),
              child: const Text('join'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('join'));
    await tester.pumpAndSettle();
    expect(find.text('Add your address'), findsNWidgets(2), reason: 'the title and the button');
    expect(find.text('Add your address and its proof to join a group.'), findsOneWidget);
    expect(find.text('Address proof mandatory'), findsNothing);
  });
}
