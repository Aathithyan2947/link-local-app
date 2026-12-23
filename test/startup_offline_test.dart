// Opening the app with no connection used to clear the saved login, so the member had to log in
// again (2026-12-22). Only the server's answer about the login ends it now.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/network/network_failure.dart';
import 'package:link_local/core/router/app_router.dart';
import 'package:link_local/core/storage/token_storage.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/auth/data/auth_repository.dart';
import 'package:link_local/features/splash/splash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Tokens implements TokenStorage {
  String? token = 'saved';
  @override
  Future<String?> get accessToken async => token;
  @override
  Future<void> clear() async => token = null;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _Server implements AuthRepository {
  _Server(this.answer);
  Object answer;
  int asked = 0;
  @override
  Future<AppUser> me() async {
    asked++;
    final a = answer;
    return a is AppUser ? a : throw a;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

const _offline = NetworkFailure(FailureKind.offline, FailureCause.lookup);
ApiException _noInternet() => ApiException(_offline.message, network: _offline);

Future<(_Tokens, _Server, ProviderContainer)> _open(WidgetTester tester, Object answer) async {
  SharedPreferences.setMockInitialValues({'ll_intro_seen': true});
  final tokens = _Tokens();
  final server = _Server(answer);
  final container = ProviderContainer(retry: (_, _) => null, overrides: [
    authRepositoryProvider.overrideWithValue(server),
    tokenStorageProvider.overrideWithValue(tokens),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: Consumer(
      builder: (_, ref, _) => MaterialApp.router(theme: AppTheme.light, routerConfig: ref.watch(routerProvider)),
    ),
  ));
  await tester.pumpAndSettle();
  return (tokens, server, container);
}

void main() {
  testWidgets('no internet: stays signed in, says so, and Try again carries on', (tester) async {
    final (tokens, server, container) = await _open(tester, _noInternet());
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.text('No internet connection. Check your mobile data or Wi-Fi and try again.'), findsOneWidget);
    expect(find.text('Code N1D'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tokens.token, 'saved');

    // Still none: the message stays.
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(server.asked, 2);
    expect(find.text('Try again'), findsOneWidget);
    expect(tokens.token, 'saved');

    // Back: signed in with the same login. (No city yet, so the app goes on to the address step.)
    server.answer = const AppUser(id: 5, userType: 'resident');
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(container.read(authControllerProvider).isAuthenticated, isTrue);
    expect(container.read(authControllerProvider).startupError, isNull);
    expect(find.byType(SplashScreen), findsNothing);
  });

  for (final (status, sent, shown) in [
    (500, 'Internal server error', 'Something went wrong on our side. Please try again.'),
    (429, 'Too many requests. Please wait a few minutes and try again.', 'Too many requests. Please wait a few minutes and try again.'),
  ]) {
    testWidgets('a server error or a busy server ($status) keeps the login too', (tester) async {
      final (tokens, _, _) = await _open(tester, ApiException(sent, statusCode: status));
      expect(find.text(shown), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      expect(tokens.token, 'saved');
    });
  }

  for (final status in [401, 403, 404]) {
    testWidgets('a login the server refuses ($status) still ends in Login', (tester) async {
      final (tokens, _, container) = await _open(tester, ApiException('No', statusCode: status));
      expect(container.read(authControllerProvider).status, AuthStatus.unauthenticated);
      expect(tokens.token, isNull);
      expect(find.byType(SplashScreen), findsNothing);
    });
  }
}
