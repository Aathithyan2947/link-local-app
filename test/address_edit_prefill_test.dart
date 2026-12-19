import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/auth/auth_scope.dart';
import 'package:link_local/core/location/location_models.dart';
import 'package:link_local/core/location/location_providers.dart';
import 'package:link_local/core/location/location_service.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/address/data/address_models.dart';
import 'package:link_local/features/address/data/address_repository.dart';
import 'package:link_local/features/address/presentation/address_capture_screen.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/reference/reference_models.dart';
import 'package:link_local/features/reference/reference_repository.dart';

const _thane = City(id: 1, name: 'Thane', state: 'Maharashtra');

class _Asha extends AuthController {
  @override
  AuthState build() => const AuthState(
        status: AuthStatus.authenticated,
        user: AppUser(id: 5, userType: 'resident', name: 'Asha', hasAddress: true, cityId: 1),
      );
  @override
  Future<void> refreshUser() async {}
}

class _SignedIn extends AuthScope {
  @override
  int? build() => 5;
}

/// Asha's saved address, as /addresses/me answers; records what the form saves.
class _Addresses implements AddressRepository {
  final saved = <Map<String, Object?>>[];

  @override
  Future<SavedAddress?> getMySavedAddress() async => SavedAddress.fromJson({
        'flatWing': 'B-1203',
        'apartment': 'Lake Vista',
        'lane1': 'Pokhran Road 2',
        'lane2': '',
        'latitude': 19.2183,
        'longitude': 72.9781,
        'area': {'cityId': 1, 'areaName': 'Vasant Vihar', 'suburb': 'Thane West', 'pincode': '400610'},
      });

  @override
  Future<List<CityAddressField>> getCityAddressFields(int cityId) async => const [
        CityAddressField(fieldKey: 'flat_wing', label: 'Flat No. / Wing / House / Plot', isRequired: true),
        CityAddressField(fieldKey: 'building', label: 'Building / Apartment name', isRequired: false),
        CityAddressField(fieldKey: 'lane1', label: 'Lane 1', isRequired: false),
        CityAddressField(fieldKey: 'area', label: 'Area', isRequired: true),
        CityAddressField(fieldKey: 'pincode', label: 'Pincode', isRequired: true),
      ];

  @override
  Future<void> createAddress({
    required int cityId,
    required String fullAddress,
    String? areaName,
    String? pincode,
    String? apartment,
    String? flatWing,
    String? suburb,
    String? lane1,
    String? lane2,
    double? latitude,
    double? longitude,
    double? accuracyM,
    String? locationSource,
    String? googlePlaceId,
  }) async =>
      saved.add({'flatWing': flatWing, 'apartment': apartment, 'areaName': areaName, 'latitude': latitude});

  @override
  Future<AddressProofInfo> getMyAddressProof() async =>
      const AddressProofInfo(hasAddress: true, addressId: 42, status: 'none');

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

class _NoLocation implements LocationService {
  @override
  Future<LocationPermissionOutcome> ensurePermission() async => LocationPermissionOutcome.denied;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<_Addresses> _openEditor(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1800, 4600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final addresses = _Addresses();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authScopeProvider.overrideWith(_SignedIn.new),
      authControllerProvider.overrideWith(_Asha.new),
      addressRepositoryProvider.overrideWithValue(addresses),
      citiesProvider.overrideWith((ref) async => const [_thane]),
      myProfileProvider.overrideWith((ref) async => ProfileDetail.fromJson({
            'id': 67,
            'name': 'Asha',
            'address': {
              'fullAddress': 'B-1203, Lake Vista, Vasant Vihar',
              'area': {
                'city': {'id': 1},
              },
            },
          })),
      locationServiceProvider.overrideWithValue(_NoLocation()),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const AddressCaptureScreen(editing: true))),
            child: const Text('Change address'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Change address'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Next'));
  await tester.pumpAndSettle();
  return addresses;
}

void main() {
  testWidgets('editing starts from the saved address, every field filled in', (tester) async {
    await _openEditor(tester);
    expect(find.text('Confirm your Address'), findsOneWidget);
    expect(find.text('B-1203'), findsOneWidget);
    expect(find.text('Lake Vista'), findsOneWidget);
    expect(find.text('Pokhran Road 2'), findsOneWidget);
    expect(find.text('Vasant Vihar'), findsOneWidget);
    expect(find.text('400610'), findsOneWidget);
  });

  testWidgets('Clear all empties the form for a new address', (tester) async {
    await _openEditor(tester);
    await tester.tap(find.text('Clear all'));
    await tester.pump();
    expect(find.text('B-1203'), findsNothing);
    expect(find.text('Vasant Vihar'), findsNothing);
    expect(find.text('400610'), findsNothing);
  });

  testWidgets('saving with no changes keeps the address (no new proof asked)', (tester) async {
    final addresses = await _openEditor(tester);
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(addresses.saved, isEmpty);
    expect(find.text('No changes to your address'), findsOneWidget);
    expect(find.text('Change address'), findsOneWidget, reason: 'back where they came from');
  });

  testWidgets('a corrected field saves the address, keeping the rest and the pin', (tester) async {
    final addresses = await _openEditor(tester);
    final flat = find.byWidgetPredicate((w) => w is TextField && w.controller?.text == 'B-1203');
    await tester.enterText(flat, 'B-1204');
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(addresses.saved.single,
        {'flatWing': 'B-1204', 'apartment': 'Lake Vista', 'areaName': 'Vasant Vihar', 'latitude': 19.2183});
  });

  test('the saved address maps onto the form fields', () {
    final a = SavedAddress.fromJson({
      'flatWing': ' A-1 ',
      'apartment': null,
      'latitude': '19.1',
      'longitude': 72.9,
      'area': {
        'areaName': 'Kolshet',
        'pincode': '400607',
        'city': {'id': 3},
      },
    });
    expect(a.cityId, 3);
    expect(a.values['flat_wing'], 'A-1');
    expect(a.values['building'], '');
    expect(a.values['area'], 'Kolshet');
    expect(a.values['pincode'], '400607');
    expect(a.latitude, 19.1);
  });
}
