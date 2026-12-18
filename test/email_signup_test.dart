import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/core/widgets/error_banner.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/presentation/register_screen.dart';

/// Answers like the backend: the sign-up code goes to the email, and only that code makes the
/// account. It also sends the code back, as a local test server would, to show it isn't used.
class _Auth extends AuthController {
  static final codeRequests = <(String?, String, String?)>[];
  static final signUps = <Map<String, String?>>[];
  static Object? requestError;

  @override
  AuthState build() => const AuthState(status: AuthStatus.unauthenticated);

  @override
  Future<String?> requestOtp({String? mobile, String? email, required String purpose, String? name}) async {
    codeRequests.add((email, purpose, name));
    if (requestError != null) throw requestError!;
    return '135790';
  }

  @override
  Future<void> register({
    required String name,
    required String password,
    String? email,
    String? mobile,
    String userType = 'resident',
    String? referralCode,
    int? referralSourceId,
    String? otp,
  }) async {
    if (otp != '246810') {
      throw ApiException('Invalid or expired code', statusCode: 400, details: {
        'otp': ['Invalid or expired code'],
      });
    }
    signUps.add({'name': name, 'email': email, 'password': password, 'userType': userType, 'otp': otp});
  }
}

Finder _field(String hint) => find.widgetWithText(TextField, hint);

/// Fills the Email tab of Sign Up and taps Continue; [requestError] is the server's answer to
/// the code request, if it refuses it.
Future<void> _fillEmailForm(WidgetTester tester, {Object? requestError}) async {
  // Wide: the test font is wider than Poppins (as in auth_forms_test).
  tester.view.physicalSize = const Size(1800, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  _Auth.codeRequests.clear();
  _Auth.signUps.clear();
  _Auth.requestError = requestError;
  await tester.pumpWidget(ProviderScope(
    overrides: [authControllerProvider.overrideWith(_Auth.new)],
    child: MaterialApp(theme: AppTheme.light, home: const RegisterScreen()),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Email'));
  await tester.pumpAndSettle();
  await tester.enterText(_field('Enter your Full Name'), 'Ravi Kumar');
  await tester.enterText(_field('Enter your Email'), 'ravi@example.com');
  await tester.enterText(_field('Create your Password'), 'Passw0rd!');
  await tester.enterText(_field('Confirm your Password'), 'Passw0rd!');
  await tester.tap(find.text('Continue'));
  await tester.pumpAndSettle();
}

Future<void> _verify(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(const Key('email-code')), code);
  await tester.tap(find.text('Verify'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('email sign-up makes the account only with the code emailed to it', (tester) async {
    await _fillEmailForm(tester);

    expect(_Auth.codeRequests, [('ravi@example.com', 'registration', 'Ravi Kumar')]);
    expect(_Auth.signUps, isEmpty, reason: 'nothing is created before the code');
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('ravi@example.com'), findsWidgets);
    expect(find.textContaining('135790'), findsNothing, reason: 'the code comes from the inbox only');
    expect(tester.widget<TextField>(find.byKey(const Key('email-code'))).controller!.text, isEmpty);

    await _verify(tester, '12');
    expect(find.text('Enter the 6-digit code'), findsOneWidget);
    expect(_Auth.signUps, isEmpty);

    await _verify(tester, '111111');
    expect(find.text('Invalid or expired code'), findsOneWidget, reason: "the server's reason, under the field");
    expect(find.text('Check your email'), findsOneWidget, reason: 'stays open to try again');

    await tester.tap(find.text('Resend code'));
    await tester.pumpAndSettle();
    expect(_Auth.codeRequests, hasLength(2));
    expect(find.text('A new code is on its way.'), findsOneWidget);

    await _verify(tester, '246810');
    expect(_Auth.signUps.single, {
      'name': 'Ravi Kumar',
      'email': 'ravi@example.com',
      'password': 'Passw0rd!',
      'userType': 'resident',
      'otp': '246810',
    });
    expect(find.text('Check your email'), findsNothing);
  });

  testWidgets('cancelling the code step makes no account and keeps the form', (tester) async {
    await _fillEmailForm(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_Auth.signUps, isEmpty);
    expect(find.text('Check your email'), findsNothing);
    expect(tester.widget<TextField>(_field('Enter your Email')).controller!.text, 'ravi@example.com');
  });

  testWidgets('an email that already has an account is stopped before any code is sent', (tester) async {
    const taken = 'An account with this email already exists. Please log in.';
    await _fillEmailForm(tester, requestError: ApiException(taken, statusCode: 409));
    expect(find.text('Check your email'), findsNothing);
    expect(find.widgetWithText(ErrorBanner, taken), findsOneWidget);
    expect(_Auth.signUps, isEmpty);
  });
}
