import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../firebase_options.dart';
import '../network/dio_client.dart';
import '../network/network_failure.dart';

/// Push notifications through Firebase Cloud Messaging. The backend sends one for every in-app
/// notification (respecting the member's notification settings); the app registers this phone
/// once someone is signed in and unregisters it on log out. Without Firebase (widget tests, a
/// failed start) everything here quietly does nothing.

/// Whether Firebase started; set by [initPush] in main().
final pushReadyProvider = Provider<bool>((ref) => false);

const _channel = AndroidNotificationChannel(
  'linklocal_default',
  'LinkLocal',
  description: 'Messages, orders, payments and community updates',
  importance: Importance.high,
);

final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();

/// Taps on notifications shown while the app was open (their payload is the message data).
final StreamController<Map<String, dynamic>> localNotificationTaps = StreamController.broadcast();

/// The system shows background notifications itself; nothing to do here, but FCM needs a handler.
@pragma('vm:entry-point')
Future<void> _onBackgroundMessage(RemoteMessage message) async {}

/// Starts Firebase and the notification channel. Never throws: without push the app works as before.
Future<bool> initPush() async {
  try {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    FirebaseMessaging.onBackgroundMessage(_onBackgroundMessage);
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_linklocal'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (r) {
        final payload = r.payload;
        if (payload != null && payload.isNotEmpty) {
          localNotificationTaps.add((jsonDecode(payload) as Map).cast<String, dynamic>());
        }
      },
    );
    await _local
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_channel);
    // iOS shows a notification that arrives while the app is open; Android needs it shown by hand.
    await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(alert: true, badge: true, sound: true);
    return true;
  } catch (e) {
    debugPrint('Push notifications unavailable: $e');
    return false;
  }
}

/// Takes the messages from [userId] off the phone's notifications: they're being read. The
/// backend tags them `message-<sender>`, so one chat is one notification (Android; an iPhone
/// groups them, and gets no pushes yet).
Future<void> clearChatNotification(int userId) async {
  if (!Platform.isAndroid) return;
  await _local.cancel(id: 0, tag: 'message-$userId');
}

/// Android: shows a notification that arrived while the app is open (iOS does it itself).
Future<void> showForegroundNotification(RemoteMessage message) async {
  final n = message.notification;
  if (n == null || !Platform.isAndroid) return;
  // Under the same tag and id as the system uses, so a chat stays one notification.
  final tag = n.android?.tag;
  await _local.show(
    id: tag == null ? message.hashCode : 0,
    title: n.title,
    body: n.body,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.high,
        priority: Priority.high,
        icon: 'ic_stat_linklocal',
        tag: tag,
        color: const Color(0xFF0E7C4F),
      ),
    ),
    payload: jsonEncode(message.data),
  );
}

/// This phone's Firebase token, registered with the backend for the signed-in account.
class PushRegistrar {
  PushRegistrar(this._dio, this._ready);
  final Dio _dio;
  final bool _ready;
  String? _token;
  StreamSubscription<String>? _refresh;

  /// Asks permission (first time only), then registers this phone. Returns false when the person
  /// said no or the phone can't get a token (e.g. iOS without push set up).
  Future<bool> register() async {
    if (!_ready) return false;
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return false;
      if (Platform.isIOS && await messaging.getAPNSToken() == null) return false;
      // Registration tokens, which the backend sends to. (firebase_messaging 17 deprecates them for
      // installation-id registration, which is opt-in and turns the token API off.)
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token == null) return false;
      await _send(token);
      // ignore: deprecated_member_use
      _refresh ??= messaging.onTokenRefresh.listen((t) => _send(t).ignore());
      return true;
    } catch (e) {
      debugPrint('Push registration failed: $e');
      return false;
    }
  }

  Future<void> _send(String token) async {
    _token = token;
    await _dio.post('/devices',
        data: {'token': token, 'platform': Platform.isIOS ? 'ios' : 'android'}, options: NoReply.resend.options);
  }

  /// Before signing out: this phone stops getting the account's notifications. Best effort.
  Future<void> unregister() async {
    final token = _token;
    await _refresh?.cancel();
    _refresh = null;
    _token = null;
    if (!_ready || token == null) return;
    try {
      await _dio.post('/devices/unregister', data: {'token': token}).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Offline: the backend drops the token once Firebase reports it unused.
    }
  }
}

final pushRegistrarProvider = Provider<PushRegistrar>(
  (ref) => PushRegistrar(ref.watch(dioProvider), ref.watch(pushReadyProvider)),
);
