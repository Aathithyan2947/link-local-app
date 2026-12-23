import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_scope.dart';
import '../../../core/network/api_exception.dart';
import 'chat_thread.dart';
import 'messages_repository.dart';

enum SendState { sending, sent, failed }

/// A message on its way out. [clientId] is its own for good, so however often it's tried it
/// arrives once.
class OutgoingMessage {
  const OutgoingMessage({
    required this.clientId,
    required this.content,
    required this.createdAt,
    this.messageType,
    this.entityType,
    this.entityId,
    this.state = SendState.sending,
    this.messageId,
    this.error,
  });
  final String clientId;
  final String content;
  final DateTime createdAt;
  final String? messageType;
  final String? entityType;
  final int? entityId;
  final SendState state;

  /// The server's id for it, once sent.
  final int? messageId;

  /// Why it wasn't sent.
  final Object? error;

  OutgoingMessage copyWith({required SendState state, int? messageId, Object? error}) => OutgoingMessage(
        clientId: clientId,
        content: content,
        createdAt: createdAt,
        messageType: messageType,
        entityType: entityType,
        entityId: entityId,
        state: state,
        messageId: messageId,
        error: error,
      );
}

final _random = Random.secure();

/// A new message's own id (see [OutgoingMessage.clientId]).
String newClientId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_random.nextInt(1 << 32).toRadixString(36).padLeft(7, '0')}';

/// What the member wrote to one person that isn't in the chat yet: being sent, or not sent. They
/// go one at a time, in the order written, and carry on when the chat is closed.
final outboxProvider = NotifierProvider.family<ChatOutbox, List<OutgoingMessage>, int>(ChatOutbox.new);

class ChatOutbox extends Notifier<List<OutgoingMessage>> {
  ChatOutbox(this.otherId);
  final int otherId;

  /// Grows when the account changes: what was being sent for the last one is let go.
  int _round = 0;
  bool _working = false;

  @override
  List<OutgoingMessage> build() {
    ref.bindToAccount();
    _round++;
    _working = false;
    return const [];
  }

  void send(String content, {String? messageType, String? entityType, int? entityId}) {
    state = [
      ...state,
      OutgoingMessage(
        clientId: newClientId(),
        content: content,
        createdAt: DateTime.now(),
        messageType: messageType,
        entityType: entityType,
        entityId: entityId,
      ),
    ];
    unawaited(_work());
  }

  /// Tries everything that wasn't sent again, in order.
  void retry() {
    state = [for (final m in state) m.state == SendState.failed ? m.copyWith(state: SendState.sending) : m];
    unawaited(_work());
  }

  void discard(String clientId) => state = [
        for (final m in state)
          if (m.clientId != clientId || m.state != SendState.failed) m,
      ];

  void _set(String clientId, OutgoingMessage Function(OutgoingMessage) change) =>
      state = [for (final m in state) m.clientId == clientId ? change(m) : m];

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    final round = _round;
    bool over() => !ref.mounted || round != _round;
    while (true) {
      final next = state.where((m) => m.state == SendState.sending).firstOrNull;
      if (next == null) break;
      try {
        final id = await ref.read(messagesRepositoryProvider).send(
              receiverId: otherId,
              content: next.content,
              messageType: next.messageType,
              entityType: next.entityType,
              entityId: next.entityId,
              clientId: next.clientId,
            );
        if (over()) return;
        _set(next.clientId, (m) => m.copyWith(state: SendState.sent, messageId: id));
        ref.invalidate(conversationsProvider);
        unawaited(_handOver());
      } catch (e) {
        if (over()) return;
        final failure = ApiException.from(e);
        if (failure.network != null) {
          // No connection: the ones behind it would only wait to fail the same way.
          state = [
            for (final m in state)
              m.state == SendState.sending ? m.copyWith(state: SendState.failed, error: e) : m,
          ];
        } else {
          _set(next.clientId, (m) => m.copyWith(state: SendState.failed, error: e));
          // Blocked while the chat was open: it says so in place of the message box.
          if (failure.statusCode == 403) unawaited(_thread.refresh());
        }
      }
    }
    _working = false;
  }

  ChatThreadNotifier get _thread => ref.read(threadProvider(otherId).notifier);

  /// Once the chat has the sent ones, they're shown from there.
  Future<void> _handOver() async {
    final round = _round;
    await _thread.refresh();
    if (!ref.mounted || round != _round) return;
    final there = {...?ref.read(threadProvider(otherId)).value?.messages.map((m) => m.id)};
    if (state.any((m) => there.contains(m.messageId))) {
      state = [
        for (final m in state)
          if (!there.contains(m.messageId)) m,
      ];
    }
  }
}
