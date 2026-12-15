import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../data/payment_charge.dart';
import '../../../core/navigation/push_guard.dart';
import 'payment_notice_screen.dart';
import 'payment_success_screen.dart';

/// The "Failed" frame — matches the Figma copy exactly ("Payment Failed" / "Your payment has
/// failed to transfer" / "Retry Payment"). Retry re-attempts the same charge in place, per
/// Figma, rather than navigating back to method selection. Pops `true` once a retry is paid.
class PaymentFailedScreen extends ConsumerStatefulWidget {
  const PaymentFailedScreen(
      {super.key, required this.charge, required this.amount, this.paymentMethod = 'upi', this.reason});
  final PaymentCharge charge;
  final double amount;
  final String paymentMethod;

  /// What Razorpay or the server said went wrong, when known.
  final String? reason;

  @override
  ConsumerState<PaymentFailedScreen> createState() => _PaymentFailedScreenState();
}

class _PaymentFailedScreenState extends ConsumerState<PaymentFailedScreen> {
  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    final result = await runPayment(ref, widget.charge, method: widget.paymentMethod);
    if (!mounted) return;
    setState(() => _retrying = false);
    final amount = result.amount ?? widget.amount;
    switch (result.outcome) {
      // Pass the outcome down to whoever opened this screen, as the method screen does: a
      // pushReplacement would complete our caller's await with null instead.
      case PaymentOutcome.paid:
        final done = await context.pushPage<bool>(
          MaterialPageRoute(builder: (_) => PaymentSuccessScreen(amount: amount)),
        );
        if (mounted) Navigator.of(context).pop(done ?? true);
      case PaymentOutcome.refunded || PaymentOutcome.pending:
        await context.pushPage<void>(
          MaterialPageRoute(builder: (_) => PaymentNoticeScreen(result: result, amount: amount)),
        );
        if (mounted) Navigator.of(context).pop(result.outcome == PaymentOutcome.refunded ? false : null);
      case PaymentOutcome.cancelled:
        break;
      case PaymentOutcome.failed:
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result.message == null
              ? "Still couldn't complete the payment."
              : "Still couldn't complete the payment: ${result.message}"),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.cancel, color: AppColors.error, size: 96),
              const SizedBox(height: 24),
              const Text('Payment Failed',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: AppColors.ink)),
              const SizedBox(height: 8),
              const Text('Your payment has failed to transfer',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
              if (widget.reason != null) ...[
                const SizedBox(height: 6),
                Text(widget.reason!,
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, color: AppColors.textMuted)),
              ],
              const SizedBox(height: 20),
              Text('₹${widget.amount.toStringAsFixed(0)}',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 28, color: AppColors.ink)),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _retrying ? null : _retry,
                  style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: _retrying
                      ? const SizedBox(
                          height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                      : const Text('Retry Payment'),
                ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
