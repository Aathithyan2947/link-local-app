import 'package:flutter/material.dart';
import '../network/network_failure.dart';
import '../theme/app_colors.dart';

/// Distinguishes "this failed" from "this worked, but check it" — a coarse GPS
/// fix is worth flagging without dressing it up as an error.
enum BannerTone { error, warning }

class ErrorBanner extends StatelessWidget {
  const ErrorBanner({super.key, required this.message, this.tone = BannerTone.error, this.action});
  final String message;
  final BannerTone tone;

  /// Optional fix-it action shown under the message (e.g. "Switch to Pune").
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final isWarning = tone == BannerTone.warning;
    final color = isWarning ? AppColors.warning : AppColors.error;
    // A connection problem ends with a short code for support; it goes on its own small line.
    final (:text, :code) = splitFailureCode(message);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            children: [
              Icon(isWarning ? Icons.warning_amber_rounded : Icons.error_outline, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: code == null
                    ? Text(text, style: TextStyle(color: color))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(text, style: TextStyle(color: color)),
                          const SizedBox(height: 2),
                          Text('Code $code', style: const TextStyle(color: AppColors.textSecondary, fontSize: 11.5)),
                        ],
                      ),
              ),
            ],
          ),
          ?action,
        ],
      ),
    );
  }
}
