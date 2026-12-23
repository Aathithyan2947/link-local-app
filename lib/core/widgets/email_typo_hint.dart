import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../validation/email_rules.dart';

/// "Did you mean sneha@gmail.com?" under an email field, when the address looks like a slip in a
/// common provider's name. Tapping it fixes the address; ignoring it changes nothing, as an
/// unusual address can be right. Shown once the person pauses, so it doesn't flicker while
/// they're still typing ".com".
class EmailTypoHint extends StatefulWidget {
  const EmailTypoHint({super.key, required this.controller, this.onFixed});

  /// The email field's.
  final TextEditingController controller;

  /// After the address was fixed (setting a controller's text doesn't call the field's onChanged).
  final VoidCallback? onFixed;

  @override
  State<EmailTypoHint> createState() => _EmailTypoHintState();
}

class _EmailTypoHintState extends State<EmailTypoHint> {
  static const _pause = Duration(milliseconds: 700);

  Timer? _wait;
  String? _suggestion;
  late String _seen = widget.controller.text;

  @override
  void initState() {
    super.initState();
    _suggestion = EmailRules.suggestion(_seen);
    widget.controller.addListener(_typed);
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.controller.removeListener(_typed);
    super.dispose();
  }

  void _typed() {
    final text = widget.controller.text;
    if (text == _seen) return; // only the cursor moved
    _seen = text;
    _wait?.cancel();
    if (_suggestion != null) setState(() => _suggestion = null);
    _wait = Timer(_pause, () => setState(() => _suggestion = EmailRules.suggestion(_seen)));
  }

  void _fix(String email) {
    widget.controller.value =
        TextEditingValue(text: email, selection: TextSelection.collapsed(offset: email.length));
    _wait?.cancel();
    widget.onFixed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final email = _suggestion;
    if (email == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        key: const Key('email-typo-hint'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => _fix(email),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Text.rich(
            TextSpan(
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5),
              children: [
                const TextSpan(text: 'Did you mean '),
                TextSpan(
                  text: email,
                  style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700),
                ),
                const TextSpan(text: '?'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
