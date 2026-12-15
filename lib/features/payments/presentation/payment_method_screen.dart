import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../data/payment_charge.dart';
import 'payment_failed_screen.dart';
import 'payment_success_screen.dart';
import 'payment_notice_screen.dart';
import '../../../core/navigation/push_guard.dart';

/// Payment method selection — the "Payment - 1" frame. Next opens Razorpay checkout on the
/// chosen method (servers in mock mode take no money and say yes at once).
class PaymentMethodScreen extends ConsumerStatefulWidget {
  const PaymentMethodScreen({super.key, required this.charge, required this.total});
  final PaymentCharge charge;
  final double total;

  @override
  ConsumerState<PaymentMethodScreen> createState() => _PaymentMethodScreenState();
}

class _PaymentMethodScreenState extends ConsumerState<PaymentMethodScreen> {
  String _method = 'upi';
  bool _paying = false;

  static const _methods = [
    ('upi', 'UPI', 'Pay using any UPI app', Icons.account_balance_wallet_outlined),
    ('card', 'Credit/Debit Card', 'Visa, Master Card, RuPay', Icons.credit_card),
    ('net_banking', 'Net Banking', 'All major banks supported', Icons.account_balance_outlined),
  ];

  /// Pops `true` once a payment completes, `false` when it can't, and `null` when the bank
  /// hasn't confirmed yet — the caller (cart review, the SP profile's pay-a-booking action, a paid
  /// group or event) uses that to know the charge went through.
  Future<void> _next() async {
    setState(() => _paying = true);
    final result = await runPayment(ref, widget.charge, method: _method);
    if (!mounted) return;
    setState(() => _paying = false);
    final amount = result.amount ?? widget.total;
    switch (result.outcome) {
      case PaymentOutcome.paid:
        final done = await context.pushPage<bool>(
          MaterialPageRoute(builder: (_) => PaymentSuccessScreen(amount: amount)),
        );
        if (mounted) Navigator.of(context).pop(done ?? true);
      case PaymentOutcome.cancelled:
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment cancelled')));
      case PaymentOutcome.failed:
        final retried = await context.pushPage<bool>(
          MaterialPageRoute(
            builder: (_) => PaymentFailedScreen(
                charge: widget.charge, amount: amount, paymentMethod: _method, reason: result.message),
          ),
        );
        if (mounted && retried == true) Navigator.of(context).pop(true);
      case PaymentOutcome.refunded || PaymentOutcome.pending:
        await context.pushPage<void>(
          MaterialPageRoute(builder: (_) => PaymentNoticeScreen(result: result, amount: amount)),
        );
        if (mounted) Navigator.of(context).pop(result.outcome == PaymentOutcome.refunded ? false : null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Payment Method')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ElevatedButton(
            onPressed: _paying ? null : _next,
            child: _paying
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : const Text('Next'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(gradient: AppColors.brandGradient, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Total Payment', style: TextStyle(color: Colors.white70, fontSize: 13)),
                const SizedBox(height: 4),
                Text('₹ ${widget.total.toStringAsFixed(0)}',
                    style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const Text('Choose a Payment Method', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          const SizedBox(height: 12),
          ..._methods.map((m) {
            final on = _method == m.$1;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _method = m.$1),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: on ? AppColors.primarySurface : AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: on ? AppColors.primary : AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(m.$4, color: AppColors.primary),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.$2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                            const SizedBox(height: 2),
                            Text(m.$3, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                          ],
                        ),
                      ),
                      Icon(on ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: on ? AppColors.primary : AppColors.textMuted),
                    ],
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
