import '../../../core/time/server_time.dart';

/// Authenticated user (shape returned by /auth/me and /auth/login).
class AppUser {
  const AppUser({
    required this.id,
    required this.userType,
    this.email,
    this.mobile,
    this.name,
    this.photoUrl,
    this.referralCode,
    this.isVerified = false,
    this.hasAddress = false,
    this.hasServices,
    this.city,
    this.cityId,
    this.offerServicesLaterAt,
  });

  final int id;
  final String userType; // resident | service_provider | business_listing
  final String? email;
  final String? mobile;
  final String? name;
  final String? photoUrl;
  final String? referralCode;
  final bool isVerified;
  final bool hasAddress;

  /// Whether the account has picked any services; null when the server didn't say (an older
  /// backend, or a response without the profile), which must never trigger a redirect.
  final bool? hasServices;
  final String? city;

  /// The member's city: their address's, or the one picked when they skipped the address at
  /// sign-up (then [hasAddress] is false).
  final int? cityId;

  bool get isServiceProvider => userType == 'service_provider';

  /// Sign-up's address step is done: an address, or at least a city.
  bool get hasCity => hasAddress || cityId != null;

  /// When they answered "Maybe later" to offering services at sign-up; kept after they
  /// become a provider.
  final DateTime? offerServicesLaterAt;

  /// A resident who said they might offer services later (Home reminds them).
  bool get mayOfferServicesLater => offerServicesLaterAt != null && !isServiceProvider;

  factory AppUser.fromJson(Map<String, dynamic> json) {
    final profile = json['profile'] as Map<String, dynamic>?;
    final address = profile?['address'] as Map<String, dynamic>?;
    final area = address?['area'] as Map<String, dynamic>?;
    // `city` (top level) is the address's city or, without an address, the one picked at
    // sign-up; older backends only send the address's.
    final city = json['city'] as Map<String, dynamic>? ?? area?['city'] as Map<String, dynamic>?;
    return AppUser(
      id: json['id'] as int,
      userType: json['userType'] as String? ?? 'resident',
      email: json['email'] as String?,
      mobile: json['mobile'] as String?,
      name: profile?['name'] as String?,
      photoUrl: profile?['photoUrl'] as String?,
      referralCode: json['referralCode'] as String?,
      isVerified: json['isVerified'] as bool? ?? false,
      hasAddress: address != null,
      hasServices: switch (profile?['serviceTypeCount']) {
        final num count => count > 0,
        _ => null,
      },
      city: city?['name'] as String?,
      cityId: city?['id'] as int?,
      offerServicesLaterAt: parseServerTime(json['offerServicesLaterAt']),
    );
  }
}

class AuthResult {
  AuthResult({required this.user, required this.accessToken, required this.refreshToken});
  final AppUser user;
  final String accessToken;
  final String refreshToken;

  factory AuthResult.fromJson(Map<String, dynamic> json) {
    return AuthResult(
      user: AppUser.fromJson(json['user'] as Map<String, dynamic>),
      accessToken: json['accessToken'] as String,
      refreshToken: json['refreshToken'] as String,
    );
  }
}
