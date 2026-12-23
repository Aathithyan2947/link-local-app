import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/messages/data/message_models.dart';
import 'package:link_local/features/messages/data/messages_repository.dart';
import 'package:link_local/features/messages/presentation/chat_screen.dart';

class _Me extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.authenticated, user: AppUser(id: 5, userType: 'resident'));
}

/// The server's thread between me (5) and Ravi (9); [arrive] adds a message from Ravi.
class _Server implements MessagesRepository {
  _Server([int count = 1]) {
    for (var i = 1; i <= count; i++) {
      arrive('message $i');
    }
  }
  final messages = <Map<String, dynamic>>[];
  int threadLoads = 0;
  bool down = false;

  void arrive(String text) => messages.add({
        'id': messages.length + 1,
        'senderId': 9,
        'receiverId': 5,
        'content': text,
        'createdAt': DateTime.utc(2026, 12, 19, 10, messages.length).toIso8601String(),
      });

  @override
  Future<ChatThread> thread(int otherUserId, {int? before, int? after, int? limit}) async {
    threadLoads++;
    if (down) throw DioException.connectionTimeout(requestOptions: RequestOptions(path: '/messages'), timeout: Duration.zero);
    return ChatThread.fromJson({
      'other': {
        'id': 9,
        'profile': {'name': 'Ravi'},
      },
      ..._page(before, after, limit ?? messages.length),
    });
  }

  /// As the server pages: the newest ones, those before one, or those after one.
  Map<String, dynamic> _page(int? before, int? after, int limit) {
    final found = [
      for (final m in messages)
        if ((before == null || (m['id'] as int) < before) && (after == null || (m['id'] as int) > after)) m,
    ];
    final hasMore = found.length > limit;
    return {
      'messages': !hasMore ? found : (after != null ? found.sublist(0, limit) : found.sublist(found.length - limit)),
      'hasMore': hasMore,
    };
  }

  @override
  Future<List<Conversation>> conversations() async => const [];
  @override
  Future<int> unreadCount() async => 0;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<void> _pumpApp(WidgetTester tester, _Server server) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_Me.new),
      messagesRepositoryProvider.overrideWithValue(server),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const ChatScreen(otherUserId: 9, otherName: 'Ravi'))),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
}

Future<void> _openChat(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _closeChat(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ChatScreen))).pop();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a chat reopened after new messages arrived shows them', (tester) async {
    final server = _Server()..messages.first['content'] = 'hello';
    await _pumpApp(tester, server);
    await _openChat(tester);
    expect(find.text('hello'), findsOneWidget);
    await _closeChat(tester);

    server
      ..arrive('hi')
      ..arrive('how are you?');
    await _openChat(tester);
    expect(find.text('hi'), findsOneWidget, reason: 'it used to show the copy from the first open');
    expect(find.text('how are you?'), findsOneWidget);
    await _closeChat(tester);
  });

  testWidgets('an open chat picks up new messages by itself', (tester) async {
    final server = _Server();
    await _pumpApp(tester, server);
    await _openChat(tester);
    server.arrive('are you there?');
    await tester.pump(chatRefreshEvery + const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('are you there?'), findsOneWidget);
    await _closeChat(tester);
  });

  testWidgets('losing the connection leaves the messages on screen', (tester) async {
    final server = _Server();
    await _pumpApp(tester, server);
    await _openChat(tester);
    server.down = true;
    final loads = server.threadLoads;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('message 1'), findsOneWidget);
    }
    expect(server.threadLoads, greaterThan(loads + 1));
    server
      ..down = false
      ..arrive('back again');
    await tester.pump(chatRefreshEvery * 2);
    await tester.pumpAndSettle();
    expect(find.text('back again'), findsOneWidget);
    await _closeChat(tester);
  });

  testWidgets('it stops checking once the chat is closed', (tester) async {
    final server = _Server();
    await _pumpApp(tester, server);
    await _openChat(tester);
    await _closeChat(tester);
    final loads = server.threadLoads;
    await tester.pump(chatRefreshEvery * 3);
    expect(server.threadLoads, loads);
  });

  testWidgets('a long chat opens at the newest message', (tester) async {
    final server = _Server(60);
    await _pumpApp(tester, server);
    await _openChat(tester);
    expect(find.text('message 60'), findsOneWidget, reason: 'the newest is on screen');
    expect(find.text('message 1'), findsNothing, reason: 'the oldest is scrolled away');
    await _closeChat(tester);
  });

  testWidgets('the open chat is known while it is on screen (pushes for it make no banner)', (tester) async {
    await _pumpApp(tester, _Server());
    expect(openChatUserId.value, isNull);
    await _openChat(tester);
    expect(openChatUserId.value, 9);
    await _closeChat(tester);
    expect(openChatUserId.value, isNull);
  });
}
