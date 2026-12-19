import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/auth/auth_scope.dart';

const _storage = FlutterSecureStorage();

/// Keyed per account, like the proof reminder: one member dismissing it mustn't hide it for
/// the next account on the device.
String _key(int userId) => 'll_offer_services_card_dismissed_$userId';

/// Whether the member closed Home's "Ready to offer your services?" card (shown to residents
/// who answered "Maybe later" at sign-up). Once closed it stays closed; Profile still has
/// "Offer your services". Reads `true` while logged out.
final offerServicesCardDismissedProvider = FutureProvider<bool>((ref) async {
  final userId = ref.watch(authScopeProvider);
  if (userId == null) return true;
  return (await _storage.read(key: _key(userId))) == '1';
});

Future<void> dismissOfferServicesCard(WidgetRef ref) async {
  final userId = ref.read(authScopeProvider);
  if (userId == null) return;
  await _storage.write(key: _key(userId), value: '1');
  ref.invalidate(offerServicesCardDismissedProvider);
}
