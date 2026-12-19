import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/router/app_router.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/auth/presentation/role_selection_screen.dart';
import 'package:link_local/features/business/data/business_repository.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/reference/reference_models.dart';
import 'package:link_local/features/reference/reference_repository.dart';
import 'package:link_local/features/services/data/service_profile_repository.dart';
import 'package:link_local/features/services/presentation/service_category_screen.dart';

/// Everything the member does, in order: services saved and role changes.
final _log = <String>[];

/// Signed in as [userType]; records role changes, and refuses going back to resident with
/// [stopError] (the server's answer while there are open orders).
class _Auth extends AuthController {
  _Auth(this.userType);
  final String userType;
  static Object? stopError;

  @override
  AuthState build() => AuthState(
        status: AuthStatus.authenticated,
        user: AppUser(id: 70, userType: userType, name: 'Asha', hasAddress: true, hasServices: userType != 'resident'),
      );

  @override
  Future<void> setUserType(String userType, {bool offerServicesLater = false}) async {
    if (userType == 'resident' && stopError != null) throw stopError!;
    _log.add('role:$userType${offerServicesLater ? ' (maybe later)' : ''}');
  }

  @override
  Future<void> refreshUser() async {}
}

const _categories = [
  ServiceCategory(id: 1, name: 'Fitness', subcategories: [
    ServiceSubcategory(id: 11, name: 'Yoga instructor', categoryId: 1),
    ServiceSubcategory(id: 12, name: 'Zumba trainer', categoryId: 1),
  ]),
];

class _Services implements ServiceProfileRepository {
  _Services({this.fields = const []});
  final List<CustomField> fields;

  @override
  Future<void> saveServiceTypes(List<int> subcategoryIds, {List<Map<String, dynamic>> customServices = const []}) async =>
      _log.add('service:${subcategoryIds.join(',')}');

  @override
  Future<List<CustomField>> getCustomFields() async => fields;

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

ProfileDetail _provider() => ProfileDetail.fromJson({
      'id': 7,
      'name': 'Asha',
      'user': {'id': 70, 'userType': 'service_provider'},
      'serviceTypes': [
        {
          'id': 111,
          'subcategoryId': 11,
          'subcategory': {'id': 11, 'name': 'Yoga instructor', 'isActive': true},
        },
      ],
    });

List<Override> _overrides(String userType, _Services services) => [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(() => _Auth(userType)),
      myProfileProvider.overrideWith((ref) async => _provider()),
      serviceCategoriesProvider.overrideWith((ref) async => _categories),
      serviceProfileRepositoryProvider.overrideWithValue(services),
      myProviderFeaturesProvider.overrideWith((ref) async => (hasMenu: false, hasDateBooking: false)),
      myAvailabilityProvider.overrideWith((ref) => Completer<Never>().future),
    ];

/// Opens [screen] from a plain page, so popping it lands back on "open".
Future<void> _open(WidgetTester tester, String userType, Widget screen, {_Services? services}) async {
  tester.view.physicalSize = const Size(1800, 4200);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  _log.clear();
  _Auth.stopError = null;
  await tester.pumpWidget(ProviderScope(
    overrides: _overrides(userType, services ?? _Services()),
    child: MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => screen)),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  group('sign-up: "Maybe later" to offering services', () {
    Future<void> openRoleStep(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1800, 4200);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      _log.clear();
      final router = GoRouter(initialLocation: Routes.roleSelection, routes: [
        GoRoute(path: Routes.roleSelection, builder: (_, _) => const RoleSelectionScreen()),
        GoRoute(path: Routes.serviceCategory, builder: (_, _) => const Scaffold(body: Text('[services]'))),
        GoRoute(path: Routes.verificationHold, builder: (_, _) => const Scaffold(body: Text('[hold]'))),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [authControllerProvider.overrideWith(() => _Auth('resident'))],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('is recorded, and they join as a resident', (tester) async {
      await openRoleStep(tester);
      expect(find.text('I might offer services in future'), findsOneWidget);
      await _tap(tester, 'Maybe later');
      await _tap(tester, 'Continue');
      expect(_log, ['role:resident (maybe later)']);
      expect(find.text('[hold]'), findsOneWidget);
    });

    testWidgets('"Yes" and "Maybe later" are either-or', (tester) async {
      await openRoleStep(tester);
      await _tap(tester, 'Yes, I provide services');
      await _tap(tester, 'Maybe later');
      await _tap(tester, 'Continue');
      expect(_log, ['role:resident (maybe later)'], reason: 'Maybe later replaced Yes');
    });

    testWidgets('picking Yes after Maybe later makes a provider', (tester) async {
      await openRoleStep(tester);
      await _tap(tester, 'Maybe later');
      await _tap(tester, 'Yes, I provide services');
      await _tap(tester, 'Continue');
      expect(_log, ['role:service_provider']);
      expect(find.text('[services]'), findsOneWidget);
    });

    testWidgets('neither: a plain resident, nothing recorded', (tester) async {
      await openRoleStep(tester);
      await _tap(tester, 'Continue');
      expect(_log, ['role:resident']);
    });
  });

  group('a resident offering services after sign-up', () {
    testWidgets('picks a service, confirms, and the service is saved before the role', (tester) async {
      await _open(tester, 'resident', const ServiceCategoryScreen(becomeProvider: true));
      expect(find.text('Offer your services'), findsOneWidget);
      await _tap(tester, 'Yoga instructor');
      await _tap(tester, 'Continue');
      expect(find.text('Start offering Yoga instructor?'), findsOneWidget);
      expect(_log, isEmpty, reason: 'nothing changes before they confirm');

      await _tap(tester, 'Start');
      expect(_log, ['service:11', 'role:service_provider'],
          reason: 'never a provider without a service, even for a moment');
      expect(find.text("You're now listed as a Yoga instructor provider"), findsOneWidget);
      expect(find.text('open'), findsOneWidget, reason: 'back where they came from');
    });

    testWidgets('with setup questions, they are offered right away', (tester) async {
      final field = CustomField(
        fieldId: 1,
        subcategoryId: 11,
        subcategoryName: 'Yoga instructor',
        category: 'basic_details',
        fieldName: 'Years of experience',
        fieldType: 'text',
        isRequired: false,
      );
      await _open(tester, 'resident', const ServiceCategoryScreen(becomeProvider: true),
          services: _Services(fields: [field]));
      await _tap(tester, 'Yoga instructor');
      await _tap(tester, 'Continue');
      await _tap(tester, 'Start');
      expect(find.text('Set up Yoga instructor now?'), findsOneWidget);
      await _tap(tester, 'Later');
      expect(find.text("You're now listed as a Yoga instructor provider"), findsOneWidget);
    });

    testWidgets('Cancel changes nothing', (tester) async {
      await _open(tester, 'resident', const ServiceCategoryScreen(becomeProvider: true));
      await _tap(tester, 'Yoga instructor');
      await _tap(tester, 'Continue');
      await _tap(tester, 'Cancel');
      expect(_log, isEmpty);
      expect(find.text('Offer your services'), findsOneWidget);
    });
  });

  group('My Service: Stop offering services', () {
    testWidgets('after confirming, they go back to being a resident', (tester) async {
      await _open(tester, 'service_provider', const ServiceCategoryScreen(editing: true));
      await _tap(tester, 'Stop offering services');
      expect(find.text('Stop offering services?'), findsOneWidget);
      await _tap(tester, 'Stop offering');
      expect(_log, ['role:resident']);
      expect(find.text("You've stopped offering services"), findsOneWidget);
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets("is refused while they have open orders, and says why", (tester) async {
      await _open(tester, 'service_provider', const ServiceCategoryScreen(editing: true));
      _Auth.stopError = ApiException('Finish or cancel your open orders first.', statusCode: 409, code: 'OPEN_ORDERS');
      await _tap(tester, 'Stop offering services');
      await _tap(tester, 'Stop offering');
      expect(find.text('Finish or cancel your open orders first.'), findsOneWidget);
      expect(find.text('My Service'), findsOneWidget, reason: 'still on My Service');
      expect(_log, isEmpty);
    });

    testWidgets('Cancel keeps them a provider', (tester) async {
      await _open(tester, 'service_provider', const ServiceCategoryScreen(editing: true));
      await _tap(tester, 'Stop offering services');
      await _tap(tester, 'Cancel');
      expect(_log, isEmpty);
    });
  });

  test('"Maybe later" comes from the account, and only counts for residents', () {
    AppUser me(String userType, String? at) => AppUser.fromJson({
          'id': 5,
          'userType': userType,
          'offerServicesLaterAt': ?at,
          'profile': {'name': 'Asha'},
        });
    expect(me('resident', '2026-12-19T06:30:00.000Z').mayOfferServicesLater, isTrue);
    expect(me('resident', '2026-12-19T06:30:00.000Z').offerServicesLaterAt!.isAtSameMomentAs(DateTime.utc(2026, 12, 19, 6, 30)),
        isTrue);
    expect(me('resident', null).mayOfferServicesLater, isFalse);
    expect(me('service_provider', '2026-12-19T06:30:00.000Z').mayOfferServicesLater, isFalse,
        reason: 'kept after they become a provider, but no more reminders');
  });
}
