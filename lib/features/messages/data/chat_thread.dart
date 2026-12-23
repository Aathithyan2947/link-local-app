import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_scope.dart';
import 'message_models.dart';
import 'messages_repository.dart';

/// How many messages a chat loads at a time.
const chatPageSize = 30;

/// The chat with one person: its newest messages, then older ones as they're scrolled to
/// ([ChatThreadNotifier.loadOlder]) and new ones as they come ([ChatThreadNotifier.refresh]).
/// Kept for the session, so a chat opened again shows at once and then catches up.
final threadProvider =
    AsyncNotifierProvider.family<ChatThreadNotifier, ChatThread, int>(ChatThreadNotifier.new);

class ChatThreadNotifier extends AsyncNotifier<ChatThread> {
  ChatThreadNotifier(this.otherId);
  final int otherId;

  /// Grows each time the chat starts over (another account, "Try again"), so the answer to an
  /// older request is dropped instead of mixed in.
  int _round = 0;
  Future<void>? _refreshing;
  bool _askAgain = false;
  Future<void>? _older;

  @override
  Future<ChatThread> build() {
    ref.bindToAccount();
    _round++;
    _refreshing = null;
    _older = null;
    _askAgain = false;
    return ref.watch(messagesRepositoryProvider).thread(otherId, limit: chatPageSize);
  }

  Future<ChatThread> _load({int? before, int? after}) =>
      ref.read(messagesRepositoryProvider).thread(otherId, before: before, after: after, limit: chatPageSize);

  bool _over(int round) => !ref.mounted || round != _round;

  /// Brings in what's new, keeping what's here; reading it marks it read. With [newestPage] the
  /// newest page is loaded again instead of only what follows the last message, so a shared post
  /// removed meanwhile, or a long absence, shows right: for opening the chat and coming back to
  /// the app. Never fails: the messages stay, and the next refresh tries again.
  Future<void> refresh({bool newestPage = false}) {
    // Being loaded already, or it couldn't be (the screen offers "Try again").
    if (state.isLoading || !state.hasValue) return Future.value();
    if (_refreshing case final running?) {
      // What that one asked for may be older than what made us ask.
      _askAgain = true;
      return running;
    }
    final round = _round;
    return _refreshing = _refresh(round, newestPage).whenComplete(() {
      if (round == _round) _refreshing = null;
    });
  }

  Future<void> _refresh(int round, bool newestPage) async {
    try {
      do {
        _askAgain = false;
        final here = state.requireValue.messages;
        // The last few are asked for again: a message can be saved a moment after one with a
        // higher id, and would otherwise be missed for good.
        final after = here.length > 3 ? here[here.length - 4].id : 0;
        var page = await _load(after: newestPage ? null : after);
        if (_over(round)) return;
        var newest = newestPage;
        if (!newest && page.hasMore) {
          // More than a page has come: start from the end instead.
          page = await _load();
          if (_over(round)) return;
          newest = true;
        }
        final merged = state.requireValue.withPage(page, newest: newest);
        if (merged != null) state = AsyncData(merged);
      } while (_askAgain);
    } catch (_) {
      // Kept as it was.
    }
  }

  /// Loads the messages before the first one here. Throws when it can't.
  Future<void> loadOlder() {
    if (_older case final running?) return running;
    final here = state.value;
    if (here == null || !here.hasMore || here.messages.isEmpty) return Future.value();
    final round = _round;
    return _older = _loadOlder(round, here.messages.first.id).whenComplete(() {
      if (round == _round) _older = null;
    });
  }

  Future<void> _loadOlder(int round, int first) async {
    final page = await _load(before: first);
    if (_over(round)) return;
    final now = state.requireValue;
    // The chat started again from a later message meanwhile: these don't join up with it.
    if (now.messages.firstOrNull?.id != first) return;
    state = AsyncData(now.copyWith(
      messages: [...page.messages.where((m) => m.id < first), ...now.messages],
      hasMore: page.hasMore,
    ));
  }
}
