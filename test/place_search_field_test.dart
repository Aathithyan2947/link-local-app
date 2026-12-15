import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/features/address/data/address_models.dart';
import 'package:link_local/features/address/data/address_repository.dart';
import 'package:link_local/features/address/presentation/widgets/place_search_field.dart';

class _FakeAddressRepo implements AddressRepository {
  int? cityAsked;
  bool? venueAsked;
  int searches = 0;
  List<PlaceSuggestion> suggestions = const [
    PlaceSuggestion(placeId: 'P1', primaryText: 'Hiranandani Meadows', secondaryText: 'Thane'),
  ];

  /// Google couldn't resolve the picked place.
  bool detailsFail = false;

  @override
  Future<List<PlaceSuggestion>> autocomplete(String q,
      {required String sessionToken, int? cityId, bool venue = false}) async {
    searches++;
    cityAsked = cityId;
    venueAsked = venue;
    return suggestions;
  }

  @override
  Future<PlaceAddress?> placeDetails(String placeId, {String? sessionToken}) async => detailsFail
      ? null
      : PlaceAddress.fromJson(
          {'latitude': 19.23, 'longitude': 72.97, 'googlePlaceId': placeId, 'isPrecise': true, 'isNamed': true});

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late _FakeAddressRepo repo;
  late TextEditingController ctrl;
  late List<PickedPlace?> reported;

  Future<void> pump(WidgetTester tester, {int? cityId = 1, double above = 0, bool initiallyPinned = false}) async {
    repo = _FakeAddressRepo();
    ctrl = TextEditingController();
    reported = [];
    await tester.pumpWidget(ProviderScope(
      overrides: [addressRepositoryProvider.overrideWithValue(repo), dioProvider.overrideWithValue(Dio())],
      child: MaterialApp(
        home: Scaffold(
          body: ListView(children: [
            SizedBox(height: above),
            PlaceSearchField(controller: ctrl, cityId: cityId, onChanged: reported.add, initiallyPinned: initiallyPinned),
            const SizedBox(height: 600), // the rest of the form
          ]),
        ),
      ),
    ));
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextFormField), text);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  testWidgets('suggests places in the host city, picking fills text and position', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextFormField), 'Hiran');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(repo.cityAsked, 1);
    expect(repo.venueAsked, isTrue, reason: "an event's place, not fenced to the city (BUG-122)");
    expect(find.text('Use "Hiran" as typed'), findsOneWidget);

    await tester.tap(find.text('Hiranandani Meadows'));
    await tester.pumpAndSettle();
    expect(ctrl.text, 'Hiranandani Meadows, Thane');
    expect(reported.last?.latitude, 19.23);
    expect(reported.last?.googlePlaceId, 'P1');
    expect(find.text('Hiranandani Meadows'), findsNothing, reason: 'list closes after picking');
  });

  testWidgets('editing after a pick drops the stale position', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextFormField), 'Hiran');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hiranandani Meadows'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'Hiranandani Meadows, Tower B terrace');
    await tester.pump();
    expect(reported.last, isNull);
  });

  testWidgets('"use as typed" keeps the text with no position', (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextFormField), 'Clubhouse hall');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use "Clubhouse hall" as typed'));
    await tester.pumpAndSettle();
    expect(ctrl.text, 'Clubhouse hall');
    expect(reported.last, isNull);
  });

  testWidgets('BUG-122: searches even before the host\'s city is known', (tester) async {
    await pump(tester, cityId: null);
    await tester.enterText(find.byType(TextFormField), 'Vasai');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(repo.searches, 1);
    expect(repo.cityAsked, isNull);
    expect(find.text('Hiranandani Meadows'), findsOneWidget);
  });

  group('BUG-122: says whether the place is on the map', () {
    testWidgets('a picked place: "Pinned on the map"', (tester) async {
      await pump(tester);
      await search(tester, 'Hiran');
      await tester.tap(find.text('Hiranandani Meadows'));
      await tester.pumpAndSettle();
      expect(find.text('Pinned on the map'), findsOneWidget);
      expect(find.byKey(const ValueKey('place-pinned')), findsOneWidget);
    });

    testWidgets("a pick Google can't place: kept as typed, and it says so", (tester) async {
      await pump(tester);
      repo.detailsFail = true;
      await search(tester, 'Hiran');
      await tester.tap(find.text('Hiranandani Meadows'));
      await tester.pumpAndSettle();
      expect(ctrl.text, 'Hiranandani Meadows, Thane');
      expect(reported.last, isNull);
      expect(find.text("Couldn't find this place on the map. It's saved as typed."), findsOneWidget);
      expect(find.byKey(const ValueKey('place-pinned')), findsNothing);
    });

    testWidgets('"use as typed": "Saved as typed, without a map pin"', (tester) async {
      await pump(tester);
      await search(tester, 'Clubhouse hall');
      await tester.tap(find.text('Use "Clubhouse hall" as typed'));
      await tester.pumpAndSettle();
      expect(find.text('Saved as typed, without a map pin'), findsOneWidget);
    });

    testWidgets('typing again clears the note', (tester) async {
      await pump(tester);
      await search(tester, 'Hiran');
      await tester.tap(find.text('Hiranandani Meadows'));
      await tester.pumpAndSettle();
      await search(tester, 'Hiranandani Meadows, Tower B');
      expect(find.text('Pinned on the map'), findsNothing);
    });

    testWidgets('an event being edited with a position starts as pinned', (tester) async {
      await pump(tester, initiallyPinned: true);
      expect(find.text('Pinned on the map'), findsOneWidget);
    });
  });

  testWidgets('BUG-122: mid-form, the suggestions scroll up above the keyboard, field still in view', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await pump(tester, above: 500);
    repo.suggestions = [
      for (var i = 1; i <= 5; i++) PlaceSuggestion(placeId: 'V$i', primaryText: 'Vasai $i', secondaryText: 'Palghar'),
    ];
    await tester.showKeyboard(find.byType(TextFormField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 336 * 3); // the keyboard is up
    await tester.pumpAndSettle();
    await search(tester, 'Vasai');

    const visibleBottom = 844 - 336.0;
    final lastRow = tester.getRect(find.text('Use "Vasai" as typed'));
    expect(lastRow.bottom, lessThanOrEqualTo(visibleBottom), reason: 'the whole list is above the keyboard');
    expect(tester.getRect(find.text('Vasai 1')).top, greaterThan(0));
    expect(tester.getRect(find.byType(TextFormField)).top, greaterThanOrEqualTo(0), reason: 'the field stays in view');
  });
}
