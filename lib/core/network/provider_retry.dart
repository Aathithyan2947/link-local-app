import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;

import 'api_exception.dart';

bool _isConnectionProblem(Object error) => ApiException.from(error).network != null;

/// Riverpod's automatic retry, except for a connection problem: the network client has already
/// tried again itself, and Riverpod shows a spinner through its own ten tries (~40 s and up), so
/// "No internet connection" would only show after that. [ReloadWhenBack] picks those up instead.
/// A clear answer (gone, not allowed) isn't asked for again either; a fault on the server gets
/// three quick tries.
Duration? retryProvider(int retryCount, Object error) {
  final e = ApiException.from(error);
  if (e.network != null) return null;
  final status = e.statusCode;
  if (status != null && status < 500) return null;
  return ProviderContainer.defaultRetry(retryCount, error, maxRetries: 3);
}

/// Loads whatever failed for lack of a connection again every [every] while the app is on
/// screen, until it works. The message stays up meanwhile, so nothing flickers, and nothing is
/// left failed for the rest of the session because it was asked for at a bad moment.
final class ReloadWhenBack extends ProviderObserver {
  ReloadWhenBack({this.every = const Duration(seconds: 10)});
  final Duration every;

  final _failed = <ProviderBase<Object?>, ProviderContainer>{};
  Timer? _timer;

  @override
  void didUpdateProvider(ProviderObserverContext context, Object? previousValue, Object? newValue) {
    if (newValue is! AsyncValue || newValue.isLoading) return;
    final error = newValue.error;
    if (error != null && _isConnectionProblem(error)) {
      _failed[context.provider] = context.container;
      _timer ??= Timer.periodic(every, (_) => _reload());
    } else {
      _forget(context.provider);
    }
  }

  @override
  void didDisposeProvider(ProviderObserverContext context) => _forget(context.provider);

  void _forget(ProviderBase<Object?> provider) {
    _failed.remove(provider);
    if (_failed.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _reload() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed && life != AppLifecycleState.inactive) return;
    for (final MapEntry(key: provider, value: container) in _failed.entries.toList()) {
      container.invalidate(provider);
    }
  }
}
