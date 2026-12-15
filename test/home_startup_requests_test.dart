// What opening Home fetches (2026-12-05): only what Home shows. Discover's lists wait until a
// tab opens it; a verified member's proof status, and a resident's provider profile, fields and
// features aren't fetched at all.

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
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/business/data/business_repository.dart';
import 'package:link_local/features/discovery/discovery_repository.dart';
import 'package:link_local/features/discovery/presentation/discover_screen.dart';
import 'package:link_local/features/home/data/doc_reminder.dart';
import 'package:link_local/features/home/data/home_models.dart';
import 'package:link_local/features/home/data/home_repository.dart';
import 'package:link_local/features/home/data/profile_congrats.dart';
import 'package:link_local/features/home/presentation/home_shell.dart';
import 'package:link_local/features/members/data/members_repository.dart';
import 'package:link_local/features/notifications/data/notifications_repository.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/services/data/service_profile_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Member extends AuthController {
  _Member(this.user);
  final AppUser user;
  @override
  AuthState build() => AuthState(status: AuthStatus.authenticated, user: user);
}

class _NoMembers implements MembersRepository {
  @override
  Future<MembersPage> list({required String scope, int? areaId, String? q, int page = 1, int pageSize = 30}) async =>
      const MembersPage(items: [], total: 0);
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

final _feed = HomeFeed.fromJson({
  'city': {'id': 7, 'name': 'Mumbai'},
  'stats': {'members': 3, 'serviceProviders': 0, 'events': 0},
  'discussions': [],
  'groups': {'total': 0, 'items': []},
  'workshops': {'total': 0, 'items': []},
  'serviceProviders': {'total': 0, 'items': [], 'services': []},
});

/// Which data Home asked for, by name.
Future<Set<String>> _open(WidgetTester tester, AppUser user) async {
  final asked = <String>{};
  Future<T> never<T>(String name) {
    asked.add(name);
    return Completer<T>().future;
  }

  tester.view.physicalSize = const Size(1800, 4000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(() => _Member(user)),
      homeFeedProvider.overrideWith((ref) async => _feed),
      unreadCountProvider.overrideWith((ref) async => 0),
      profileCongratsShownProvider.overrideWith((ref) async => true),
      membersRepositoryProvider.overrideWithValue(_NoMembers()),
      myProfileProvider.overrideWith((ref) => never<ProfileDetail>('profile')),
      myAddressProofProvider.overrideWith((ref) => never<AddressProofInfo>('proof')),
      docReminderDismissedProvider.overrideWith((ref) => never<bool>('reminder')),
      customFieldsProvider.overrideWith((ref) => never('fields')),
      myProviderFeaturesProvider.overrideWith((ref) => never('features')),
      discoverEventsProvider.overrideWith((ref) => never('discover events')),
      discoverServiceProvidersProvider.overrideWith((ref) => never('discover providers')),
      discoverGroupsProvider.overrideWith((ref) => never('discover groups')),
    ],
    child: MaterialApp(theme: AppTheme.light, home: const HomeShell()),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return asked;
}

const _resident = AppUser(id: 5, userType: 'resident', name: 'Asha', hasAddress: true, isVerified: true);

void main() {
  testWidgets('a verified resident: Home asks for nothing beyond its own feed', (tester) async {
    final asked = await _open(tester, _resident);
    expect(asked, isEmpty);
    expect(find.byType(DiscoverScreen), findsNothing, reason: 'not built behind Home');
  });

  testWidgets('Discover loads its lists when a tab first opens it, and keeps them', (tester) async {
    final asked = await _open(tester, _resident);
    await tester.tap(find.text('Events').last); // the bottom bar's, not Home's Events counter
    await tester.pump();
    expect(asked, {'discover events', 'discover providers', 'discover groups'});
    expect(find.byType(DiscoverScreen), findsOneWidget);

    await tester.tap(find.text('Home').last);
    await tester.pump();
    expect(find.byType(DiscoverScreen, skipOffstage: false), findsOneWidget, reason: 'kept once built');
  });

  testWidgets('an unverified member: the proof status is fetched, for the upload reminder', (tester) async {
    final asked = await _open(tester, const AppUser(id: 5, userType: 'resident', name: 'Asha', hasAddress: true));
    expect(asked, containsAll(['proof', 'reminder']));
    expect(asked, isNot(contains('profile')));
  });

  testWidgets('a service provider: their profile, fields and features, for the completion banner', (tester) async {
    final asked = await _open(
        tester, const AppUser(id: 5, userType: 'service_provider', name: 'Ravi', hasAddress: true, isVerified: true));
    expect(asked, {'profile', 'fields', 'features'});
  });
}
