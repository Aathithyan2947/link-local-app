import 'dart:async';

import 'package:flutter/widgets.dart';

/// Calls [onRefresh] every [every] while [child]'s screen is what the member is looking at (the
/// app on screen, and no other screen of ours over it), and at once when they come back to the
/// app. For things that change by themselves: a chat, the chat list, the bell.
class RefreshWhileVisible extends StatefulWidget {
  const RefreshWhileVisible({super.key, required this.every, required this.onRefresh, this.onReturn, required this.child});
  final Duration every;
  final VoidCallback onRefresh;

  /// Instead of [onRefresh] when they come back to the app.
  final VoidCallback? onReturn;
  final Widget child;

  @override
  State<RefreshWhileVisible> createState() => _RefreshWhileVisibleState();
}

class _RefreshWhileVisibleState extends State<RefreshWhileVisible> with WidgetsBindingObserver {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(widget.every, (_) {
      if (_visible) widget.onRefresh();
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _visible) (widget.onReturn ?? widget.onRefresh)();
  }

  bool get _visible {
    if (!mounted) return false;
    // Still on screen while merely inactive (a system prompt or banner over it); not when hidden.
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == AppLifecycleState.paused || life == AppLifecycleState.hidden || life == AppLifecycleState.detached) {
      return false;
    }
    return ModalRoute.of(context)?.isCurrent != false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
