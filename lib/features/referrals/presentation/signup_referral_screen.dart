import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/auth_header.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/primary_button.dart';
import '../../address/data/address_repository.dart';
import '../../reference/reference_models.dart';
import '../../reference/reference_repository.dart';

/// Sign-up's referral step, after the address proof: how they heard about us and who referred
/// them. Both are optional; Continue with nothing filled in, or Skip, goes straight on.
class SignupReferralScreen extends ConsumerStatefulWidget {
  const SignupReferralScreen({super.key});

  @override
  ConsumerState<SignupReferralScreen> createState() => _SignupReferralScreenState();
}

class _SignupReferralScreenState extends ConsumerState<SignupReferralScreen> {
  final _refCode = TextEditingController();
  ReferralSource? _refSource;
  bool _loading = false;
  String? _error;
  String? _codeError;

  @override
  void dispose() {
    _refCode.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String hint, {String? errorText}) => InputDecoration(
        hintText: hint,
        errorText: errorText,
        errorMaxLines: 2,
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.border),
        ),
      );

  void _next() => context.go(Routes.roleSelection);

  Future<void> _continue() async {
    final code = _refCode.text.trim();
    if (_refSource == null && code.isEmpty) return _next();
    setState(() {
      _loading = true;
      _error = null;
      _codeError = null;
    });
    try {
      await ref.read(addressRepositoryProvider).setReferral(
            referralCode: code.isEmpty ? null : code,
            referralSourceId: _refSource?.id,
          );
      if (mounted) _next();
    } catch (e) {
      if (!mounted) return;
      final err = ApiException.from(e);
      // A code that matches nobody goes under the field; anything else to the banner.
      setState(() {
        if (code.isNotEmpty && (err.fieldError('referralCode') != null || err.statusCode == 400)) {
          _codeError = err.fieldError('referralCode') ?? err.message;
        } else {
          _error = err.message;
        }
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sources = ref.watch(referralSourcesProvider).asData?.value ?? const <ReferralSource>[];
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        children: [
          const AuthHeader(),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AuthHeading(
                    title: 'Were you referred?',
                    highlight: 'referred',
                    subtitle: 'Tell us how you found Link Local',
                  ),
                  const SizedBox(height: 28),
                  if (sources.isNotEmpty) ...[
                    DropdownButtonFormField<ReferralSource>(
                      initialValue: _refSource,
                      isExpanded: true,
                      decoration: _decoration('How did you hear about us? (optional)'),
                      items: sources.map((s) => DropdownMenuItem(value: s, child: Text(s.label))).toList(),
                      onChanged: (v) => setState(() => _refSource = v),
                    ),
                    const SizedBox(height: 16),
                  ],
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.primarySurface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Got a referral code?',
                            style: TextStyle(fontWeight: FontWeight.w500, fontSize: 16, color: AppColors.ink)),
                        const SizedBox(height: 4),
                        const Text('This will help us verify your profile faster',
                            style: TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _refCode,
                          decoration: _decoration('Enter Referral code', errorText: _codeError),
                          onChanged: (_) {
                            if (_codeError != null) setState(() => _codeError = null);
                          },
                        ),
                      ],
                    ),
                  ),
                  if (_error != null) ...[const SizedBox(height: 16), ErrorBanner(message: _error!)],
                  const SizedBox(height: 28),
                  PrimaryButton(label: 'Continue', loading: _loading, onPressed: _continue),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      onPressed: _loading ? null : _next,
                      child: const Text('Skip for now',
                          style: TextStyle(color: AppColors.textSecondary, fontWeight: FontWeight.w600)),
                    ),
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
