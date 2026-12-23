import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/network/api_exception.dart';
import 'core/network/provider_retry.dart';
import 'core/push/push_notifications.dart';
import 'core/widgets/load_error.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  showFriendlyDioErrors();
  if (kReleaseMode) ErrorWidget.builder = (_) => const CrashedPart();
  // Push notifications (Firebase); the app runs without them if this fails.
  final pushReady = await initPush();
  runApp(ProviderScope(
    retry: retryProvider,
    observers: [ReloadWhenBack()],
    overrides: [pushReadyProvider.overrideWithValue(pushReady)],
    child: const LinkLocalApp(),
  ));
}
