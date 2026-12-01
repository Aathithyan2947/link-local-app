import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/router/app_router.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/core/widgets/primary_button.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/business/data/business_repository.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/reference/reference_models.dart';
import 'package:link_local/features/reference/reference_repository.dart';
import 'package:link_local/features/services/data/service_profile_repository.dart';
import 'package:link_local/features/services/presentation/category_fields_form_screen.dart';
import 'package:link_local/features/services/presentation/service_category_screen.dart';

class _Provider extends AuthController {
  @override
  AuthState build() => const AuthState(
        status: AuthStatus.authenticated,
        user: AppUser(id: 70, userType: 'service_provider', name: 'Asha', hasAddress: true, hasServices: true),
      );
  @override
  Future<void> refreshUser() async {}
}

const _names = {11: 'Yoga instructor', 12: 'Zumba trainer', 21: 'Hair stylist', 31: 'Pottery classes'};

ProfileDetail _profileWith(int? service, {bool pending = false}) => ProfileDetail.fromJson({
      'id': 7,
      'name': 'Asha',
      'user': {'id': 70, 'userType': 'service_provider'},
      'serviceTypes': [
        if (service != null)
          {
            'id': 100 + service,
            'subcategoryId': service,
            'subcategory': {'id': service, 'name': _names[service], 'isActive': !pending},
          },
      ],
    });

const _categories = [
  ServiceCategory(id: 1, name: 'Fitness', subcategories: [
    ServiceSubcategory(id: 11, name: 'Yoga instructor', categoryId: 1),
    ServiceSubcategory(id: 12, name: 'Zumba trainer', categoryId: 1),
    ServiceSubcategory(id: 13, name: 'Other', categoryId: 1),
  ]),
  ServiceCategory(id: 2, name: 'Beauticians', subcategories: [
    ServiceSubcategory(id: 21, name: 'Hair stylist', categoryId: 2),
  ]),
];

CustomField _field(int id, int service, String category, String name, {String? value}) => CustomField(
      fieldId: id,
      subcategoryId: service,
      subcategoryName: _names[service] ?? 'Service $service',
      category: category,
      fieldName: name,
      fieldType: 'text',
      isRequired: false,
      value: value,
    );

/// A provider with one service. Saving one switches the profile and the setup questions
/// (as the server does: only the current service's questions come back).
class _Services implements ServiceProfileRepository {
  _Services(this.current, {this.pending = false, this.fieldsByService = const {}});
  int? current;
  bool pending;
  final Map<int, List<CustomField>> fieldsByService;
  final savedIds = <List<int>>[];
  final savedCustom = <List<Map<String, dynamic>>>[];

  ProfileDetail get profile => _profileWith(current, pending: pending);

  @override
  Future<void> saveServiceTypes(List<int> subcategoryIds, {List<Map<String, dynamic>> customServices = const []}) async {
    savedIds.add(subcategoryIds);
    savedCustom.add(customServices);
    if (subcategoryIds.isNotEmpty) {
      current = subcategoryIds.single;
      pending = false;
    }
  }

  @override
  Future<List<CustomField>> getCustomFields() async => fieldsByService[current] ?? const [];
  @override
  Future<void> saveCustomFields(List<Map<String, dynamic>> values) async {}

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

List<Override> _overrides(_Services services) => [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_Provider.new),
      myProfileProvider.overrideWith((ref) async => services.profile),
      serviceCategoriesProvider.overrideWith((ref) async => _categories),
      serviceProfileRepositoryProvider.overrideWithValue(services),
      myProviderFeaturesProvider.overrideWith((ref) async => (hasMenu: false, hasDateBooking: false)),
      myAvailabilityProvider.overrideWith((ref) => Completer<Never>().future),
    ];

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1800, 4200);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Opens [screen] from a plain page, so popping it lands somewhere.
Future<void> _open(WidgetTester tester, _Services services, Widget screen) async {
  _tall(tester);
  await tester.pumpWidget(ProviderScope(
    overrides: _overrides(services),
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

Finder _row(String name) => find.byKey(ValueKey('service-${_names.entries.firstWhere((e) => e.value == name).key}'));
bool _picked(WidgetTester tester, String name) =>
    find.descendant(of: _row(name), matching: find.byIcon(Icons.check_circle)).evaluate().isNotEmpty;
bool _buttonOn(WidgetTester tester, String label) =>
    tester.widget<PrimaryButton>(find.widgetWithText(PrimaryButton, label)).onPressed != null;

void main() {
  group('BUG-077/107: sign-up picks one service (Figma Frame 11)', () {
    Future<_Services> openSignup(WidgetTester tester) async {
      _tall(tester);
      final services = _Services(null);
      final router = GoRouter(initialLocation: '/pick', routes: [
        GoRoute(path: '/pick', builder: (_, _) => const ServiceCategoryScreen()),
        GoRoute(path: Routes.verificationHold, builder: (_, _) => const Scaffold(body: Text('Verification hold'))),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: _overrides(services),
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ));
      await tester.pumpAndSettle();
      return services;
    }

    testWidgets('one list with icons, no category headings, Other at the end; Continue waits for a pick',
        (tester) async {
      await openSignup(tester);
      expect(find.text('Your Service'), findsOneWidget);
      expect(find.text('Search your service...'), findsOneWidget);
      for (final name in ['Yoga instructor', 'Zumba trainer', 'Hair stylist', 'Other']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      expect(find.text('FITNESS'), findsNothing, reason: 'the Figma list has no category headings');
      expect(find.text('Other'), findsOneWidget, reason: "each category's own Other folds into the one at the end");
      expect(
        tester.getTopLeft(find.text('Other')).dy,
        greaterThan(tester.getTopLeft(find.text('Hair stylist')).dy),
      );
      expect(_buttonOn(tester, 'Continue'), isFalse);
      expect(find.textContaining('Continue ('), findsNothing, reason: 'no count: there is only ever one');
    });

    testWidgets('picking a service replaces the earlier pick, and Continue saves just that one', (tester) async {
      final services = await openSignup(tester);
      await tester.tap(find.text('Yoga instructor'));
      await tester.pump();
      expect(_picked(tester, 'Yoga instructor'), isTrue);
      await tester.tap(find.text('Hair stylist'));
      await tester.pump();
      expect(_picked(tester, 'Hair stylist'), isTrue);
      expect(_picked(tester, 'Yoga instructor'), isFalse);

      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(services.savedIds.single, [21]);
      expect(services.savedCustom.single, isEmpty);
      expect(find.text('Verification hold'), findsOneWidget);
    });

    testWidgets('Other takes a typed name (60 at most) and clears a picked service', (tester) async {
      final services = await openSignup(tester);
      await tester.tap(find.text('Zumba trainer'));
      await tester.pump();
      await tester.tap(find.text('Other'));
      await tester.pump();
      expect(_picked(tester, 'Zumba trainer'), isFalse);
      expect(_buttonOn(tester, 'Continue'), isFalse, reason: 'Other needs a name first');

      final name = find.byKey(const ValueKey('other-service-name'));
      await tester.enterText(name, 'P' * 75);
      await tester.pump();
      expect(tester.widget<TextField>(name).controller!.text.length, kCustomServiceMaxLength);
      await tester.enterText(name, 'Pottery classes');
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(services.savedIds.single, isEmpty);
      expect(services.savedCustom.single, [
        {'name': 'Pottery classes'},
      ]);
    });

    testWidgets('search narrows the list by service or category; Other stays', (tester) async {
      await openSignup(tester);
      await tester.enterText(find.byKey(const ValueKey('service-search')), 'beaut');
      await tester.pump();
      expect(find.text('Hair stylist'), findsOneWidget, reason: 'matches its category');
      expect(find.text('Yoga instructor'), findsNothing);
      expect(find.text('Other'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('service-search')), 'zzz');
      await tester.pump();
      expect(find.text('No matching services. Add yours under “Other” below.'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.text('Yoga instructor'), findsOneWidget);
    });
  });

  group('BUG-107: My Service changes the one service', () {
    testWidgets('opens on the current service; Save waits for a change, which is confirmed first', (tester) async {
      final services = _Services(11);
      await _open(tester, services, const ServiceCategoryScreen(editing: true));
      expect(find.text('My Service'), findsOneWidget);
      expect(_picked(tester, 'Yoga instructor'), isTrue);
      expect(_buttonOn(tester, 'Save'), isFalse, reason: 'nothing changed yet');

      await tester.tap(find.text('Zumba trainer'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Change your service?'), findsOneWidget);
      expect(
        find.text('Your profile will show Zumba trainer instead of Yoga instructor. '
            'Your answers for Yoga instructor are kept if you switch back.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(services.savedIds, isEmpty);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      expect(services.savedIds.single, [12]);
      expect(find.text('Service updated'), findsOneWidget);
      expect(find.byType(ServiceCategoryScreen), findsNothing);
    });

    testWidgets('a typed-in service waiting for approval shows as the current one', (tester) async {
      final services = _Services(31, pending: true);
      await _open(tester, services, const ServiceCategoryScreen(editing: true));
      expect(find.text('Pottery classes'), findsOneWidget);
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(_picked(tester, 'Pottery classes'), isTrue);

      await tester.tap(find.text('Yoga instructor'));
      await tester.pump();
      expect(_picked(tester, 'Pottery classes'), isFalse);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
      expect(services.savedIds.single, [11]);
    });

    testWidgets('a new service with setup questions offers to set it up now', (tester) async {
      final services = _Services(11, fieldsByService: {
        21: [_field(2, 21, 'payment', 'Fee per visit')],
      });
      await _open(tester, services, const ServiceCategoryScreen(editing: true));
      await tester.tap(find.text('Hair stylist'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();

      expect(find.text('Set up Hair stylist now?'), findsOneWidget);
      await tester.tap(find.text('Set up now'));
      await tester.pumpAndSettle();
      expect(find.byType(CategoryFieldsFormScreen), findsOneWidget);
      expect(find.text('Payment & Fee'), findsOneWidget);
    });
  });

  group('BUG-077: Basic Details shows the service, with Change', () {
    Future<_Services> openDetails(WidgetTester tester, Map<int, List<CustomField>> fields, {List<String>? next}) async {
      final services = _Services(11, fieldsByService: fields);
      await _open(
        tester,
        services,
        CategoryFieldsFormScreen(category: 'basic_details', categoryLabel: 'Basic Details', nextCategories: next),
      );
      return services;
    }

    Future<void> changeTo(WidgetTester tester, String name) async {
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('service-row')), matching: find.text('Change')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();
    }

    final yoga = {
      11: [_field(1, 11, 'basic_details', 'Your Name', value: 'Asha'), _field(3, 11, 'payment', 'Fee per class')],
    };

    testWidgets('the service sits at the top of the step', (tester) async {
      await openDetails(tester, yoga, next: ['payment']);
      expect(find.text('Service'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('service-row')), matching: find.text('Yoga instructor')),
          findsOneWidget);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('service-row'))).dy,
        lessThan(tester.getTopLeft(find.text('Your Name')).dy),
      );
    });

    testWidgets('changing it reloads the step with the new service\'s questions and steps', (tester) async {
      await openDetails(tester, {
        ...yoga,
        21: [_field(5, 21, 'basic_details', 'Salon name')],
      }, next: ['payment']);
      expect(find.text('Next'), findsOneWidget);

      await changeTo(tester, 'Hair stylist');
      expect(find.byType(ServiceCategoryScreen), findsNothing, reason: 'back on Basic Details, no setup prompt');
      expect(find.descendant(of: find.byKey(const ValueKey('service-row')), matching: find.text('Hair stylist')),
          findsOneWidget);
      expect(find.text('Salon name'), findsOneWidget);
      expect(find.text('Your Name'), findsNothing);
      expect(find.text('Confirm'), findsOneWidget, reason: 'Hair stylist has no step after Basic Details');
    });

    testWidgets('a new service without Basic Details questions moves on to its first step', (tester) async {
      await openDetails(tester, {
        ...yoga,
        21: [_field(6, 21, 'payment', 'Fee per visit')],
      }, next: ['payment']);
      await changeTo(tester, 'Hair stylist');
      expect(find.text('Payment & Fee'), findsOneWidget);
      expect(find.text('Fee per visit'), findsOneWidget);
    });
  });
}
