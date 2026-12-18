import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../network/api_exception.dart';
import '../theme/app_colors.dart';

/// "Check your email": asks for the 6-digit code sent to [email] and checks it in place, so a
/// wrong code shows under the field. The code only ever comes from the inbox (it isn't filled
/// in). [onVerify] makes the server call with the code and throws when it's refused;
/// [onResend] asks for a new one. Pops `true` once [onVerify] succeeds.
class EmailCodeDialog extends StatefulWidget {
  const EmailCodeDialog({
    super.key,
    required this.email,
    required this.onVerify,
    required this.onResend,
    this.codeField = 'code',
  });

  final String email;
  final Future<void> Function(String code) onVerify;
  final Future<void> Function() onResend;

  /// The field the server names in its error for a wrong code.
  final String codeField;

  @override
  State<EmailCodeDialog> createState() => _EmailCodeDialogState();
}

class _EmailCodeDialogState extends State<EmailCodeDialog> {
  final _code = TextEditingController();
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
      await widget.onVerify(code);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      final err = ApiException.from(e);
      if (mounted) setState(() => _error = err.fieldError(widget.codeField) ?? err.message);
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
      await widget.onResend();
      if (mounted) setState(() => _note = 'A new code is on its way.');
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
