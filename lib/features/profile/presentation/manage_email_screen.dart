import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/error_banner.dart';
import '../data/profile_repository.dart';

/// "Your Email" — Manage your Email. Matches the mockup: registered address + Change/Remove,
/// or an Add button when none is set.
class ManageEmailScreen extends ConsumerStatefulWidget {
  const ManageEmailScreen({super.key});

  @override
  ConsumerState<ManageEmailScreen> createState() => _ManageEmailScreenState();
}

class _ManageEmailScreenState extends ConsumerState<ManageEmailScreen> {
  bool _busy = false;
  String? _error;

  /// A new email goes on the account only after the person enters the code sent to it.
  Future<void> _addOrChange(String? current) async {
    final value = await _promptEmail(context, current);
    if (value == null || value.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(profileRepositoryProvider);
    try {
      final devOtp = await repo.requestEmailCode(value);
      if (!mounted) return;
      setState(() => _busy = false);
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _EmailCodeDialog(email: value, devOtp: devOtp),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _busy = true);
      ref.invalidate(myProfileProvider);
      await ref.read(myProfileProvider.future);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Email verified and saved')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove email?'),
        content: const Text('You will no longer be able to sign in with this email address.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(profileRepositoryProvider).updateEmail(null);
      ref.invalidate(myProfileProvider);
      await ref.read(myProfileProvider.future);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Future<String?> _promptEmail(BuildContext context, String? current) {
    final controller = TextEditingController(text: current ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Email address'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.emailAddress,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'you@example.com'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(myProfileProvider);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const Text('Your Email'),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
        error: (e, _) => Center(child: Padding(padding: const EdgeInsets.all(24), child: ErrorBanner(message: e.toString()))),
        data: (p) {
          final email = p.email;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Manage your Email', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
                const SizedBox(height: 20),
                const Text('Registered Email Address:',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                const SizedBox(height: 10),
                if (email != null)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: Text(email, style: const TextStyle(fontSize: 14, color: AppColors.textSecondary))),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          ElevatedButton(
                            onPressed: _busy ? null : () => _addOrChange(email),
                            style: ElevatedButton.styleFrom(minimumSize: const Size(100, 38)),
                            child: const Text('Change'),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton(
                            onPressed: _busy ? null : _remove,
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size(100, 38),
                              backgroundColor: AppColors.error,
                            ),
                            child: const Text('Remove'),
                          ),
                        ],
                      ),
                    ],
                  )
                else
                  ElevatedButton(
                    onPressed: _busy ? null : () => _addOrChange(null),
                    child: const Text('Add'),
                  ),
                if (_error != null) ...[const SizedBox(height: 16), ErrorBanner(message: _error!)],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// "Enter the code we emailed you": checks it in place, so a wrong code shows under the field.
/// Pops `true` once the email is saved.
class _EmailCodeDialog extends ConsumerStatefulWidget {
  const _EmailCodeDialog({required this.email, this.devOtp});
  final String email;
  final String? devOtp;

  @override
  ConsumerState<_EmailCodeDialog> createState() => _EmailCodeDialogState();
}

class _EmailCodeDialogState extends ConsumerState<_EmailCodeDialog> {
  final _code = TextEditingController();
  late String? _devOtp = widget.devOtp;
  bool _busy = false;
  String? _error;
  String? _note;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _error = 'Enter the 6-digit code');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(profileRepositoryProvider).updateEmail(widget.email, code: code);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      final err = ApiException.from(e);
      if (mounted) setState(() => _error = err.fieldError('code') ?? err.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    setState(() {
      _busy = true;
      _error = null;
      _note = null;
    });
    try {
      final devOtp = await ref.read(profileRepositoryProvider).requestEmailCode(widget.email);
      if (mounted) {
        setState(() {
          _devOtp = devOtp;
          _note = 'A new code is on its way.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Check your email'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('We sent a 6-digit code to ${widget.email}. It works for 10 minutes.',
              style: const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          const SizedBox(height: 14),
          TextField(
            key: const Key('email-code'),
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(hintText: '6-digit code', counterText: '', errorText: _error),
            onSubmitted: (_) => _busy ? null : _verify(),
          ),
          if (_devOtp != null) ...[
            const SizedBox(height: 6),
            Text('Dev code: $_devOtp', style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
          ],
          if (_note != null) ...[
            const SizedBox(height: 6),
            Text(_note!, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _busy ? null : _resend, child: const Text('Resend code')),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: _busy ? null : _verify,
          style: ElevatedButton.styleFrom(minimumSize: const Size(96, 40)),
          child: _busy
              ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
              : const Text('Verify'),
        ),
      ],
    );
  }
}
