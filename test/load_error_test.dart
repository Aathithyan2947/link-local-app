import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/network/provider_retry.dart';
import 'package:link_local/core/widgets/load_error.dart';

/// What the server answers when it refuses.
DioException _status(int status, [Object? body]) {
  final req = RequestOptions(path: '/x');
  return DioException(
    requestOptions: req,
    response: Response(requestOptions: req, statusCode: status, data: body),
    type: DioExceptionType.badResponse,
  );
}

Map<String, dynamic> _said(String message, [Object? details]) =>
    {'success': false, 'message': message, 'details': ?details};

Future<void> _show(WidgetTester tester, Object error, {VoidCallback? onRetry, bool showBack = false}) =>
    tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: LoadError(error: error, what: 'this event', onRetry: onRetry ?? () {}, showBack: showBack)),
    ));

void main() {
  group('errorText', () {
    test("the server's own words come through", () {
      expect(errorText(_status(400, _said('This event is full'))), 'This event is full');
      expect(errorText(_status(400, _said('Check this', {'content': ['Your message is required.']}))),
          'Your message is required.');
      expect(errorText(_status(404, _said('This event is no longer available')), fallback: 'Could not open'),
          'This event is no longer available');
    });

    test('nothing technical ever does', () {
      final technical = [
        const FormatException('Unexpected character (at line 1)'),
        TypeError(),
        StateError('Bad state: No element'),
        _status(500, _said("Invalid `prisma.user.findMany()` invocation")),
        _status(502, _said('Payment gateway error: BAD_REQUEST_ERROR')),
        _status(500, '<html>Internal Server Error</html>'),
        _status(400, 'not json'),
      ];
      for (final e in technical) {
        expect(errorText(e), isIn([ApiException.somethingWrong, ApiException.serverFault]), reason: '$e');
        expect(errorText(e, fallback: 'Could not join. Please try again.'), 'Could not join. Please try again.');
      }
    });
  });

  group('LoadError', () {
    testWidgets('names what failed and offers Try again', (tester) async {
      var tries = 0;
      await _show(tester, _status(500, _said('boom')), onRetry: () => tries++);
      expect(find.text("We couldn't load this event. Please try again."), findsOneWidget);
      await tester.tap(find.text('Try again'));
      expect(tries, 1);
    });

    testWidgets('gone: says so, with nothing to try again', (tester) async {
      await _show(tester, _status(404, _said('This event is no longer available')));
      expect(find.text('This event is no longer available'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('a connection problem keeps its code, on a small line of its own', (tester) async {
      await _show(tester, DioException.connectionTimeout(timeout: Duration.zero, requestOptions: RequestOptions(path: '/x')));
      expect(find.text("We can't reach Link Local right now. Please try again in a minute."), findsOneWidget);
      expect(find.text('Code N2T'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets('a page without its own header still has a way back', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) =>
                        Scaffold(body: LoadError(error: _status(404, _said('Gone')), what: 'this event', showBack: true)))),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    });
  });

  group("the app's automatic retry", () {
    testWidgets('something gone says so at once; a fault on the server gets three quick tries', (tester) async {
      Future<int> triesFor(Object error) async {
        var tries = 0;
        final provider = FutureProvider<int>((ref) async {
          tries++;
          throw error;
        });
        await tester.pumpWidget(ProviderScope(
          key: UniqueKey(),
          retry: retryProvider,
          child: MaterialApp(
            home: Consumer(
              builder: (_, ref, _) => ref.watch(provider).when(
                    data: (_) => const SizedBox(),
                    loading: () => const Text('loading'),
                    error: (e, _) => Text(errorText(e)),
                  ),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 10));
        if (error is DioException && error.response!.statusCode! < 500) {
          expect(find.text('loading'), findsNothing, reason: 'it used to spin for ~40 s');
        }
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        return tries;
      }

      expect(await triesFor(_status(404, _said('Gone'))), 1);
      expect(await triesFor(_status(403, _said('Not yours'))), 1);
      expect(await triesFor(_status(500, _said('x'))), 4);
    });
  });
}
