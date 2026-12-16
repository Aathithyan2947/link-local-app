import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/push/push_notifications.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Push notifications (Firebase); the app runs without them if this fails.
  final pushReady = await initPush();
  runApp(ProviderScope(
    overrides: [pushReadyProvider.overrideWithValue(pushReady)],
    child: const LinkLocalApp(),
  ));
}
