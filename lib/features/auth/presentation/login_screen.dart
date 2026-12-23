import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/navigation/push_guard.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/validation/email_rules.dart';
import '../../../core/widgets/auth_header.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/primary_button.dart';
import '../application/auth_controller.dart';
import 'forgot_password_screen.dart';
import 'otp_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  int _tab = 0; // 0 = Mobile, 1 = Email
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  // Server problems only; a field's own problem shows under it, all of them at once.
  String? _error;
  String? _phoneError;
  String? _emailError;
  String? _passwordError;

  @override
  void dispose() {
    _phone.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _phoneProblem() {
    final phone = _phone.text.trim();
    if (phone.isEmpty) return 'Enter your mobile number';
    // Mirrors the register screen: the field only admits digits, so this catches a short entry.
    return RegExp(r'^[0-9]{10}$').hasMatch(phone) ? null : 'Enter a valid 10-digit mobile number';
  }

  /// Email only (BUG-106): a mobile number logs in with an OTP on the Mobile tab.
  String? _emailProblem({bool allowEmpty = false}) {
    final email = _email.text.trim();
    if (email.isEmpty) return allowEmpty ? null : 'Enter your email';
    return EmailRules.isValid(email) ? null : EmailRules.invalid;
  }

  Future<void> _sendOtp() async {
    setState(() => _phoneError = _phoneProblem());
    if (_phoneError != null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devOtp = await ref
          .read(authControllerProvider.notifier)
          .requestOtp(mobile: _phone.text.trim(), purpose: 'login');
      if (mounted) {
        context.push(Routes.otp, extra: OtpArgs(mobile: _phone.text.trim(), purpose: 'login', devOtp: devOtp));
      }
    } catch (e) {
      setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Forgot password (BUG-066): back here with the account filled in once a new one is set.
  Future<void> _forgotPassword() async {
    final identifier = await context.pushPage<String>(
      MaterialPageRoute(builder: (_) => ForgotPasswordScreen(identifier: _email.text.trim())),
    );
    if (identifier == null || !mounted) return;
    setState(() {
      if (EmailRules.isValid(identifier)) _email.text = identifier;
      _password.clear();
      _error = _emailError = _passwordError = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Password updated. Log in with your new password.')),
    );
  }

  Future<void> _loginEmail() async {
    final email = _email.text.trim();
    setState(() {
      _error = null;
      _emailError = _emailProblem();
      _passwordError = _password.text.isEmpty ? 'Enter your password' : null;
    });
    if (_emailError != null || _passwordError != null) return;
    setState(() => _loading = true);
    try {
      await ref
          .read(authControllerProvider.notifier)
          .login(identifier: email, password: _password.text);
    } catch (e) {
      if (!mounted) return;
      // The server's email message, if any, goes under the field like the app's own.
      final err = ApiException.from(e);
      setState(() {
        _emailError = err.fieldError('identifier');
        if (_emailError == null) _error = errorText(e);
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          const AuthHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: Column(
                children: [
                  const AuthHeading(subtitle: "Choose how you'd like to continue"),
                  const SizedBox(height: 24),
                  AuthSegmentedTabs(
                    value: _tab,
                    onChanged: (i) => setState(() {
                      _tab = i;
                      _error = _phoneError = _emailError = _passwordError = null;
                    }),
                    tabs: const ['Mobile no.', 'Email'],
                  ),
                  const SizedBox(height: 22),
                  if (_tab == 0)
                    PillField(
                      controller: _phone,
                      hint: 'Enter your 10-digit Mobile No.',
                      icon: Icons.phone_outlined,
                      keyboardType: TextInputType.phone,
                      maxLength: 10,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      errorText: _phoneError,
                      onChanged: (_) {
                        if (_phoneError != null) setState(() => _phoneError = _phoneProblem());
                      },
                    )
                  else ...[
                    PillField(
                      controller: _email,
                      hint: 'Enter your Email',
                      icon: Icons.mail_outline,
                      keyboardType: TextInputType.emailAddress,
                      errorText: _emailError,
                      // Checked when you move on (an empty field waits for Log in), then as you
                      // type until it's right.
                      onChanged: (_) {
                        if (_emailError != null) setState(() => _emailError = _emailProblem(allowEmpty: true));
                      },
                      onFocusLost: () {
                        if (mounted) setState(() => _emailError = _emailProblem(allowEmpty: true));
                      },
                    ),
                    const SizedBox(height: 16),
                    PillField(
                      controller: _password,
                      hint: 'Enter your Password',
                      icon: Icons.lock_outline,
                      obscure: true,
                      errorText: _passwordError,
                      onChanged: (_) {
                        if (_passwordError != null) setState(() => _passwordError = null);
                      },
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: _loading ? null : _forgotPassword,
                        style: TextButton.styleFrom(foregroundColor: AppColors.primary),
                        child: const Text('Forgot password?', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    ErrorBanner(message: _error!),
                  ],
                  const SizedBox(height: 24),
                  PrimaryButton(
                    label: _tab == 0 ? 'Send OTP' : 'Log in',
                    loading: _loading,
                    onPressed: _tab == 0 ? _sendOtp : _loginEmail,
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text("Don't have an account? ",
                          style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w500, fontSize: 16)),
                      GestureDetector(
                        onTap: () => context.go(Routes.register),
                        child: const Text('Sign Up',
                            style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700, fontSize: 16)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
