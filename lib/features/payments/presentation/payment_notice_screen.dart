import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../data/payment_charge.dart';

/// After checkout, when the outcome is neither plain success nor a retryable failure:
/// - refunded: the money arrived but couldn't be applied any more (the event filled up, the order
///   was cancelled…), so the server is giving it back;
/// - pending: the bank hasn't confirmed yet; the server records it when it does.
///
/// Done just closes it; the screen that opened it decides what to report to its own caller.
class PaymentNoticeScreen extends StatelessWidget {
  const PaymentNoticeScreen({super.key, required this.result, required this.amount});
  final PaymentResult result;
  final double amount;

  @override
  Widget build(BuildContext context) {
    final refunded = result.outcome == PaymentOutcome.refunded;
    final reason = result.message;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(refunded ? Icons.replay_circle_filled : Icons.hourglass_top_rounded,
                  color: refunded ? AppColors.primary : AppColors.textSecondary, size: 96),
              const SizedBox(height: 24),
              Text(refunded ? 'Payment Refunded' : 'Payment Processing',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: AppColors.ink)),
              const SizedBox(height: 8),
              Text(
                refunded
                    ? "We couldn't complete this${reason == null ? '' : ': $reason'}. "
                        'Your money is on its way back and reaches your account in 5–7 working days.'
                    : "Your bank hasn't confirmed the payment yet. We'll update it as soon as it does; "
                        "if the payment doesn't go through, any money taken is returned automatically.",
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 20),
              Text('₹${amount.toStringAsFixed(0)}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 28, color: AppColors.ink)),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
