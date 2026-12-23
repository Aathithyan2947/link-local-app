// Screens on a dropped connection (2026-12-22). Riverpod's own ten tries kept a spinner up for
// ~40 s before "No internet connection" could show; now it shows once the network client has given
// up, and whatever failed loads by itself when the connection is back.

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/network/provider_retry.dart';

/// The connection and what was asked over it. A failure takes [wait], as the real client's tries do.
class _Net {
  bool up = true;
  Object? error;
  final asked = <String>[];
  static const wait = Duration(seconds: 4);

  Future<String> get(String what) async {
    asked.add(what);
    if (error != null) throw error!;
    if (up) return '$what loaded';
    await Future<void>.delayed(wait);
    throw DioException.connectionError(
        requestOptions: RequestOptions(path: '/$what'), reason: '', error: const SocketException('Failed host lookup'));
  }
}

final _net = Provider<_Net>((_) => throw UnimplementedError());
final _feed = FutureProvider<String>((ref) => ref.watch(_net).get('feed'));
final _event = FutureProvider.autoDispose<String>((ref) => ref.watch(_net).get('event'));

class _Show extends ConsumerWidget {
  const _Show(this.provider);
  final ProviderBase<AsyncValue<String>> provider;
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(provider).when(
        data: Text.new,
        error: (e, _) => Text(ApiException.from(e).message),
        loading: () => const Text('spinner'),
      );
}

Future<void> _open(WidgetTester tester, _Net net, List<Widget> children) => tester.pumpWidget(ProviderScope(
      retry: retryProvider,
      observers: [ReloadWhenBack()],
      overrides: [_net.overrideWithValue(net)],
      child: MaterialApp(home: Scaffold(body: Column(children: children))),
    ));

const _message = "We can't reach Link Local right now. Please try again in a minute. (N2D)";

void main() {
  testWidgets('the message shows as soon as the client gives up, stays, and goes when the connection is back',
      (tester) async {
    final net = _Net()..up = false;
    await _open(tester, net, [_Show(_feed)]);
    expect(find.text('spinner'), findsOneWidget);
    await tester.pump(_Net.wait);
    await tester.pump();
    expect(find.text(_message), findsOneWidget);
    expect(net.asked, hasLength(1));

    // Asked again every 10 s, with the message up all along.
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(_message), findsOneWidget);
    }
    expect(net.asked.length, inInclusiveRange(2, 3));

    net.up = true;
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('feed loaded'), findsOneWidget);

    // Then it's left alone.
    final asked = net.asked.length;
    await tester.pump(const Duration(minutes: 5));
    expect(net.asked, hasLength(asked));
  });

  testWidgets('what a closed screen had asked for is dropped', (tester) async {
    final net = _Net()..up = false;
    await _open(tester, net, [_Show(_event)]);
    await tester.pump(_Net.wait);
    await tester.pump();
    expect(find.text(_message), findsOneWidget);
    await _open(tester, net, const [Text('elsewhere')]);
    await tester.pump(const Duration(minutes: 5));
    expect(net.asked, ['event']);
  });

  testWidgets('nothing is asked for while the app is in the background', (tester) async {
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
    final net = _Net()..up = false;
    await _open(tester, net, [_Show(_feed)]);
    await tester.pump(_Net.wait);
    await tester.pump();
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump(const Duration(minutes: 5));
    expect(net.asked, hasLength(1));
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    net.up = true;
    await tester.pump(const Duration(seconds: 11));
    await tester.pump();
    expect(find.text('feed loaded'), findsOneWidget);
  });

  test("other errors keep Riverpod's own retry", () {
    expect(retryProvider(0, ApiException('Internal server error', statusCode: 500)), const Duration(milliseconds: 200));
    expect(retryProvider(10, ApiException('Internal server error', statusCode: 500)), isNull);
    expect(retryProvider(0, StateError('a bug')), isNull);
  });
}
