import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/primary_button.dart';
import '../application/auth_controller.dart';

/// Sign-up's role step: everyone joins as a resident; ticking the one card makes them a service
/// provider as well (and goes on to pick their service). "Maybe later" stays a resident and is
/// recorded, so Home can remind them and the admin can see who might offer services.
class RoleSelectionScreen extends ConsumerStatefulWidget {
  const RoleSelectionScreen({super.key});

  @override
  ConsumerState<RoleSelectionScreen> createState() => _RoleSelectionScreenState();
}

class _RoleSelectionScreenState extends ConsumerState<RoleSelectionScreen> {
  bool _offersServices = false;
  bool _maybeLater = false;
  bool _loading = false;
  String? _error;

  Future<void> _continue() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_offersServices) {
        // Set type, then go pick services (which finishes onboarding → home).
        await ref.read(authControllerProvider.notifier).setUserType('service_provider');
        if (mounted) context.go(Routes.serviceCategory);
      } else {
        await ref.read(authControllerProvider.notifier).setUserType('resident', offerServicesLater: _maybeLater);
        if (mounted) context.go(Routes.verificationHold);
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(automaticallyImplyLeading: false),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Do you also provide special services that you can offer the community?',
                  style: theme.textTheme.headlineSmall),
              const SizedBox(height: 28),
              _RoleCard(
                icon: Icons.work_outline,
                title: 'Yes, I provide services',
                subtitle:
                    'Choose this if you are a home baker, tutor or medical services professional, legal professional etc.',
                selected: _offersServices,
                onTap: () => setState(() {
                  _offersServices = !_offersServices;
                  if (_offersServices) _maybeLater = false;
                }),
              ),
              const SizedBox(height: 12),
              _RoleCard(
                icon: Icons.schedule_outlined,
                title: 'Maybe later',
                subtitle: 'I might offer services in future',
                selected: _maybeLater,
                compact: true,
                onTap: () => setState(() {
                  _maybeLater = !_maybeLater;
                  if (_maybeLater) _offersServices = false;
                }),
              ),
              const SizedBox(height: 16),
              Text(
                  "Not offering services? Just continue: you'll join as a resident. You can start offering "
                  'services any time from your Profile.',
                  style: theme.textTheme.bodyMedium),
              const Spacer(),
              if (_error != null) ...[ErrorBanner(message: _error!), const SizedBox(height: 12)],
              PrimaryButton(label: 'Continue', loading: _loading, onPressed: _continue),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  /// The lighter, secondary choice ("Maybe later"): less padding, a smaller icon.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: EdgeInsets.all(compact ? 14 : 20),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySurface : AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              height: compact ? 40 : 52,
              width: compact ? 40 : 52,
              decoration: BoxDecoration(
                color: selected ? AppColors.primary : AppColors.field,
                borderRadius: BorderRadius.circular(compact ? 12 : 14),
              ),
              child: Icon(icon, color: selected ? Colors.white : AppColors.textSecondary, size: compact ? 22 : 26),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            Icon(selected ? Icons.check_circle : Icons.circle_outlined,
                color: selected ? AppColors.primary : AppColors.textMuted),
          ],
        ),
      ),
    );
  }
}
