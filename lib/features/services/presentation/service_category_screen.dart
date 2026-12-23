import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/error_banner.dart';
import '../../../core/widgets/load_error.dart';
import '../../../core/widgets/primary_button.dart';
import '../../auth/application/auth_controller.dart';
import '../../business/data/business_repository.dart';
import '../../discovery/discovery_repository.dart';
import '../../home/presentation/widgets/service_icons.dart';
import '../../profile/data/profile_models.dart';
import '../../profile/data/profile_repository.dart';
import '../../reference/reference_models.dart';
import '../../reference/reference_repository.dart';
import '../data/service_profile_repository.dart';
import 'category_fields_form_screen.dart';

/// Longest name a typed-in "Other" service may have (the server's limit).
const kCustomServiceMaxLength = 60;

/// Picks the one service a provider offers (BUG-077/107, Figma "Frame 11"): the sign-up step,
/// My Service ([editing]), or a resident starting to offer services ([becomeProvider]).
class ServiceCategoryScreen extends ConsumerStatefulWidget {
  const ServiceCategoryScreen({
    super.key,
    this.editing = false,
    this.returnOnChange = false,
    this.becomeProvider = false,
  });

  /// My Service (BUG-096): the current service comes picked, including a typed-in "Other"
  /// still waiting for approval (the list only has approved ones), and Save comes back here
  /// instead of continuing sign-up.
  final bool editing;

  /// Opened from the setup form's Service row: after a change, return `true` to that form
  /// (which reloads with the new service's questions) instead of offering setup here.
  final bool returnOnChange;

  /// "Offer your services" after sign-up: the service is saved first, then the member becomes a
  /// provider (so nobody is ever a provider without one), then setup is offered as in My Service.
  final bool becomeProvider;

  @override
  ConsumerState<ServiceCategoryScreen> createState() => _ServiceCategoryScreenState();
}

class _ServiceCategoryScreenState extends ConsumerState<ServiceCategoryScreen> {
  /// The picked service from the list (or the provider's own pending one); null with [_other].
  int? _picked;
  bool _other = false;
  final _otherCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _loading = false;
  String? _error;

  /// My Service only: the service saved before this edit, and a typed-in one awaiting approval.
  MyService? _current;
  MyService? _pending;
  bool _loadingCurrent = false;

  @override
  void initState() {
    super.initState();
    if (widget.editing) _loadCurrent();
  }

  Future<void> _loadCurrent() async {
    setState(() => _loadingCurrent = true);
    try {
      final services = (await ref.read(myProfileProvider.future)).services;
      if (!mounted) return;
      // Older accounts could hold several; the first is the one they keep.
      final current = services.isEmpty ? null : services.first;
      setState(() {
        _current = current;
        _picked = current?.subcategoryId;
        if (current != null && current.isPending) _pending = current;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = errorText(e, fallback: "Couldn't load your service. Go back and try again."));
      }
    } finally {
      if (mounted) setState(() => _loadingCurrent = false);
    }
  }

  @override
  void dispose() {
    _otherCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isOther(ServiceSubcategory s) {
    final n = s.name.toLowerCase().trim();
    return n == 'other' || n == 'others';
  }

  void _pick(int id) => setState(() {
        _picked = id;
        _other = false;
        _error = null;
      });

  void _pickOther() => setState(() {
        _other = true;
        _picked = null;
        _error = null;
      });

  bool get _hasChoice => _other ? _otherCtrl.text.trim().isNotEmpty : _picked != null;

  /// My Service: nothing to save until the pick differs from the current service.
  bool get _changed => _other || _picked != _current?.subcategoryId;

  String? _pickedName(List<ServiceCategory> categories) {
    if (_other) return _otherCtrl.text.trim();
    if (_picked == _pending?.subcategoryId) return _pending?.name;
    for (final c in categories) {
      for (final s in c.subcategories) {
        if (s.id == _picked) return s.name;
      }
    }
    return null;
  }

  Future<void> _continue() async {
    if (!_hasChoice) {
      setState(() => _error = _other ? 'Please enter the name of your service' : 'Select the service you offer');
      return;
    }
    final newName = _pickedName(ref.read(serviceCategoriesProvider).asData?.value ?? const []) ?? 'this service';
    if (widget.becomeProvider) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Start offering $newName?'),
          content: Text('Neighbours will see you as a $newName provider. You can stop any time from My Service.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Start')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    // Switching service is a real change to the profile, so it's confirmed first.
    if (widget.editing && _current != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Change your service?'),
          content: Text('Your profile will show $newName instead of ${_current!.name}. '
              'Your answers for ${_current!.name} are kept if you switch back.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Change')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(serviceProfileRepositoryProvider).saveServiceTypes(
        _other ? const [] : [_picked!],
        // No categoryId: the backend files it under a shared "Other" category for approval.
        customServices: _other ? [{'name': _otherCtrl.text.trim()}] : const [],
      );
      if (widget.becomeProvider) {
        await ref.read(authControllerProvider.notifier).setUserType('service_provider');
      } else {
        await ref.read(authControllerProvider.notifier).refreshUser();
      }
      if (!mounted) return;
      if (!widget.editing && !widget.becomeProvider) {
        context.go(Routes.verificationHold);
        return;
      }
      await _afterEdit(newName);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// My Service saved: refresh what depends on the service, then offer to answer the new
  /// service's setup questions, or come back.
  Future<void> _afterEdit(String newName) async {
    ref.invalidate(myProfileProvider);
    ref.invalidate(customFieldsProvider);
    ref.invalidate(myProviderFeaturesProvider);
    ref.invalidate(serviceProviderDetailProvider);
    if (widget.returnOnChange) {
      Navigator.pop(context, true);
      return;
    }

    var fields = const <CustomField>[];
    var hasMenu = false;
    try {
      fields = await ref.read(customFieldsProvider.future);
      if (fields.isNotEmpty) hasMenu = (await ref.read(myProviderFeaturesProvider.future)).hasMenu;
    } catch (_) {
      // Saved either way; the profile banner still asks for anything required.
    }
    if (!mounted) return;
    final steps = onboardingCategories(fields, hasMenu: hasMenu);
    if (steps.isNotEmpty) {
      // Saved: Save shouldn't keep spinning behind the question.
      setState(() => _loading = false);
      final setUp = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Set up $newName now?'),
          content: const Text('Answer a few questions so neighbours know what you offer.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Set up now')),
          ],
        ),
      );
      if (!mounted) return;
      // The chain ends on the provider's own page, clearing this screen off the stack.
      if (setUp == true) return pushOnboardingStep(context, ref, steps);
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(widget.becomeProvider ? "You're now listed as a $newName provider" : 'Service updated'),
    ));
    Navigator.pop(context, true);
  }

  /// My Service: back to resident. Refused while they have open orders or bookings as the
  /// provider; their service and answers are kept in case they come back.
  Future<void> _stopOffering() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Stop offering services?'),
        content: const Text("You'll no longer be listed as a service provider. Your service details "
            'are kept if you start again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Stop offering'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).setUserType('resident');
      ref.invalidate(myProfileProvider);
      ref.invalidate(serviceProviderDetailProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text("You've stopped offering services")));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(serviceCategoriesProvider);
    final canSave = _hasChoice && (!widget.editing || _changed);

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        title: Text(widget.becomeProvider ? 'Offer your services' : (widget.editing ? 'My Service' : 'Your Service')),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Pick the one service you offer.', style: TextStyle(color: AppColors.textSecondary)),
                  const SizedBox(height: 12),
                  TextField(
                    key: const ValueKey('service-search'),
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v.toLowerCase().trim()),
                    decoration: InputDecoration(
                      hintText: 'Search your service...',
                      prefixIcon: const Icon(Icons.search, color: AppColors.textMuted),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close, color: AppColors.textMuted),
                              onPressed: () => setState(() {
                                _searchCtrl.clear();
                                _query = '';
                              }),
                            ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loadingCurrent
                  ? const Center(child: CircularProgressIndicator())
                  : categoriesAsync.when(
                      loading: () => const Center(child: CircularProgressIndicator()),
                      error: (e, _) => LoadError(error: e, what: 'the services', onRetry: () => ref.invalidate(serviceCategoriesProvider)),
                      data: _buildList,
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Column(
                children: [
                  if (_error != null) ...[ErrorBanner(message: _error!), const SizedBox(height: 12)],
                  PrimaryButton(
                    label: widget.editing ? 'Save' : 'Continue',
                    loading: _loading,
                    onPressed: _loadingCurrent || !canSave ? null : _continue,
                  ),
                  if (widget.editing && !widget.returnOnChange)
                    TextButton(
                      onPressed: _loading ? null : _stopOffering,
                      style: TextButton.styleFrom(foregroundColor: AppColors.error),
                      child: const Text('Stop offering services', style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Every service in one list, as in the Figma: an icon and the name, the category only where
  /// two categories share a name. Each category's own "Other" is left out for the one at the end.
  Widget _buildList(List<ServiceCategory> categories) {
    final all = [
      for (final c in categories)
        for (final s in c.subcategories)
          if (!_isOther(s)) (service: s, category: c.name),
    ];
    final nameCount = <String, int>{};
    for (final e in all) {
      final n = e.service.name.toLowerCase().trim();
      nameCount[n] = (nameCount[n] ?? 0) + 1;
    }
    final shown = all
        .where((e) => e.service.name.toLowerCase().contains(_query) || e.category.toLowerCase().contains(_query))
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: [
        // My Service: a typed-in service the admin hasn't approved yet isn't in the list.
        if (_pending case final MyService p)
          _ServiceRow(
            key: ValueKey('service-${p.subcategoryId}'),
            leading: const Icon(Icons.hourglass_top_rounded, size: 24),
            name: p.name,
            subtitle: 'Waiting for approval',
            selected: _picked == p.subcategoryId,
            onTap: () => _pick(p.subcategoryId),
          ),
        for (final e in shown)
          _ServiceRow(
            key: ValueKey('service-${e.service.id}'),
            leading: ServiceIcon(
              serviceName: e.service.name,
              size: 24,
              color: _picked == e.service.id ? AppColors.primary : AppColors.textSecondary,
            ),
            name: e.service.name,
            subtitle: (nameCount[e.service.name.toLowerCase().trim()] ?? 0) > 1 ? e.category : null,
            selected: _picked == e.service.id,
            onTap: () => _pick(e.service.id),
          ),
        if (shown.isEmpty && _query.isNotEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(8, 20, 8, 8),
            child: Text('No matching services. Add yours under “Other” below.',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
        _ServiceRow(
          key: const ValueKey('service-other'),
          leading: const Icon(Icons.more_horiz, size: 24),
          name: 'Other',
          selected: _other,
          onTap: _pickOther,
        ),
        if (_other)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: TextField(
              key: const ValueKey('other-service-name'),
              controller: _otherCtrl,
              autofocus: true,
              maxLength: kCustomServiceMaxLength,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                hintText: 'Name your service',
                prefixIcon: Icon(Icons.edit_outlined, color: AppColors.textMuted),
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
      ],
    );
  }
}

/// One service in the list: picked shows green with a tick.
class _ServiceRow extends StatelessWidget {
  const _ServiceRow({
    super.key,
    required this.leading,
    required this.name,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final Widget leading;
  final String name;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.primary : AppColors.textPrimary;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? AppColors.primary.withValues(alpha: 0.08) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
            child: Row(
              children: [
                IconTheme(
                  data: IconThemeData(color: selected ? AppColors.primary : AppColors.textSecondary),
                  child: leading,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: TextStyle(fontWeight: FontWeight.w500, fontSize: 15, color: color)),
                      if (subtitle != null)
                        Text(subtitle!, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
                if (selected) const Icon(Icons.check_circle, color: AppColors.primary, size: 22),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
