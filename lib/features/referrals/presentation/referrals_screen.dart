import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../feed/data/post_models.dart' show relativeTime;
import '../../home/presentation/widgets/home_widgets.dart';
import '../data/invite_rules.dart';
import '../data/referral_models.dart';
import '../data/referrals_repository.dart';

String _inviteMessage(String code) =>
    "Join me on LinkLocal — your neighbourhood's app for local services, events and groups! "
    'Use my invite code $code when you sign up.';

/// Digits-only, prefixed with the India country code if a bare 10-digit
/// number was entered — what WhatsApp's wa.me deep link expects.
String _waNumber(String phone) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  return digits.length == 10 ? '91$digits' : digits;
}

class ReferralsScreen extends ConsumerWidget {
  const ReferralsScreen({super.key});

  /// Copying the code counts as an invite shared (BUG-127; once a day, the server decides).
  Future<void> _recordCopy(WidgetRef ref) async {
    try {
      await ref.read(referralsRepositoryProvider).sendInvite(channel: 'copy');
      ref.invalidate(referralsProvider);
    } catch (_) {
      // The code is copied either way: the count is bookkeeping.
    }
  }

  Future<void> _openInviteSheet(BuildContext context, WidgetRef ref, String code) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _InviteSheet(code: code),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(referralsProvider);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        title: const Text('Invite & Earn Together'),
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
        error: (e, _) => Center(child: OutlinedButton(onPressed: () => ref.invalidate(referralsProvider), child: const Text('Retry'))),
        data: (s) => RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () => ref.refresh(referralsProvider.future),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  // Shared, not "sent": whether a message went out can't be known (BUG-050).
                  Expanded(child: _StatTile(label: 'Invites shared', value: '${s.invitedCount}')),
                  const SizedBox(width: 10),
                  Expanded(child: _StatTile(label: 'Registered', value: '${s.registeredCount}')),
                  const SizedBox(width: 10),
                  Expanded(child: _StatTile(label: 'Points Earned', value: '${s.pointsBalance}')),
                ],
              ),
              // Points are set per city in the admin portal, and come once the friend is verified.
              if (s.pointsPerReferral > 0) ...[
                const SizedBox(height: 12),
                Text(
                  'You earn ${s.pointsPerReferral} points when a friend joins with your code and is verified.',
                  key: const ValueKey('points-rule'),
                  style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Both may shrink, so large accessibility text wraps instead of overflowing.
                        const Flexible(
                          child: Text('Daily referral limit', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text('${s.dailySent}/${s.dailyLimit} Used today',
                              textAlign: TextAlign.end,
                              style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: s.dailyLimit == 0 ? 0 : (s.dailySent / s.dailyLimit).clamp(0, 1),
                        minHeight: 8,
                        backgroundColor: AppColors.field,
                        valueColor: const AlwaysStoppedAnimation(AppColors.primary),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(gradient: AppColors.brandGradient, borderRadius: BorderRadius.circular(16)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Your Invite Code', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 8),
                    Text(s.inviteCode, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _openInviteSheet(context, ref, s.inviteCode),
                            icon: const Icon(Icons.share_outlined, color: Colors.white, size: 18),
                            label: const Text('Share', style: TextStyle(color: Colors.white)),
                            style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.white)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: s.inviteCode));
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Invite code copied')));
                              _recordCopy(ref);
                            },
                            icon: const Icon(Icons.copy_outlined, color: Colors.white, size: 18),
                            label: const Text('Copy', style: TextStyle(color: Colors.white)),
                            style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.white)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const Text('People you referred', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: AppColors.ink)),
              const SizedBox(height: 10),
              if (s.referred.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No invites sent yet.')),
              for (final p in s.referred) ...[_ReferredTile(person: p), const SizedBox(height: 10)],
            ],
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
      child: Column(
        children: [
          Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20, color: AppColors.primary)),
          const SizedBox(height: 4),
          Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}

class _ReferredTile extends StatelessWidget {
  const _ReferredTile({required this.person});
  final ReferredPerson person;

  @override
  Widget build(BuildContext context) {
    final registered = person.isRegistered;
    // Invite sent → signed up (points wait for verification) → points earned.
    final status = registered
        ? 'Joined via your invite · ${relativeTime(person.registeredAt)}'
        : person.isSignedUp
            ? 'Signed up · points when verified'
            : 'Invite sent · ${relativeTime(person.createdAt)}';
    final chip = registered
        ? (person.pointsCredited > 0 ? '+${person.pointsCredited} points' : 'Registered')
        : person.isSignedUp
            ? 'Signed up'
            : 'Pending';
    final chipColor = registered ? AppColors.success : (person.isSignedUp ? AppColors.primary : AppColors.warning);
    final subtitle = [?person.phoneLine, status].join(' · ');
    final numberOnly = person.phone != null && person.phoneLine == null && person.invitedName == null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.border)),
      child: Row(
        children: [
          numberOnly
              ? const CircleAvatar(
                  radius: 20,
                  backgroundColor: AppColors.primarySurface,
                  child: Icon(Icons.person_outline, color: AppColors.primary),
                )
              : Avatar(name: person.title, radius: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(person.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: chipColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              chip,
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: chipColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _InviteSheet extends ConsumerStatefulWidget {
  const _InviteSheet({required this.code});
  final String code;

  @override
  ConsumerState<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends ConsumerState<_InviteSheet> {
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();
  final _phoneFocus = FocusNode();
  bool _sending = false;

  /// The number's error waits until it's had a fair chance: 10 digits typed, or the field left.
  bool _phoneTouched = false;

  @override
  void initState() {
    super.initState();
    _phoneFocus.addListener(() {
      if (!_phoneFocus.hasFocus && _phoneController.text.isNotEmpty) setState(() => _phoneTouched = true);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _phoneFocus.dispose();
    super.dispose();
  }

  String? get _nameError => inviteNameError(_nameController.text);
  String? get _phoneError => inviteMobileError(_phoneController.text);
  bool get _valid => _nameError == null && _phoneError == null;

  Future<void> _sendViaWhatsApp() async {
    if (!_valid) return;
    final phone = normalizeIndianMobile(_phoneController.text);
    setState(() => _sending = true);
    try {
      await ref.read(referralsRepositoryProvider).sendInvite(
            name: _nameController.text.trim().isEmpty ? null : _nameController.text.trim(),
            phone: phone,
            channel: 'whatsapp',
          );
      ref.invalidate(referralsProvider);
      final text = Uri.encodeComponent(_inviteMessage(widget.code));
      await launchUrl(Uri.parse('https://wa.me/${_waNumber(phone)}?text=$text'), mode: LaunchMode.externalApplication);
      if (mounted) Navigator.of(context).pop();
    } on DioException catch (e) {
      // The server's own reason (e.g. today's limit, or a field it rejected).
      final err = ApiException.fromDio(e);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(err.statusCode == 400 ? err.message : "Couldn't send invite")),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't send invite")));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Counted as an invite shared too (BUG-050), though it has no number to follow up.
  Future<void> _shareGenerically() async {
    // The sheet closes first, and its ref with it.
    final container = ProviderScope.containerOf(context, listen: false);
    Navigator.of(context).pop();
    try {
      await container.read(referralsRepositoryProvider).sendInvite(channel: 'other');
      container.invalidate(referralsProvider);
    } catch (_) {
      // Sharing still goes ahead: the count is bookkeeping.
    }
    await SharePlus.instance.share(ShareParams(text: _inviteMessage(widget.code)));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        decoration: const BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Invite a friend', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
            const SizedBox(height: 4),
            const Text("Add their number to send via WhatsApp and track when they join.",
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            const SizedBox(height: 16),
            TextField(
              controller: _nameController,
              maxLength: kInviteNameMax,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'Name (optional)', errorText: _nameError),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: _phoneController,
              focusNode: _phoneFocus,
              keyboardType: TextInputType.phone,
              inputFormatters: const [IndianMobileInputFormatter()],
              onChanged: (v) => setState(() => _phoneTouched = _phoneTouched || v.length == 10),
              decoration: InputDecoration(
                labelText: 'Mobile number',
                prefixText: '+91 ',
                errorText: _phoneTouched ? _phoneError : null,
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _sending || !_valid ? null : _sendViaWhatsApp,
              child: _sending
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : const Text('Send via WhatsApp'),
            ),
            const SizedBox(height: 10),
            Center(
              child: TextButton(onPressed: _sending ? null : _shareGenerically, child: const Text('Share another way')),
            ),
          ],
        ),
      ),
    );
  }
}
