// Package B on the device: BUG-077 (the service page from Figma "Frame 11") and BUG-107 (a
// provider offers one service), through the real app against the test backend: a new provider
// picks one service, and an existing one changes theirs from My Service and from the Service
// row on Basic Details, keeping their answers.
//
// Run: see integration_test/support/harness.dart.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/features/home/presentation/home_feed_screen.dart';
import 'package:link_local/features/home/presentation/tabs/profile_tab.dart';
import 'package:link_local/features/services/presentation/category_fields_form_screen.dart';
import 'package:link_local/features/services/presentation/service_category_screen.dart';

import 'support/harness.dart';

const homeBaker = 1;
const tutor = 11;

void main() {
  initIntegrationTest();
  final api = TestApi();

  late SeededUser newcomer; // a provider who hasn't picked a service yet
  late SeededUser teacher; // a Tutor with an answer on Basic Details
  late String stamp;

  Future<SeededUser> provider(String label, {int? service}) async {
    final u = await api.createMember(
      name: 'Pb $label $stamp',
      email: 'pb.$label.${uniqueStamp().digits}@example.com',
      apartment: 'Pb Towers $stamp',
    );
    TestApi.ok(await api.send('PATCH', '/profiles/me/user-type', token: u.token, body: {'userType': 'service_provider'}),
        'provider $label');
    if (service != null) {
      TestApi.ok(
          await api.send('POST', '/profiles/me/service-types', token: u.token, body: {
            'subcategoryIds': [service],
          }),
          'service for $label');
    }
    return u;
  }

  Future<List<dynamic>> servicesOf(SeededUser u) async =>
      (TestApi.ok(await api.send('GET', '/profiles/me', token: u.token), 'profile')['data']['serviceTypes'] as List);

  Future<String?> answer(SeededUser u, String question) async {
    final fields = TestApi.ok(await api.send('GET', '/profiles/me/custom-fields', token: u.token), 'answers')['data'] as List;
    final f = fields.cast<Map<String, dynamic>>().where((f) => f['fieldName'] == question).firstOrNull;
    return f?['value'] as String?;
  }

  setUpAll(() async {
    stamp = uniqueStamp().letters;
    newcomer = await provider('newcomer');
    teacher = await provider('teacher', service: tutor);
    final fields = TestApi.ok(await api.send('GET', '/profiles/me/custom-fields', token: teacher.token), 'fields')['data'] as List;
    final yourName = fields.cast<Map<String, dynamic>>().firstWhere((f) => f['fieldName'] == 'Your Name');
    TestApi.ok(
        await api.send('PUT', '/profiles/me/custom-fields', token: teacher.token, body: {
          'values': [
            {'fieldId': yourName['fieldId'], 'value': 'Pb Teacher $stamp'},
          ],
        }),
        'answer Your Name');
  });

  Finder row(int id) => find.byKey(ValueKey('service-$id'));
  bool picked(int id) => find.descendant(of: row(id), matching: find.byIcon(Icons.check_circle)).evaluate().isNotEmpty;

  /// The list builds lazily, so a row further down only exists once a search brings it up.
  Future<void> search(WidgetTester tester, String text) async {
    await typeInto(tester, find.byKey(const ValueKey('service-search')), text);
    await hideKeyboard(tester);
  }

  Future<void> findRow(WidgetTester tester, String query, int id) async {
    await search(tester, query);
    await pumpUntil(tester, row(id), reason: '"$query" brings up service $id');
  }

  /// Picks [id] (found by searching [query]), saves, and confirms the change.
  Future<void> changeService(WidgetTester tester, String query, int id) async {
    await findRow(tester, query, id);
    await tapOn(tester, row(id));
    await tapOn(tester, find.text('Save'), settle: const Duration(milliseconds: 600));
    await pumpUntil(tester, find.text('Change your service?'), reason: 'a change is confirmed first');
  }

  testWidgets('077 + 107: a new provider picks one service from the Figma list', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, newcomer.email, newcomer.password, expectHome: false);
    await pumpUntil(tester, find.byType(ServiceCategoryScreen), timeout: const Duration(seconds: 20),
        reason: 'a provider without a service is sent to pick one');
    await pumpUntil(tester, find.byKey(const ValueKey('service-search')), reason: 'the list opens');
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.text('Your Service'), findsOneWidget);
    expect(find.text('FOOD'), findsNothing, reason: 'one list, no category headings');
    await screenshot(tester, 'pkgB_077_service_list');

    await findRow(tester, 'tutor', tutor);
    await tapOn(tester, row(tutor));
    expect(picked(tutor), isTrue);
    await findRow(tester, 'baker', homeBaker);
    await tapOn(tester, row(homeBaker));
    expect(picked(homeBaker), isTrue);
    await screenshot(tester, 'pkgB_077_picked');
    await findRow(tester, 'tutor', tutor);
    expect(picked(tutor), isFalse, reason: 'picking Home baker replaced Tutor');
    await search(tester, '');
    await tester.scrollUntilVisible(find.byKey(const ValueKey('service-other')), 400,
        scrollable: find.descendant(of: find.byType(ServiceCategoryScreen), matching: find.byType(Scrollable)).last);
    await screenshot(tester, 'pkgB_077_other_at_the_end');

    await tapOn(tester, find.text('Continue'), settle: const Duration(milliseconds: 900));
    await pumpUntilGone(tester, find.byType(ServiceCategoryScreen), timeout: const Duration(seconds: 20),
        reason: 'Continue moves sign-up on');
    final saved = await servicesOf(newcomer);
    expect(saved, hasLength(1));
    expect(saved.single['subcategoryId'], homeBaker);
  });

  testWidgets('107: My Service changes the one service, and Basic Details can change it back', (tester) async {
    await launchApp(tester);
    await loginWithEmail(tester, teacher.email, teacher.password);
    final profileIcon = find.descendant(of: find.byType(HomeFeedScreen), matching: find.byIcon(Icons.person));
    await pumpUntil(tester, profileIcon.hitTestable(), reason: 'Home has loaded its header');
    await tapOn(tester, profileIcon, settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byType(ProfileTab).hitTestable(), reason: 'the Profile tab opens');
    await scrollIntoView(tester, find.text('My Service'));
    await tapOn(tester, find.text('My Service'), settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byKey(const ValueKey('service-search')), reason: 'My Service opens on the list');
    await findRow(tester, 'tutor', tutor);
    expect(picked(tutor), isTrue, reason: 'the current service comes picked');
    await screenshot(tester, 'pkgB_107_my_service');

    await changeService(tester, 'baker', homeBaker);
    expect(find.textContaining('instead of Tutor'), findsOneWidget);
    await screenshot(tester, 'pkgB_107_confirm_change');
    await tapOn(tester, find.text('Change'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Set up Home baker now?'), timeout: const Duration(seconds: 20),
        reason: 'the new service has setup questions');
    expect((await servicesOf(teacher)).single['subcategoryId'], homeBaker);
    await tapOn(tester, find.text('Set up now'), settle: const Duration(milliseconds: 900));

    await pumpUntil(tester, find.byKey(const ValueKey('service-row')), timeout: const Duration(seconds: 20),
        reason: 'Basic Details opens with the Service row');
    await pumpUntil(tester, find.text('Shop name'), reason: "Home baker's own question");
    expect(find.descendant(of: find.byKey(const ValueKey('service-row')), matching: find.text('Home baker')),
        findsOneWidget);
    await screenshot(tester, 'pkgB_077_basic_details_service_row');

    await tapOn(tester,
        find.descendant(of: find.byKey(const ValueKey('service-row')), matching: find.text('Change')),
        settle: const Duration(milliseconds: 800));
    await pumpUntil(tester, find.byKey(const ValueKey('service-search')), reason: 'Change opens the list');
    await changeService(tester, 'tutor', tutor);
    await tapOn(tester, find.text('Change'), settle: const Duration(milliseconds: 900));
    await pumpUntil(tester, find.text('Your Name'), timeout: const Duration(seconds: 20),
        reason: "back on Basic Details with Tutor's questions");
    expect(find.byType(CategoryFieldsFormScreen), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('service-row')), matching: find.text('Tutor')),
        findsOneWidget);
    expect(find.text('Pb Teacher $stamp'), findsOneWidget, reason: 'the Tutor answer was kept through the switch');
    await screenshot(tester, 'pkgB_107_back_to_tutor');

    expect((await servicesOf(teacher)).single['subcategoryId'], tutor);
    expect(await answer(teacher, 'Your Name'), 'Pb Teacher $stamp');
  });
}
