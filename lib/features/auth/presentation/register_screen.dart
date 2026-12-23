import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/validation/email_rules.dart';
import '../../../core/validation/name_rules.dart';
import '../../../core/validation/password_rules.dart';
import '../../../core/widgets/auth_header.dart';
import '../../../core/widgets/email_code_dialog.dart';
import '../../../core/widgets/email_typo_hint.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/primary_button.dart';
import '../../../core/widgets/terms_notice.dart';
import '../application/auth_controller.dart';
import 'otp_screen.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  int _tab = 0; // 0 = Mobile, 1 = Email
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _loading = false;
  // Server problems only; a field's own problem shows under it (BUG-064/065 for the name).
  String? _error;
  String? _nameError;
  String? _phoneError;
  String? _emailError;
  String? _passwordError;
  String? _confirmError;
  // Fields the person has left: from then on they're re-checked as they type.
  final _touched = <String>{};

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String? _phoneProblem() {
    final phone = _phone.text.trim();
    if (phone.isEmpty) return 'Enter your mobile number';
    return RegExp(r'^[0-9]{10}$').hasMatch(phone) ? null : 'Enter a valid 10-digit mobile number';
  }

  String? _emailProblem() {
    final email = _email.text.trim();
    if (email.isEmpty) return 'Enter your email';
    return EmailRules.isValid(email) ? null : EmailRules.invalid;
  }

  String? _passwordProblem() => _password.text.isEmpty ? 'Create your password' : PasswordRules.error(_password.text);

  /// While still typing it, a confirmation is only wrong once it can't become the password
  /// (a different character, or as long as it and still different).
  String? _confirmProblem({bool typing = false}) {
    final confirm = _confirm.text;
    if (confirm.isEmpty) return typing ? null : 'Confirm your password';
    if (confirm == _password.text || (typing && _password.text.startsWith(confirm))) return null;
    return 'Passwords do not match';
  }

  void _recheck(String field) {
    setState(() {
      switch (field) {
        case 'name':
          _nameError = NameRules.error(_name.text);
        case 'phone':
          _phoneError = _phoneProblem();
        case 'email':
          _emailError = _emailProblem();
        case 'password':
          _passwordError = _passwordProblem();
        case 'confirm':
          _confirmError = _confirmProblem();
      }
    });
  }

  /// Leaving a field checks it, so a wrong email turns red before the next field is filled.
  void _left(String field) {
    if (!mounted) return;
    _touched.add(field);
    _recheck(field);
  }

  /// Typing re-checks a field already left. The confirmation is checked from its first
  /// character, and again whenever the password changes.
  void _typed(String field) {
    if (_touched.contains(field)) _recheck(field);
    if ((field == 'confirm' || field == 'password') && (_confirm.text.isNotEmpty || _touched.contains('confirm'))) {
      setState(() => _confirmError = _confirmProblem(typing: !_touched.contains('confirm')));
    }
  }

  /// Checks every field of the open tab at once, each problem under its field. True when all
  /// are fine.
  bool _checkAll() {
    final fields = _tab == 0 ? const ['name', 'phone'] : const ['name', 'email', 'password', 'confirm'];
    _touched.addAll(fields);
    fields.forEach(_recheck);
    return [_nameError, if (_tab == 0) _phoneError else ...[_emailError, _passwordError, _confirmError]]
        .every((e) => e == null);
  }

  /// A server rejection of the name goes under the Name field; anything else to the banner.
  void _showError(Object e) {
    final nameMsg = e is ApiException ? e.fieldError('name') : null;
    setState(() {
      if (nameMsg != null) {
        _nameError = nameMsg;
      } else {
        _error = errorText(e);
      }
    });
  }

  Future<void> _sendOtp() async {
    final phone = _phone.text.trim();
    if (!_checkAll()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devOtp = await ref.read(authControllerProvider.notifier).requestOtp(
            mobile: phone,
            purpose: 'registration',
            name: _name.text.trim(),
          );
      if (mounted) {
        context.push(Routes.otp,
            extra: OtpArgs(mobile: phone, name: _name.text.trim(), purpose: 'registration', devOtp: devOtp));
      }
    } catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Email sign-up: a code goes to the address first (the server checks the name and that the
  /// email is free before sending it), and the account is made only with that code.
  Future<void> _registerEmail() async {
    if (!_checkAll()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final auth = ref.read(authControllerProvider.notifier);
    final name = _name.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    Future<void> sendCode() => auth.requestOtp(email: email, purpose: 'registration', name: name);
    try {
      await sendCode();
    } catch (e) {
      _showError(e);
      return;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (!mounted) return;
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EmailCodeDialog(
        email: email,
        codeField: 'otp',
        onVerify: (code) =>
            auth.register(name: name, email: email, password: password, userType: 'resident', otp: code),
        onResend: sendCode,
      ),
    );
    // Once signed in, the router redirect handles navigation.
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
                      _error = _nameError = _phoneError = _emailError = _passwordError = _confirmError = null;
                      _touched.clear();
                    }),
                    tabs: const ['Mobile no.', 'Email'],
                  ),
                  const SizedBox(height: 22),
                  if (_tab == 0) ..._mobileForm() else ..._emailForm(),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    ErrorBanner(message: _error!),
                  ],
                  const SizedBox(height: 24),
                  PrimaryButton(
                    label: _tab == 0 ? 'Send OTP' : 'Continue',
                    loading: _loading,
                    onPressed: _tab == 0 ? _sendOtp : _registerEmail,
                  ),
                  // The mobile path shows it on the code screen instead (Figma: Sign Up 1-6).
                  if (_tab == 1) ...[const SizedBox(height: 12), const TermsNotice()],
                  const SizedBox(height: 16),
                  _footer(context),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _nameField() => PillField(
        controller: _name,
        hint: 'Enter your Full Name',
        icon: Icons.person_outline,
        errorText: _nameError,
        // Typing (or pasting) stops at 100 characters (BUG-064), and digits and symbols are
        // dropped as typed; the remaining rules are checked on submit.
        maxLength: NameRules.max,
        inputFormatters: [NameRules.inputFormatter],
        textCapitalization: TextCapitalization.words,
        onChanged: (_) => _typed('name'),
        onFocusLost: () => _left('name'),
      );

  List<Widget> _mobileForm() => [
        _nameField(),
        const SizedBox(height: 16),
        PillField(
          controller: _phone,
          hint: 'Enter your 10-digit Mobile No.',
          icon: Icons.phone_outlined,
          keyboardType: TextInputType.phone,
          maxLength: 10,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          errorText: _phoneError,
          onChanged: (_) => _typed('phone'),
          onFocusLost: () => _left('phone'),
        ),
      ];

  List<Widget> _emailForm() => [
        _nameField(),
        const SizedBox(height: 16),
        PillField(
          controller: _email,
          hint: 'Enter your Email',
          icon: Icons.mail_outline,
          keyboardType: TextInputType.emailAddress,
          errorText: _emailError,
          onChanged: (_) => _typed('email'),
          onFocusLost: () => _left('email'),
        ),
        EmailTypoHint(controller: _email, onFixed: () => _typed('email')),
        const SizedBox(height: 20),
        const Text('Create a strong password', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const SizedBox(height: 4),
        const Text(PasswordRules.hint, style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
        const SizedBox(height: 12),
        PillField(
          controller: _password,
          hint: 'Create your Password',
          icon: Icons.lock_outline,
          obscure: true,
          errorText: _passwordError,
          onChanged: (_) => _typed('password'),
          onFocusLost: () => _left('password'),
        ),
        const SizedBox(height: 16),
        PillField(
          controller: _confirm,
          hint: 'Confirm your Password',
          icon: Icons.lock_outline,
          obscure: true,
          errorText: _confirmError,
          onChanged: (_) => _typed('confirm'),
          onFocusLost: () => _left('confirm'),
        ),
      ];

  Widget _footer(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // 16, like the "Choose how you'd like to continue" line above.
        const Text('Already have an account? ',
            style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w500, fontSize: 16)),
        GestureDetector(
          onTap: () => context.go(Routes.login),
          child: const Text('Log in', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700, fontSize: 16)),
        ),
      ],
    );
  }
}
