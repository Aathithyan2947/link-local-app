import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/application/auth_controller.dart';
import '../../features/messages/data/messages_repository.dart' as messages;
import '../../features/notifications/data/notification_models.dart';
import '../../features/notifications/data/notifications_repository.dart';
import '../../features/notifications/presentation/notification_navigation.dart';
import '../router/app_router.dart';
import 'push_notifications.dart';

/// Sits above the app's navigator and connects it to push notifications:
///  * once someone is signed in (and the home screen is up), asks for permission the first time
///    and registers this phone with the backend;
///  * a notification that arrives while the app is open is shown (Android) and refreshes the
///    inbox and its badge; a message also reloads that chat and the chat list, and makes no
///    banner when that chat is already on screen;
///  * tapping a notification (app open, in the background, or closed) opens the same screen the
///    inbox would, and marks it read.
/// Does nothing when Firebase didn't start (widget tests, a failed start).
class PushHost extends ConsumerStatefulWidget {
  const PushHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<PushHost> createState() => _PushHostState();
}

class _PushHostState extends ConsumerState<PushHost> {
  final _subs = <StreamSubscription<Object?>>[];
  int? _registeredFor;

  @override
  void initState() {
    super.initState();
    if (!ref.read(pushReadyProvider)) return;
    _subs
      ..add(FirebaseMessaging.onMessage.listen(_onForeground))
      ..add(FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data)))
      ..add(localNotificationTaps.stream.listen(_open));
    // Opened from a notification while the app was closed.
    FirebaseMessaging.instance.getInitialMessage().then((m) {
      if (m != null) _open(m.data);
    });
    _registerIfSignedIn();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  bool get _signedIn => ref.read(authControllerProvider).status == AuthStatus.authenticated;

  /// Once per account, after the home screen is up (so the permission prompt isn't the first thing
  /// a new member sees).
  Future<void> _registerIfSignedIn() async {
    final userId = ref.read(authControllerProvider).user?.id;
    if (!_signedIn || userId == null || _registeredFor == userId) return;
    _registeredFor = userId;
    if (!await _waitForHome()) {
      _registeredFor = null;
      return;
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted || ref.read(authControllerProvider).user?.id != userId) return;
    await ref.read(pushRegistrarProvider).register();
  }

  /// Waits until a signed-in member is on the home screen, however long that takes: a new
  /// member signs in at the code step and only reaches Home after the address, referral and
  /// role steps (it used to give up after 15 s, so they were never asked about notifications).
  /// False once they sign out.
  Future<bool> _waitForHome() async {
    final routes = ref.read(routerProvider).routeInformationProvider;
    final done = Completer<bool>();
    void check() {
      if (done.isCompleted) return;
      if (!mounted || !_signedIn) return done.complete(false);
      if (routes.value.uri.path != Routes.home) return;
      // Home is the route, but its navigator may not have built yet.
      if (rootNavigatorKey.currentContext != null) return done.complete(true);
      WidgetsBinding.instance.addPostFrameCallback((_) => check());
    }

    routes.addListener(check);
    check();
    try {
      return await done.future;
    } finally {
      routes.removeListener(check);
    }
  }

  void _refreshInbox() {
    ref.invalidate(notificationsProvider);
    ref.invalidate(unreadCountProvider);
  }

  Future<void> _onForeground(RemoteMessage message) async {
    final data = message.data;
    final sender = data['entityType'] == 'message' ? int.tryParse('${data['entityId'] ?? ''}') : null;
    if (sender != null) {
      ref
        ..invalidate(messages.threadProvider(sender))
        ..invalidate(messages.conversationsProvider)
        ..invalidate(messages.unreadCountProvider);
      // Reading that chat already: it updates in place, so no banner and nothing left unread.
      if (sender == messages.openChatUserId.value) {
        final id = int.tryParse('${data['notificationId'] ?? ''}');
        if (id != null) await ref.read(notificationsRepositoryProvider).markRead(id).catchError((_) {});
        _refreshInbox();
        return;
      }
    }
    _refreshInbox();
    await showForegroundNotification(message);
  }

  Future<void> _open(Map<String, dynamic> data) async {
    final notificationId = int.tryParse('${data['notificationId'] ?? ''}');
    final n = AppNotification(
      id: notificationId ?? 0,
      title: '',
      type: '${data['type'] ?? ''}',
      entityType: data['entityType'] as String?,
      entityId: int.tryParse('${data['entityId'] ?? ''}'),
      isRead: false,
    );
    if (!await _waitForHome()) return;
    if (notificationId != null) {
      ref.read(notificationsRepositoryProvider).markRead(notificationId).ignore();
    }
    _refreshInbox();
    final context = rootNavigatorKey.currentContext;
    if (context == null || !context.mounted || !notificationHasTarget(n)) return;
    await openNotificationTarget(context, ref, n);
  }

  @override
  Widget build(BuildContext context) {
    // A sign-in (or switching accounts) registers this phone for that account.
    if (!ref.read(pushReadyProvider)) return widget.child;
    ref.listen(authControllerProvider, (_, next) {
      if (next.status == AuthStatus.authenticated) {
        _registerIfSignedIn();
      } else {
        _registeredFor = null;
      }
    });
    return widget.child;
  }
}
