import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/navigation/push_guard.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/load_error.dart';
import '../data/payouts_repository.dart';
import 'payout_account_form_screen.dart';

String _inr(int paise) => '₹${NumberFormat.decimalPatternDigits(locale: 'en_IN', decimalDigits: paise % 100 == 0 ? 0 : 2).format(paise / 100)}';
final _day = DateFormat('d MMM');

/// What happens to one payout, in words.
String payoutStatusText(PayoutItem p) => switch (p.status) {
      'awaiting_account' => 'Waiting for your bank details',
      'sending' => 'Sending',
      'failed' => "Couldn't send yet: LinkLocal will retry",
      'cancelled' => 'Refunded to the buyer',
      'reversed' => 'Refunded to the buyer',
      'partially_reversed' => 'Partly refunded to the buyer',
      _ when p.onHold => 'On hold until ${_day.format(p.releaseAt)}',
      _ => 'Released to your bank',
    };

/// Profile → Payouts: the bank account the member's share of payments goes to, and what's on
/// its way. Payments for orders, bookings, paid events and groups reach the payee through
/// Razorpay Route, held until the order is delivered or the event is over.
class PayoutsScreen extends ConsumerWidget {
  const PayoutsScreen({super.key});

  Future<void> _openForm(BuildContext context, WidgetRef ref, {PayoutAccount? current}) async {
    final saved = await context.pushPage<bool>(MaterialPageRoute(
      builder: (_) => PayoutAccountFormScreen(changeBankOnly: current != null, currentHolder: current?.beneficiaryName),
    ));
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(current == null ? 'Bank account added. Razorpay is checking it.' : 'Bank account updated. Razorpay is checking it.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(payoutOverviewProvider);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Payouts')),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: () => ref.refresh(payoutOverviewProvider.future),
        child: async.when(
          loading: () => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
          error: (e, _) => ListView(
            padding: const EdgeInsets.all(24),
            children: [LoadError(error: e, what: 'your payouts', onRetry: () => ref.invalidate(payoutOverviewProvider))],
          ),
          data: (o) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (!o.enabled)
                const _Note(
                  icon: Icons.info_outline,
                  text: "Payouts aren't switched on yet. What people pay you is recorded here, and "
                      "you'll be able to add your bank account once they open.",
                ),
              _AccountCard(
                overview: o,
                onAdd: () => _openForm(context, ref),
                onChange: () => _openForm(context, ref, current: o.account),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _Total('On hold', o.onHoldPaise),
                  const SizedBox(width: 10),
                  _Total('Released', o.releasedPaise),
                  const SizedBox(width: 10),
                  _Total(o.account == null ? 'Needs bank details' : 'Not sent yet', o.awaitingAccountPaise),
                ],
              ),
              const SizedBox(height: 22),
              const Text('Recent payments to you', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              Text(
                'Held until an order is delivered (or 7 days), a day after an event, or 3 days for a group. '
                '${o.commissionPercent > 0 ? 'LinkLocal keeps ${o.commissionPercent.toStringAsFixed(o.commissionPercent % 1 == 0 ? 0 : 1)}% of each payment, plus' : 'LinkLocal keeps only'}'
                ' the ₹20 platform fee on product orders.',
                style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
              const SizedBox(height: 10),
              if (o.payouts.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text('No payments to you yet', style: TextStyle(color: AppColors.textSecondary)),
                  ),
                )
              else
                for (final p in o.payouts) _PayoutRow(p),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.overview, required this.onAdd, required this.onChange});
  final PayoutOverview overview;
  final VoidCallback onAdd;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    final a = overview.account;
    if (a == null) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Get paid to your bank', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 6),
            const Text(
              'Add the bank account where your share of orders, bookings, paid events and groups should go.',
              style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary, height: 1.35),
            ),
            if (overview.enabled) ...[
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Add bank account'),
              ),
            ],
          ],
        ),
      );
    }
    final (Color tone, IconData icon) = switch (a.status) {
      'activated' => (AppColors.success, Icons.verified_outlined),
      'needs_clarification' || 'suspended' => (AppColors.error, Icons.error_outline),
      _ => (AppColors.textSecondary, Icons.hourglass_top_rounded),
    };
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: a.needsCorrection ? AppColors.error : AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_balance_outlined, color: AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Bank ••••${a.bankAccountLast4}',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ),
              Icon(icon, size: 18, color: tone),
              const SizedBox(width: 4),
              Text(a.statusLabel, style: TextStyle(color: tone, fontWeight: FontWeight.w600, fontSize: 13)),
            ],
          ),
          const SizedBox(height: 8),
          Text('${a.beneficiaryName} · ${a.ifsc}', style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
          Text('PAN ••••${a.panLast4} · ${a.businessType == 'individual' ? 'Personal' : 'Business'}',
              style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary)),
          if (!a.isActive && !a.needsCorrection && a.status != 'suspended') ...[
            const SizedBox(height: 10),
            const Text(
              'Razorpay is checking your details. Payments you receive meanwhile are kept and sent once it’s done.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
          ],
          if (a.needsCorrection) ...[
            const SizedBox(height: 10),
            const Text('Razorpay needs a correction:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            for (final r in a.requirements)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('• $r', style: const TextStyle(fontSize: 13, color: AppColors.error)),
              ),
          ],
          if (a.status == 'suspended') ...[
            const SizedBox(height: 10),
            const Text('Payouts to this account are paused. Contact LinkLocal support.',
                style: TextStyle(fontSize: 12.5, color: AppColors.error)),
          ],
          if (overview.enabled) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: onChange,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                child: Text(a.needsCorrection ? 'Update bank account' : 'Change bank account'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.paise);
  final String label;
  final int paise;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          decoration: BoxDecoration(color: AppColors.primarySurface, borderRadius: BorderRadius.circular(12)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_inr(paise), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
        ),
      );
}

class _PayoutRow extends StatelessWidget {
  const _PayoutRow(this.p);
  final PayoutItem p;

  @override
  Widget build(BuildContext context) {
    final refunded = p.status == 'cancelled' || p.status == 'reversed';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.label, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(
                  '${p.paidAt == null ? '' : '${_day.format(p.paidAt!)} · '}${_inr(p.grossPaise)} paid'
                  '${p.feePaise > 0 ? ' · ${_inr(p.feePaise)} LinkLocal fee' : ''}',
                  style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                ),
                const SizedBox(height: 4),
                Text(payoutStatusText(p),
                    style: TextStyle(fontSize: 12.5, color: refunded ? AppColors.textMuted : AppColors.primary)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _inr(refunded ? p.amountPaise : p.amountPaise - p.reversedPaise),
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 15,
              color: refunded ? AppColors.textMuted : AppColors.ink,
              decoration: refunded ? TextDecoration.lineThrough : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.primarySurface, borderRadius: BorderRadius.circular(12)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: AppColors.primary),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13, height: 1.35))),
          ],
        ),
      );
}
