import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/messages/data/chat_outbox.dart';
import 'package:link_local/features/messages/data/message_models.dart';
import 'package:link_local/features/messages/data/messages_repository.dart';
import 'package:link_local/features/messages/presentation/chat_screen.dart';
import 'package:link_local/features/notifications/data/notifications_repository.dart' as bell;

const _me = 5, _ravi = 9;

class _Me extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.authenticated, user: AppUser(id: _me, userType: 'resident'));
}

/// The server's side of my chat with Ravi: pages like the real one, and keeps the first of two
/// messages with the same client id.
class _Server implements MessagesRepository {
  final messages = <Map<String, dynamic>>[];
  final byClientId = <String, int>{};
  final asked = <String>[];
  int sends = 0;

  /// The next sends fail with this; each waits for [hold] first.
  Object? failWith;
  Completer<void>? hold;

  /// The message is saved, but its reply is lost.
  bool loseReply = false;
  Object? olderFailsWith;

  int add(int from, String text) {
    messages.add({
      'id': messages.length + 1,
      'senderId': from,
      'receiverId': from == _me ? _ravi : _me,
      'content': text,
      'createdAt': DateTime.utc(2026, 12, 19, 10, messages.length % 60).toIso8601String(),
    });
    return messages.length;
  }

  @override
  Future<ChatThread> thread(int otherUserId, {int? before, int? after, int? limit}) async {
    asked.add(before != null ? 'before $before' : (after != null ? 'after $after' : 'newest'));
    if (before != null && olderFailsWith != null) throw olderFailsWith!;
    final found = [
      for (final m in messages)
        if ((before == null || (m['id'] as int) < before) && (after == null || (m['id'] as int) > after)) m,
    ];
    final more = found.length > limit!;
    return ChatThread.fromJson({
      'other': {
        'id': _ravi,
        'profile': {'name': 'Ravi'},
      },
      'messages': !more ? found : (after != null ? found.sublist(0, limit) : found.sublist(found.length - limit)),
      'hasMore': more,
    });
  }

  @override
  Future<int> send({
    required int receiverId,
    required String content,
    required String clientId,
    String? messageType,
    String? entityType,
    int? entityId,
  }) async {
    sends++;
    final waiting = hold;
    if (waiting != null) await waiting.future;
    if (failWith != null) throw failWith!;
    final id = byClientId[clientId] ??= add(_me, content);
    if (loseReply) throw _noConnection;
    return id;
  }

  @override
  Future<List<Conversation>> conversations() async => const [];
  @override
  Future<int> unreadCount() async => 0;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

final _noConnection =
    DioException.connectionTimeout(timeout: Duration.zero, requestOptions: RequestOptions(path: '/messages'));

int _bellLoads = 0;

Future<ProviderContainer> _open(WidgetTester tester, _Server server) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_Me.new),
      messagesRepositoryProvider.overrideWithValue(server),
      bell.unreadCountProvider.overrideWith((ref) async => ++_bellLoads),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Consumer(
          builder: (context, ref, _) => Column(children: [
            Text('bell ${ref.watch(bell.unreadCountProvider).value}'),
            TextButton(
              onPressed: () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => const ChatScreen(otherUserId: _ravi, otherName: 'Ravi'))),
              child: const Text('open'),
            ),
          ]),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  final container = ProviderScope.containerOf(tester.element(find.text('open')));
  await _openChat(tester);
  return container;
}

Future<void> _openChat(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(ChatScreen))).pop();
  await tester.pumpAndSettle();
}

Future<void> _write(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.tap(find.byIcon(Icons.send_rounded));
  await tester.pump();
}

double _y(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

void main() {
  group('sending', () {
    testWidgets('a message shows at once as Sending, then Sent, once', (tester) async {
      final server = _Server()..add(_ravi, 'hello');
      await _open(tester, server);
      server.hold = Completer();
      await _write(tester, 'hi Ravi');
      expect(find.text('hi Ravi'), findsOneWidget, reason: 'before the server has answered');
      expect(find.text('Sending…'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);

      server.hold!.complete();
      await tester.pumpAndSettle();
      expect(find.text('hi Ravi'), findsOneWidget);
      expect(find.text('Sent'), findsOneWidget);
      expect(find.text('Sending…'), findsNothing);
      await _close(tester);
    });

    testWidgets('several in a row go one at a time, in order, without waiting for me', (tester) async {
      final server = _Server();
      await _open(tester, server);
      server.hold = Completer();
      for (final text in ['one', 'two', 'three']) {
        await _write(tester, text);
      }
      expect(server.sends, 1, reason: 'one at a time');
      expect(find.text('Sending…'), findsNWidgets(3));
      expect(_y(tester, 'one'), lessThan(_y(tester, 'two')));
      server.hold!.complete();
      await tester.pumpAndSettle();
      expect([for (final m in server.messages) m['content']], ['one', 'two', 'three']);
      expect(find.text('Sent'), findsOneWidget, reason: 'only under the newest');
      expect(_y(tester, 'two'), lessThan(_y(tester, 'three')));
      await _close(tester);
    });

    testWidgets('not sent: it stays, says why, and a tap sends it', (tester) async {
      final server = _Server()..failWith = _noConnection;
      await _open(tester, server);
      await _write(tester, 'are you there?');
      await tester.pumpAndSettle();
      expect(find.text('are you there?'), findsOneWidget);
      expect(find.text('Not sent. Tap to retry'), findsOneWidget);
      expect(find.textContaining("We can't reach Link Local right now."), findsOneWidget);

      server.failWith = null;
      await tester.tap(find.text('Not sent. Tap to retry'));
      await tester.pumpAndSettle();
      expect(find.text('Not sent. Tap to retry'), findsNothing);
      expect(find.text('Sent'), findsOneWidget);
      expect(server.messages, hasLength(1));
      await _close(tester);
    });

    testWidgets('a lost reply: trying again never sends it twice', (tester) async {
      final server = _Server()..loseReply = true;
      await _open(tester, server);
      await _write(tester, 'just once');
      await tester.pumpAndSettle();
      expect(find.text('Not sent. Tap to retry'), findsOneWidget);
      server.loseReply = false;
      await tester.tap(find.text('Not sent. Tap to retry'));
      await tester.pumpAndSettle();
      expect(server.messages, hasLength(1));
      expect(find.text('just once'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('without a connection the ones behind it fail too, instead of each waiting', (tester) async {
      final server = _Server()..hold = Completer();
      await _open(tester, server);
      await _write(tester, 'one');
      await _write(tester, 'two');
      server
        ..failWith = _noConnection
        ..hold!.complete();
      await tester.pumpAndSettle();
      expect(server.sends, 1);
      expect(find.text('Not sent. Tap to retry'), findsNWidgets(2));
      server.failWith = null;
      await tester.tap(find.text('Not sent. Tap to retry').first);
      await tester.pumpAndSettle();
      expect([for (final m in server.messages) m['content']], ['one', 'two'], reason: 'still in order');
      await _close(tester);
    });

    testWidgets('one that was not sent can be deleted', (tester) async {
      final server = _Server()..failWith = _noConnection;
      await _open(tester, server);
      await _write(tester, 'oops');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('oops'), findsNothing);
      expect(server.messages, isEmpty);
      await _close(tester);
    });

    testWidgets('one too long is kept to shorten, not sent', (tester) async {
      final server = _Server();
      await _open(tester, server);
      await _write(tester, 'x' * 4001);
      expect(find.text('Your message is too long. Keep it under 4,000 characters.'), findsOneWidget);
      expect(server.sends, 0);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, hasLength(4001));
      await _write(tester, 'x' * 4000);
      await tester.pumpAndSettle();
      expect(server.messages, hasLength(1));
      await _close(tester);
    });

    testWidgets('closing the chat does not stop it, and it is there on return', (tester) async {
      final server = _Server();
      final container = await _open(tester, server);
      server.hold = Completer();
      await _write(tester, 'on its way');
      await _close(tester);
      server.hold!.complete();
      await tester.pumpAndSettle();
      expect(server.messages, hasLength(1));
      expect(container.read(outboxProvider(_ravi)), isEmpty, reason: 'handed over to the chat');
      await _openChat(tester);
      expect(find.text('on its way'), findsOneWidget);
      await _close(tester);
    });
  });

  group('reading', () {
    testWidgets('a long chat loads its newest page, and older ones as you scroll up', (tester) async {
      final server = _Server();
      for (var i = 1; i <= 100; i++) {
        server.add(i.isEven ? _me : _ravi, 'message $i');
      }
      final container = await _open(tester, server);
      int here() => container.read(threadProvider(_ravi)).requireValue.messages.length;
      expect(here(), 30);
      expect(server.asked.where((a) => a.startsWith('before')), isEmpty, reason: 'only what is on screen');
      final list = find.byType(ListView);
      for (var i = 0; i < 60 && find.text('message 1').evaluate().isEmpty; i++) {
        await tester.drag(list, const Offset(0, 500));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('message 1'), findsOneWidget);
      expect(here(), 100);
      expect(server.asked.where((a) => a.startsWith('before')), ['before 71', 'before 41', 'before 11'],
          reason: 'each page once');
      final messages = container.read(threadProvider(_ravi)).requireValue.messages;
      expect([for (final m in messages) m.id], [for (var i = 1; i <= 100; i++) i]);
      await tester.pumpAndSettle();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await _close(tester);
    });

    testWidgets('older ones that fail to load say so and can be tried again', (tester) async {
      final server = _Server()..olderFailsWith = _noConnection;
      for (var i = 1; i <= 40; i++) {
        server.add(_ravi, 'message $i');
      }
      await _open(tester, server);
      for (var i = 0; i < 12; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, 500));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text("We couldn't load older messages. Try again"), findsOneWidget);
      expect(server.asked.where((a) => a.startsWith('before')), hasLength(1), reason: 'not over and over');
      server.olderFailsWith = null;
      await tester.tap(find.text("We couldn't load older messages. Try again"));
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(ListView), const Offset(0, 500));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('message 1'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('an open chat asks only for what is new', (tester) async {
      final server = _Server();
      for (var i = 1; i <= 50; i++) {
        server.add(_ravi, 'message $i');
      }
      await _open(tester, server);
      server.asked.clear();
      await tester.pump(chatRefreshEvery + const Duration(milliseconds: 50));
      expect(server.asked, ['after 47'], reason: 'the last few again, in case one was saved late');
      await _close(tester);
    });

    testWidgets('one saved a moment after a later one is still picked up', (tester) async {
      final server = _Server();
      for (var i = 1; i <= 10; i++) {
        server.add(_ravi, 'message $i');
      }
      final late = server.messages.removeAt(8); // 9 isn't there yet; 10 is
      await _open(tester, server);
      expect(find.text('message 9'), findsNothing);
      server.messages.insert(8, late);
      await tester.pump(chatRefreshEvery + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(_y(tester, 'message 8'), lessThan(_y(tester, 'message 9')));
      expect(_y(tester, 'message 9'), lessThan(_y(tester, 'message 10')));
      await _close(tester);
    });

    testWidgets('after more than a page came while away, no gap is hidden', (tester) async {
      final server = _Server();
      for (var i = 1; i <= 5; i++) {
        server.add(_ravi, 'message $i');
      }
      final container = await _open(tester, server);
      await _close(tester);
      for (var i = 6; i <= 80; i++) {
        server.add(_ravi, 'message $i');
      }
      await _openChat(tester);
      final thread = container.read(threadProvider(_ravi)).requireValue;
      expect([for (final m in thread.messages) m.id], [for (var i = 51; i <= 80; i++) i]);
      expect(thread.hasMore, isTrue, reason: 'the ones in between load on scrolling up');
      expect(find.text('message 80'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('reading refreshes the bell; checking and finding nothing does not', (tester) async {
      _bellLoads = 0;
      final server = _Server()..add(_ravi, 'hello');
      await _open(tester, server);
      expect(_bellLoads, 2, reason: 'Home, then after the chat was read');
      await tester.pump(chatRefreshEvery * 3);
      await _write(tester, 'hi');
      await _close(tester);
      expect(_bellLoads, 2, reason: 'nothing new was read');
      await _openChat(tester);
      server.add(_ravi, 'you there?');
      await tester.pump(chatRefreshEvery + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      await _close(tester);
      expect(_bellLoads, greaterThan(2), reason: 'Home shows it when it is back on screen');
    });
  });
}
