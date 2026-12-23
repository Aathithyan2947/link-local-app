import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/network/network_failure.dart';
import '../../../core/auth/auth_scope.dart';
import 'message_models.dart';

export 'chat_thread.dart' show threadProvider;

class MessagesRepository {
  MessagesRepository(this._dio);
  final Dio _dio;

  Future<List<Conversation>> conversations() async {
    final res = await _dio.get('/messages');
    return (res.data['data'] as List).map((e) => Conversation.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// The newest [limit] messages with someone, those [before] one, or those [after] one. All but
  /// [before] mark the chat read.
  Future<ChatThread> thread(int otherUserId, {int? before, int? after, int? limit}) async {
    final res = await _dio.get('/messages/$otherUserId',
        queryParameters: {'before': ?before, 'after': ?after, 'limit': ?limit});
    return ChatThread.fromJson(res.data['data'] as Map<String, dynamic>);
  }

  /// Sends a message and returns its id. With its own [clientId] it can be sent again when no
  /// reply came: the server keeps the first.
  Future<int> send({
    required int receiverId,
    required String content,
    required String clientId,
    String? messageType,
    String? entityType,
    int? entityId,
  }) async {
    final res = await _dio.post('/messages', data: {
      'receiverId': receiverId,
      'content': content,
      'messageType': ?messageType,
      'entityType': ?entityType,
      'entityId': ?entityId,
      'clientId': clientId,
    }, options: NoReply.resend.options);
    return (res.data['data']['id'] as num).toInt();
  }

  Future<int> unreadCount() async {
    final res = await _dio.get('/messages/unread-count');
    return (res.data['data']['count'] as num?)?.toInt() ?? 0;
  }
}

final messagesRepositoryProvider =
    Provider<MessagesRepository>((ref) => MessagesRepository(ref.watch(dioProvider)));

/// The current user's conversation list.
final conversationsProvider =
    FutureProvider<List<Conversation>>((ref) {
  ref.bindToAccount();
  return ref.watch(messagesRepositoryProvider).conversations();
});

/// The user whose chat is on screen right now (null when none), so a push for a message from
/// them updates that chat instead of popping up over it.
final openChatUserId = ValueNotifier<int?>(null);

/// Total unread message count (for the badge).
final unreadCountProvider = FutureProvider<int>((ref) {
  ref.bindToAccount();
  return ref.watch(messagesRepositoryProvider).unreadCount();
});
