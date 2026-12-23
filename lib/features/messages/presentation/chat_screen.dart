import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/push/push_notifications.dart' show clearChatNotification;
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/load_error.dart';
import '../../../core/widgets/refresh_while_visible.dart';
import '../../auth/application/auth_controller.dart';
import '../../discovery/data/block_overrides.dart';
import '../../discovery/presentation/block_action.dart';
import '../../notifications/data/notifications_repository.dart' as bell;
import '../data/chat_outbox.dart';
import '../data/chat_thread.dart';
import '../data/message_models.dart';
import '../../../core/navigation/push_guard.dart';
import '../../feed/data/post_models.dart' show postTypeLabel;
import '../../feed/presentation/post_detail_screen.dart';
import '../../discovery/presentation/event_detail_screen.dart';
import '../../discovery/presentation/widgets/discover_cards.dart' show NetworkThumb;
import '../../home/presentation/widgets/home_widgets.dart';
import '../data/messages_repository.dart';

/// How often an open chat looks for new messages. Pushes refresh it at once where they work;
/// this covers iOS (no push yet) and missed pushes.
const chatRefreshEvery = Duration(seconds: 3);

/// The longest message the server takes.
const chatMessageMax = 4000;

/// One-to-one chat — the "Private Message" frame. Supports a starter message
/// (e.g. an enquiry from a listing) via [starter].
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.otherUserId,
    required this.otherName,
    this.otherPhoto,
    this.messageType,
    this.entityType,
    this.entityId,
  });
  final int otherUserId;
  final String otherName;
  final String? otherPhoto;
  final String? messageType; // 'enquiry' for the first message
  final String? entityType;
  final int? entityId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _loadingOlder = false;
  Object? _olderError;
  bool _tooLong = false;
  int? _previousOpenChat;

  ChatThreadNotifier get _thread => ref.read(threadProvider(widget.otherUserId).notifier);
  ChatOutbox get _outbox => ref.read(outboxProvider(widget.otherUserId).notifier);

  @override
  void initState() {
    super.initState();
    _previousOpenChat = openChatUserId.value;
    openChatUserId.value = widget.otherUserId;
    clearChatNotification(widget.otherUserId).ignore();
    // The chat is kept for the session: show what's there at once and load the latest, so a chat
    // reopened after new messages arrived shows them (they used to appear only after a send).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _thread.refresh(newestPage: true);
    });
    // Loading the chat marks it read on the server, along with its notifications, so the counts
    // (the chat list, the bell, the profile's Messages) are refreshed when it's here and when
    // something new from them came, however the chat was opened. Nothing new costs nothing more.
    ref.listenManual<AsyncValue<ChatThread>>(threadProvider(widget.otherUserId), (prev, next) {
      if (!next.hasValue || next.isLoading) return;
      final before = prev?.value;
      if (before != null && _lastFromThem(before) == _lastFromThem(next.requireValue)) return;
      Future.microtask(() {
        if (!mounted) return;
        ref
          ..invalidate(conversationsProvider)
          ..invalidate(unreadCountProvider)
          ..invalidate(bell.notificationsProvider)
          ..invalidate(bell.unreadCountProvider);
        clearChatNotification(widget.otherUserId).ignore();
      });
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    if (openChatUserId.value == widget.otherUserId) openChatUserId.value = _previousOpenChat;
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  int? _lastFromThem(ChatThread t) => t.messages.where((m) => m.senderId == t.otherId).lastOrNull?.id;

  void _send() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    if (text.length > chatMessageMax) {
      setState(() => _tooLong = true);
      return;
    }
    _input.clear();
    _outbox.send(text, messageType: widget.messageType, entityType: widget.entityType, entityId: widget.entityId);
    // Back to the newest message, where the one just written is.
    if (_scroll.hasClients) {
      unawaited(_scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut));
    }
  }

  Future<void> _loadOlder() async {
    if (_loadingOlder || !mounted) return;
    setState(() {
      _loadingOlder = true;
      _olderError = null;
    });
    try {
      await _thread.loadOlder();
    } catch (e) {
      _olderError = e;
    }
    if (mounted) setState(() => _loadingOlder = false);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(threadProvider(widget.otherUserId));
    final thread = async.value;
    final messages = thread?.messages ?? const <ChatMessage>[];
    // Sent ones wait here until the chat has them.
    final there = {for (final m in messages) m.id};
    final outgoing = [
      for (final m in ref.watch(outboxProvider(widget.otherUserId)))
        if (!there.contains(m.messageId)) m,
    ];
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            Avatar(name: widget.otherName, photoUrl: widget.otherPhoto, radius: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Text(widget.otherName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
      body: RefreshWhileVisible(
        every: chatRefreshEvery,
        onRefresh: () => _thread.refresh(),
        onReturn: () => _thread.refresh(newestPage: true),
        child: Column(
          children: [
            Expanded(
              // A refresh that fails keeps the messages on screen.
              child: thread == null && outgoing.isEmpty
                  ? async.hasError && !async.isLoading
                      ? LoadError(
                          error: async.error!,
                          what: 'this chat',
                          onRetry: () => ref.invalidate(threadProvider(widget.otherUserId)))
                      : const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : messages.isEmpty && outgoing.isEmpty
                      ? const Center(child: Text('Say hello 👋', style: TextStyle(color: AppColors.textMuted)))
                      : _list(messages, outgoing, hasMore: thread?.hasMore ?? false),
            ),
            switch (thread) {
              final ChatThread t when _blockedByMe(t) || t.blockedByThem =>
                _BlockedBar(thread: t, name: widget.otherName, byMe: _blockedByMe(t)),
              _ => _composer(),
            },
          ],
        ),
      ),
    );
  }

  /// Newest at the bottom, where the chat opens and stays as messages arrive (a reversed list
  /// keeps its place from the bottom while you read older ones). Reaching the top loads more.
  Widget _list(List<ChatMessage> messages, List<OutgoingMessage> outgoing, {required bool hasMore}) {
    final meId = ref.watch(authControllerProvider).user?.id;
    final count = outgoing.length + messages.length;
    // Why it wasn't sent is said once, under the last one.
    final lastFailed = outgoing.where((m) => m.state == SendState.failed).lastOrNull;
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.all(16),
      itemCount: count + (hasMore ? 1 : 0),
      itemBuilder: (_, i) {
        if (i == count) {
          // Built only once it's nearly on screen.
          if (_olderError == null) WidgetsBinding.instance.addPostFrameCallback((_) => _loadOlder());
          return _OlderMessages(error: _olderError, onRetry: _loadOlder);
        }
        if (i < outgoing.length) {
          final m = outgoing[outgoing.length - 1 - i];
          return _Bubble(
            message: ChatMessage(id: 0, senderId: meId ?? 0, content: m.content, createdAt: m.createdAt),
            mine: true,
            state: m.state == SendState.sent && i > 0 ? null : m.state,
            why: identical(m, lastFailed)
                ? errorText(m.error!)
                : null,
            onRetry: _outbox.retry,
            onDelete: () => _outbox.discard(m.clientId),
          );
        }
        final m = messages[messages.length - 1 - (i - outgoing.length)];
        final mine = m.senderId == meId;
        return _Bubble(message: m, mine: mine, state: mine && i == 0 ? SendState.sent : null);
      },
    );
  }

  /// This session's block / unblock wins over the (possibly older) thread from the server.
  bool _blockedByMe(ChatThread t) => isBlockedNow(ref, t.otherId, fromServer: t.blockedByMe);

  Widget _composer() => SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Here, not in a snack bar: that would cover the message box.
              if (_tooLong)
                const Text('Your message is too long. Keep it under 4,000 characters.',
                    style: TextStyle(color: AppColors.error, fontSize: 12.5)),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      minLines: 1,
                      maxLines: 4,
                      onChanged: (_) {
                        if (_tooLong) setState(() => _tooLong = false);
                      },
                      decoration: const InputDecoration(hintText: 'Message…', isDense: true, border: InputBorder.none),
                    ),
                  ),
                  IconButton(onPressed: _send, icon: const Icon(Icons.send_rounded, color: AppColors.primary)),
                ],
              ),
            ],
          ),
        ),
      );
}

/// One message. Mine also say how sending went ([state]): the newest one "Sent", and any that
/// is on its way or didn't make it.
class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.mine, this.state, this.why, this.onRetry, this.onDelete});
  final ChatMessage message;
  final bool mine;
  final SendState? state;

  /// Why it wasn't sent.
  final String? why;
  final VoidCallback? onRetry;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final failed = state == SendState.failed;
    final bubble = Container(
      margin: EdgeInsets.only(bottom: state == null ? 8 : 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
      decoration: BoxDecoration(
        color: mine ? AppColors.primary : AppColors.surface,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(14),
          topRight: const Radius.circular(14),
          bottomLeft: Radius.circular(mine ? 14 : 2),
          bottomRight: Radius.circular(mine ? 2 : 14),
        ),
        border: mine ? null : Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A shared post or event: the sender's note (if they wrote one) over a preview that
          // opens it.
          if (m.content != m.sharePlaceholder)
            Text(m.content, style: TextStyle(color: mine ? Colors.white : AppColors.textPrimary, fontSize: 14)),
          if (m.isSharedPost) ...[
            if (m.content != m.sharePlaceholder) const SizedBox(height: 8),
            SharedPostBubble(postId: m.entityId!, post: m.post),
          ],
          if (m.isSharedEvent) ...[
            if (m.content != m.sharePlaceholder) const SizedBox(height: 8),
            SharedEventBubble(eventId: m.entityId!, event: m.event),
          ],
          if (m.createdAt != null) ...[
            const SizedBox(height: 2),
            Text(DateFormat('h:mm a').format(m.createdAt!),
                style: TextStyle(color: mine ? Colors.white70 : AppColors.textMuted, fontSize: 10)),
          ],
        ],
      ),
    );
    if (state == null) return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: bubble);
    return Align(
      alignment: Alignment.centerRight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Opacity(
            opacity: state == SendState.sent ? 1 : 0.6,
            child: failed ? GestureDetector(onTap: onRetry, child: bubble) : bubble,
          ),
          if (why case final why?)
            Container(
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.72),
              padding: const EdgeInsets.only(top: 4, right: 6),
              child: Text(why,
                  textAlign: TextAlign.right, style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary)),
            ),
          if (failed)
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                _link('Not sent. Tap to retry', AppColors.error, onRetry),
                _link('Delete', AppColors.textSecondary, onDelete),
              ],
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 3, right: 2, bottom: 8),
              child: Text(state == SendState.sending ? 'Sending…' : 'Sent',
                  style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
            ),
        ],
      ),
    );
  }

  Widget _link(String text, Color color, VoidCallback? onTap) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: color,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        child: Text(text),
      );
}

/// Above the oldest message here while the ones before it load, or when they couldn't.
class _OlderMessages extends StatelessWidget {
  const _OlderMessages({required this.error, required this.onRetry});
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Center(
          child: error == null
              ? const SizedBox(
                  height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary))
              : TextButton(
                  onPressed: onRetry,
                  child: const Text("We couldn't load older messages. Try again", style: TextStyle(fontSize: 12.5))),
        ),
      );
}

/// Takes the composer's place when either side has blocked the other. The member who blocked
/// can unblock here; the blocked side only learns they can't reply.
class _BlockedBar extends ConsumerStatefulWidget {
  const _BlockedBar({required this.thread, required this.name, required this.byMe});
  final ChatThread thread;
  final String name;
  final bool byMe;

  @override
  ConsumerState<_BlockedBar> createState() => _BlockedBarState();
}

class _BlockedBarState extends ConsumerState<_BlockedBar> {
  Future<void> _unblock() =>
      setBlocked(context, userId: widget.thread.otherId, name: widget.name, block: false);

  @override
  Widget build(BuildContext context) {
    final byMe = widget.byMe;
    return SafeArea(
      top: false,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: Row(
          children: [
            const Icon(Icons.block, size: 18, color: AppColors.textMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                byMe ? 'You blocked ${widget.name}.' : "You can't reply to this conversation.",
                style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              ),
            ),
            if (byMe)
              TextButton(
                onPressed: _unblock,
                child: const Text('Unblock', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
          ],
        ),
      ),
    );
  }
}

/// A post shared into the chat: author, type, a few lines and the photo. Tapping opens the post
/// (likes and comments there). A post the author has since removed says so instead.
class SharedPostBubble extends StatelessWidget {
  const SharedPostBubble({super.key, required this.postId, required this.post});
  final int postId;
  final SharedPostPreview? post;

  @override
  Widget build(BuildContext context) {
    final p = post;
    if (p == null || !p.isActive) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: const Text('This post is no longer available',
            style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: AppColors.textMuted)),
      );
    }
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.pushPage(MaterialPageRoute(builder: (_) => PostDetailScreen(id: postId))),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (p.photoUrl != null)
                NetworkThumb(
                  photoUrl: p.photoUrl,
                  fallbackIcon: Icons.image_outlined,
                  width: double.infinity,
                  height: 130,
                  radius: BorderRadius.zero,
                ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Avatar(name: p.authorName, photoUrl: p.authorPhoto, radius: 12),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(p.authorName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: AppColors.ink)),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppColors.primarySurface,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(postTypeLabel(p.postType),
                              style: const TextStyle(fontSize: 10, color: AppColors.primary, fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                    if (p.text.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(p.text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, color: AppColors.textPrimary)),
                    ],
                    const SizedBox(height: 6),
                    const Text('View post',
                        style: TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An event shared into the chat (BUG-100): title, when, where and host. Tapping opens the
/// event, where they can join. One the host has removed says so instead.
class SharedEventBubble extends StatelessWidget {
  const SharedEventBubble({super.key, required this.eventId, required this.event});
  final int eventId;
  final SharedEventPreview? event;

  @override
  Widget build(BuildContext context) {
    final e = event;
    if (e == null || !e.isActive) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: const Text('This event is no longer available',
            style: TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: AppColors.textMuted)),
      );
    }
    final d = e.date;
    final t = e.startTime;
    final when = [
      if (d != null) DateFormat('EEE, d MMM').format(d),
      // A wall-clock time stored on 1970-01-01 UTC: format its UTC hour/minute as-is.
      if (t != null) DateFormat('h:mm a').format(DateTime(2000, 1, 1, t.toUtc().hour, t.toUtc().minute)),
    ].join(' · ');
    final where = e.mode == 'online' ? 'Online' : (e.location ?? '');
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.pushPage(MaterialPageRoute(builder: (_) => EventDetailScreen(id: eventId))),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (e.photoUrl != null)
                NetworkThumb(
                  photoUrl: e.photoUrl,
                  fallbackIcon: Icons.event_outlined,
                  width: double.infinity,
                  height: 110,
                  radius: BorderRadius.zero,
                ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AppColors.ink)),
                    if (when.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(when, style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    ],
                    if (where.isNotEmpty)
                      Text(where,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    const SizedBox(height: 2),
                    Text('By: ${e.hostName}', style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    const SizedBox(height: 6),
                    const Text('View event',
                        style: TextStyle(fontSize: 12, color: AppColors.primary, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
