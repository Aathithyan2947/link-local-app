// "Did you mean sneha@gmail.com?" under the email fields (2026-12-22: a tester signed up with
// "@gma.com", so the code would have gone to an address they don't have).

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/core/validation/email_rules.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/presentation/forgot_password_screen.dart';
import 'package:link_local/features/auth/presentation/register_screen.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/profile/presentation/manage_email_screen.dart';

class _SignedOut extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);
}

final _hint = find.byKey(const Key('email-typo-hint'));

Future<void> _open(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(1800, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authControllerProvider.overrideWith(_SignedOut.new),
      myProfileProvider.overrideWith((ref) async => ProfileDetail.fromJson({'id': 1, 'name': 'Me', 'user': {'email': null}})),
    ],
    child: MaterialApp(theme: AppTheme.light, home: screen),
  ));
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, Finder field) => tester.widget<TextField>(field).controller!.text;

void main() {
  test('slips in common providers are spotted', () {
    const fixes = {
      'snehasingh82@gma.com': 'snehasingh82@gmail.com',
      'a@gmial.com': 'a@gmail.com',
      'a@gmail.con': 'a@gmail.com',
      'a@gmail.co': 'a@gmail.com',
      'a@gmail.in': 'a@gmail.com',
      'a@gmailcom': 'a@gmail.com',
      'a@GMAL.com': 'a@gmail.com',
      ' a@yaho.com ': 'a@yahoo.com',
      'a@yahoo.co.i': 'a@yahoo.co.in',
      'a@hotmial.com': 'a@hotmail.com',
      'a@outlok.com': 'a@outlook.com',
      'a@redifmail.com': 'a@rediffmail.com',
    };
    fixes.forEach((typed, fixed) => expect(EmailRules.suggestion(typed), fixed, reason: typed));
  });

  test('right, real and unfinished addresses are left alone', () {
    for (final ok in [
      'a@gmail.com',
      'a@GMAIL.com',
      'a@mail.com',
      'a@ymail.com',
      'a@live.com',
      'a@outlook.in',
      'a@proton.me',
      'support@linklocal.in',
      'priya@tcs.com',
      'a@iitb.ac.in',
      'a',
      'a@',
      'a@gm',
      '@gmal.com',
      'a@b@gmal.com',
      '',
    ]) {
      expect(EmailRules.suggestion(ok), isNull, reason: ok);
    }
  });

  testWidgets('Sign up: shown after a pause, and one tap fixes the address', (tester) async {
    await _open(tester, const RegisterScreen());
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    final email = find.widgetWithText(TextField, 'Enter your Email');
    await tester.enterText(email, 'snehasingh82@gma.com');
    await tester.pump(const Duration(milliseconds: 300));
    expect(_hint, findsNothing, reason: 'still typing');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Did you mean snehasingh82@gmail.com?', findRichText: true), findsOneWidget);

    await tester.tap(_hint);
    await tester.pumpAndSettle();
    expect(_text(tester, email), 'snehasingh82@gmail.com');
    await tester.pump(const Duration(seconds: 1));
    expect(_hint, findsNothing);
  });

  testWidgets('typing ".com" at normal speed never flashes it', (tester) async {
    await _open(tester, const RegisterScreen());
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    final email = find.widgetWithText(TextField, 'Enter your Email');
    for (final typed in ['a@gmai', 'a@gmail', 'a@gmail.', 'a@gmail.c', 'a@gmail.co', 'a@gmail.com']) {
      await tester.enterText(email, typed);
      await tester.pump(const Duration(milliseconds: 250));
      expect(_hint, findsNothing, reason: typed);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(_hint, findsNothing);
  });

  testWidgets('Forgot password: also for an address that was already filled in', (tester) async {
    await _open(tester, const ForgotPasswordScreen(identifier: 'asha@gmal.com'));
    expect(_hint, findsOneWidget);
    await tester.tap(_hint);
    await tester.pumpAndSettle();
    expect(_text(tester, find.widgetWithText(TextField, 'Enter your Email')), 'asha@gmail.com');
    await tester.pump(const Duration(seconds: 1));
    expect(_hint, findsNothing);
  });

  testWidgets('Change email: in the dialog, and closing it leaves nothing running', (tester) async {
    await _open(tester, const ManageEmailScreen());
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'asha@yaho.com');
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(_hint);
    await tester.pumpAndSettle();
    expect(_text(tester, find.byType(TextField)), 'asha@yahoo.com');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });
}
