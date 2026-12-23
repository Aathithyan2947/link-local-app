import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/push_guard.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/load_error.dart';
import '../../home/presentation/widgets/home_widgets.dart';
import '../data/group_detail_models.dart';
import '../discovery_repository.dart';
import '../group_lists_refresh.dart';
import 'service_provider_detail_screen.dart';
import 'user_profile_screen.dart';

/// People waiting to join a group, for its admin: a name opens their profile; Approve lets them
/// in and Decline turns them down (giving back what they paid). Either way they're told.
class GroupRequestsScreen extends ConsumerStatefulWidget {
  const GroupRequestsScreen({super.key, required this.groupId});
  final int groupId;

  @override
  ConsumerState<GroupRequestsScreen> createState() => _GroupRequestsScreenState();
}

class _GroupRequestsScreenState extends ConsumerState<GroupRequestsScreen> {
  /// Being answered right now.
  final _busy = <int>{};

  Future<void> _answer(GroupJoinRequest r, {required bool approve}) async {
    if (_busy.contains(r.userId)) return;
    if (!approve) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Decline ${r.name}?'),
          content: Text(r.hasPaid
              ? "They'll be told, and the money they paid will be refunded."
              : "They'll be told. They can ask to join again."),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Decline', style: TextStyle(color: AppColors.error)),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _busy.add(r.userId));
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    try {
      await ref.read(discoveryRepositoryProvider).answerGroupRequest(widget.groupId, r.userId, approve: approve);
      say(approve ? '${r.name} is now a member' : 'Request declined');
    } catch (e) {
      say(errorText(e));
    }
    if (!mounted) return;
    // The list, the group's member count and its number of requests.
    ref
      ..invalidate(groupRequestsProvider(widget.groupId))
      ..invalidateGroupLists(groupId: widget.groupId);
    try {
      await ref.read(groupRequestsProvider(widget.groupId).future);
    } catch (_) {
      // The list shows it.
    }
    if (mounted) setState(() => _busy.remove(r.userId));
  }

  void _openProfile(GroupJoinRequest r) {
    final id = r.profileId;
    if (id == null) return;
    context.pushPage(MaterialPageRoute(
      builder: (_) => r.isServiceProvider ? ServiceProviderDetailScreen(id: id) : UserProfileScreen(id: id),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(groupRequestsProvider(widget.groupId));
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Requests to join')),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
        error: (e, _) => LoadError(
          error: e,
          what: 'the requests',
          onRetry: () => ref.invalidate(groupRequestsProvider(widget.groupId)),
        ),
        data: (requests) => RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () => ref.refresh(groupRequestsProvider(widget.groupId).future),
          child: requests.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(32),
                  children: const [
                    SizedBox(height: 80),
                    Icon(Icons.how_to_reg_outlined, size: 48, color: AppColors.textMuted),
                    SizedBox(height: 14),
                    Text('No one is waiting to join.',
                        textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSecondary)),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: requests.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _RequestCard(
                    request: requests[i],
                    busy: _busy.contains(requests[i].userId),
                    onOpen: () => _openProfile(requests[i]),
                    onApprove: () => _answer(requests[i], approve: true),
                    onDecline: () => _answer(requests[i], approve: false),
                  ),
                ),
        ),
      ),
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.busy,
    required this.onOpen,
    required this.onApprove,
    required this.onDecline,
  });
  final GroupJoinRequest request;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onApprove;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final r = request;
    final notes = [if (r.isVerified) 'Verified member', if (r.hasPaid) 'Paid'].join('  •  ');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: onOpen,
            child: Row(
              children: [
                Avatar(name: r.name, photoUrl: r.photoUrl, radius: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: AppColors.ink)),
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(notes, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      ],
                    ],
                  ),
                ),
                if (r.profileId != null) const Icon(Icons.chevron_right, color: AppColors.textMuted),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: busy ? null : onApprove,
                  style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(42)),
                  child: busy
                      ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Approve'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : onDecline,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.error,
                    side: const BorderSide(color: AppColors.error),
                    minimumSize: const Size.fromHeight(42),
                  ),
                  child: const Text('Decline'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
