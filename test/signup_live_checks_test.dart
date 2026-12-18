import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/presentation/register_screen.dart';

/// Signed out; counts code requests (nothing should be sent while a field is wrong).
class _Auth extends AuthController {
  static int codeRequests = 0;

  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);

  @override
  Future<String?> requestOtp({String? mobile, String? email, required String purpose, String? name}) async {
    codeRequests++;
    return null;
  }
}

Finder _field(String hint) => find.widgetWithText(TextField, hint);

String? _errorOf(WidgetTester tester, String hint) => tester.widget<TextField>(_field(hint)).decoration!.errorText;

Future<void> _open(WidgetTester tester, {bool email = true}) async {
  tester.view.physicalSize = const Size(1800, 3200);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  _Auth.codeRequests = 0;
  await tester.pumpWidget(ProviderScope(
    overrides: [authControllerProvider.overrideWith(_Auth.new)],
    child: MaterialApp(theme: AppTheme.light, home: const RegisterScreen()),
  ));
  await tester.pumpAndSettle();
  if (email) {
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
  }
}

/// Types into [hint]'s field, the way a person would: tap it, then type.
Future<void> _type(WidgetTester tester, String hint, String text) async {
  await tester.tap(_field(hint));
  await tester.pump();
  await tester.enterText(_field(hint), text);
  await tester.pump();
}

void main() {
  testWidgets('a wrong email turns red as soon as you move on, and clears once it is right', (tester) async {
    await _open(tester);
    await _type(tester, 'Enter your Email', 'ravi@');
    expect(_errorOf(tester, 'Enter your Email'), isNull, reason: 'not while still typing it');

    await tester.tap(_field('Create your Password'));
    await tester.pump();
    expect(_errorOf(tester, 'Enter your Email'), 'Enter a valid email address');

    await _type(tester, 'Enter your Email', 'ravi@example.com');
    expect(_errorOf(tester, 'Enter your Email'), isNull);
  });

  testWidgets('the password names everything missing once you move on', (tester) async {
    await _open(tester);
    await _type(tester, 'Create your Password', 'abc');
    await tester.tap(_field('Confirm your Password'));
    await tester.pump();
    expect(_errorOf(tester, 'Create your Password'),
        'Password needs 8+ characters, an uppercase letter, a number and a symbol');

    await _type(tester, 'Create your Password', 'Abcdefg1');
    expect(_errorOf(tester, 'Create your Password'), 'Password needs a symbol', reason: 'updates as you type');
    await _type(tester, 'Create your Password', 'Abcdefg1!');
    expect(_errorOf(tester, 'Create your Password'), isNull);
  });

  testWidgets('confirm password says it does not match as you type', (tester) async {
    await _open(tester);
    await _type(tester, 'Create your Password', 'Passw0rd!');
    await _type(tester, 'Confirm your Password', 'Pass');
    expect(_errorOf(tester, 'Confirm your Password'), isNull, reason: 'so far it matches');
    await _type(tester, 'Confirm your Password', 'Passx');
    expect(_errorOf(tester, 'Confirm your Password'), 'Passwords do not match');
    await _type(tester, 'Confirm your Password', 'Passw0rd!');
    expect(_errorOf(tester, 'Confirm your Password'), isNull);

    await _type(tester, 'Create your Password', 'Passw0rd!2');
    expect(_errorOf(tester, 'Confirm your Password'), 'Passwords do not match',
        reason: 'changing the password re-checks the confirmation');
  });

  testWidgets('Continue shows every problem at once, each under its own field', (tester) async {
    await _open(tester);
    await _type(tester, 'Enter your Email', 'ravi@');
    await _type(tester, 'Create your Password', 'password');
    await _type(tester, 'Confirm your Password', 'passwurd');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(_errorOf(tester, 'Enter your Full Name'), isNotNull);
    expect(_errorOf(tester, 'Enter your Email'), 'Enter a valid email address');
    expect(_errorOf(tester, 'Create your Password'), 'Password needs an uppercase letter, a number and a symbol');
    expect(_errorOf(tester, 'Confirm your Password'), 'Passwords do not match');
    expect(_Auth.codeRequests, 0, reason: 'nothing is sent while a field is wrong');
  });

  testWidgets('the Mobile tab shows the name and number problems together, under the fields', (tester) async {
    await _open(tester, email: false);
    await _type(tester, 'Enter your 10-digit Mobile No.', '98765');
    await tester.tap(find.text('Send OTP'));
    await tester.pumpAndSettle();
    expect(_errorOf(tester, 'Enter your Full Name'), isNotNull);
    expect(_errorOf(tester, 'Enter your 10-digit Mobile No.'), 'Enter a valid 10-digit mobile number');
    expect(_Auth.codeRequests, 0);
  });

  testWidgets('"Already have an account? Log in" is as big as the line under the heading', (tester) async {
    await _open(tester);
    final subtitle = tester.widget<Text>(find.text("Choose how you'd like to continue")).style!.fontSize;
    expect(tester.widget<Text>(find.text('Already have an account? ')).style!.fontSize, subtitle);
    expect(tester.widget<Text>(find.text('Log in')).style!.fontSize, subtitle);
  });
}
