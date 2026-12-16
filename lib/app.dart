import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/push/push_host.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';

class LinkLocalApp extends ConsumerWidget {
  const LinkLocalApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      routerConfig: router,
      // Push notifications: registers this phone once signed in, opens tapped notifications.
      builder: (context, child) => PushHost(child: child ?? const SizedBox.shrink()),
    );
  }
}
