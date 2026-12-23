import '../../../core/auth/auth_scope.dart';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_exception.dart';
import '../../../core/network/dio_client.dart';
import '../../../core/network/network_failure.dart';
import 'profile_completion.dart';
import 'profile_models.dart';

class ProfileRepository {
  ProfileRepository(this._dio);
  final Dio _dio;

  Future<T> _wrap<T>(Future<Response> Function() call, T Function(dynamic data) map) async {
    try {
      final res = await call();
      return map(res.data is Map ? res.data['data'] : res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<ProfileDetail> getMyProfile() =>
      _wrap(() => _dio.get('/profiles/me'), (d) => ProfileDetail.fromJson(d as Map<String, dynamic>));

  /// "Complete your profile": the percentage and its checklist, worked out fresh.
  Future<ProfileCompletion> completion() => _wrap(
      () => _dio.get('/profiles/me/completion'), (d) => ProfileCompletion.fromJson(d as Map<String, dynamic>));

  Future<void> updateBasic(Map<String, dynamic> data) =>
      _wrap(() => _dio.patch('/profiles/me', data: data), (_) {});

  Future<void> uploadPhoto(Uint8List bytes, String filename) => _wrap(
        () => _dio.post('/profiles/me/photo',
            data: FormData.fromMap({'photo': MultipartFile.fromBytes(bytes, filename: filename)}),
            options: NoReply.tryAgain.options),
        (_) {},
      );

  /// Emails a 6-digit code to [email] before it can go on the account. Returns the code itself
  /// only on test servers.
  Future<String?> requestEmailCode(String email) => _wrap(
      () => _dio.post('/profiles/me/email/code', data: {'email': email}, options: NoReply.tryAgain.options),
      (d) => d is Map ? d['devOtp'] as String? : null);

  /// Sets the account's email with the [code] sent to it, or removes it (`null`).
  Future<void> updateEmail(String? email, {String? code}) =>
      _wrap(() => _dio.patch('/profiles/me/email', data: {'email': email, 'code': ?code}), (_) {});

  /// mediaType: photo | video
  Future<void> addMedia(Uint8List bytes, String filename, String mediaType) => _wrap(
        () => _dio.post('/profiles/me/media',
            data: FormData.fromMap({
              'file': MultipartFile.fromBytes(bytes, filename: filename),
              'mediaType': mediaType,
            })),
        (_) {},
      );

  Future<void> deleteMedia(int id) => _wrap(() => _dio.delete('/profiles/me/media/$id'), (_) {});

  /// Saves About Me plus the whole education and profession sets in one call.
  Future<void> setAbout({
    required String aboutMe,
    required List<Map<String, dynamic>> educations,
    required List<Map<String, dynamic>> professions,
  }) =>
      _wrap(
        () => _dio.put('/profiles/me/about', data: {
          'aboutMe': aboutMe,
          'educations': educations,
          'professions': professions,
        }),
        (_) {},
      );

  Future<void> addEducation(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/education', data: data), (_) {});

  Future<void> addProfession(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/professions', data: data), (_) {});

  Future<void> addHobby(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/hobbies', data: data), (_) {});

  Future<void> addFamily(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/family', data: data), (_) {});

  Future<void> addPet(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/pets', data: data), (_) {});

  Future<void> addContact(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/contacts', data: data), (_) {});

  Future<void> addProduct(Map<String, dynamic> data) =>
      _wrap(() => _dio.post('/profiles/me/products', data: data), (_) {});

  Future<void> setDelivery(Map<String, dynamic> data) =>
      _wrap(() => _dio.put('/profiles/me/delivery', data: data), (_) {});

  Future<String> suggestOfferHelp() => _wrap(
        () => _dio.get('/profiles/me/offer-help/suggest'),
        (d) => (d as Map<String, dynamic>)['suggestion'] as String? ?? '',
      );

  /// section: education | professions | hobbies | family | pets | contacts | products
  Future<void> deleteItem(String section, int id) =>
      _wrap(() => _dio.delete('/profiles/me/$section/$id'), (_) {});

  Future<List<IdName>> professions() => _wrap(
        () => _dio.get('/masters/professions', queryParameters: {'pageSize': 100, 'isActive': 'true'}),
        (d) => (d as List).map((e) => IdName(e['id'] as int, e['category'] as String)).toList(),
      );

  /// Case-insensitive distinct, non-empty values of [key] across master rows.
  List<String> _distinctNames(List<dynamic> rows, String key) {
    final seen = <String>{};
    final out = <String>[];
    for (final e in rows) {
      final v = (e[key] as String?)?.trim();
      if (v == null || v.isEmpty) continue;
      if (seen.add(v.toLowerCase())) out.add(v);
    }
    return out;
  }

  /// Approved degrees from the curated education catalog (deduped), for the picker.
  Future<List<String>> educationDegrees() => _wrap(
        () => _dio.get('/masters/education', queryParameters: {'pageSize': 100, 'isActive': 'true'}),
        (d) => _distinctNames(d as List, 'degree'),
      );

  /// Approved schools from the curated catalog (deduped), for the picker.
  Future<List<String>> schoolMasters() => _wrap(
        () => _dio.get('/masters/schools', queryParameters: {'pageSize': 100, 'isActive': 'true'}),
        (d) => _distinctNames(d as List, 'name'),
      );

  /// Approved colleges from the curated catalog (deduped), for the picker.
  Future<List<String>> collegeMasters() => _wrap(
        () => _dio.get('/masters/colleges', queryParameters: {'pageSize': 100, 'isActive': 'true'}),
        (d) => _distinctNames(d as List, 'name'),
      );

  Future<List<IdName>> hobbies() => _wrap(
        () => _dio.get('/masters/hobbies', queryParameters: {'pageSize': 100, 'isActive': 'true'}),
        (d) => (d as List).map((e) => IdName(e['id'] as int, e['name'] as String)).toList(),
      );

  Future<bool> getShowCallButton() => _wrap(
        () => _dio.get('/profiles/me/privacy'),
        (d) => (d as Map<String, dynamic>)['showCallButton'] as bool? ?? false,
      );

  Future<void> setShowCallButton(bool value) =>
      _wrap(() => _dio.put('/profiles/me/privacy', data: {'showCallButton': value}), (_) {});
  /// Records that the SP finished the onboarding chain. Idempotent server-side, so calling it
  /// again after a later edit keeps the original completion time.
  Future<void> markOnboardingComplete() async =>
      _wrap(() => _dio.post('/profiles/me/onboarding-complete', options: NoReply.resend.options), (_) {});

  /// profileVisibility/contactVisibility: all | area | apartment | only_me (contact also: has_ordered).
  Future<Map<String, String>> getVisibilitySettings() => _wrap(
        () => _dio.get('/profiles/me/visibility'),
        (d) => (d as Map<String, dynamic>).map((k, v) => MapEntry(k, v as String)),
      );

  Future<void> setVisibilitySettings({String? profileVisibility, String? contactVisibility}) => _wrap(
        () => _dio.put('/profiles/me/visibility', data: {
          if (profileVisibility != null) 'profileVisibility': profileVisibility,
          if (contactVisibility != null) 'contactVisibility': contactVisibility,
        }),
        (_) {},
      );

  Future<Map<String, bool>> getNotificationPrefs() => _wrap(
        () => _dio.get('/profiles/me/notification-prefs'),
        (d) => (d as Map<String, dynamic>).map((k, v) => MapEntry(k, v as bool)),
      );

  Future<void> setNotificationPrefs(Map<String, bool> values) =>
      _wrap(() => _dio.put('/profiles/me/notification-prefs', data: values), (_) {});

  Future<void> updatePhone(String? mobile) =>
      _wrap(() => _dio.patch('/profiles/me/phone', data: {'mobile': mobile}), (_) {});

  Future<void> changePassword({String? currentPassword, required String newPassword}) => _wrap(
        () => _dio.patch('/profiles/me/password', data: {
          if (currentPassword != null) 'currentPassword': currentPassword,
          'newPassword': newPassword,
        }),
        (_) {},
      );
}

final profileRepositoryProvider = Provider<ProfileRepository>((ref) {
  return ProfileRepository(ref.watch(dioProvider));
});

final myProfileProvider = FutureProvider<ProfileDetail>((ref) {
  ref.bindToAccount();
  return ref.watch(profileRepositoryProvider).getMyProfile();
});

/// The Profile tab's completion meter and its checklist. A quick call (unlike /profiles/me),
/// refetched whenever an editor opened from those screens closes.
final profileCompletionProvider = FutureProvider.autoDispose<ProfileCompletion>((ref) {
  ref.bindToAccount();
  return ref.watch(profileRepositoryProvider).completion();
});

final professionMasterProvider = FutureProvider<List<IdName>>((ref) {
  return ref.watch(profileRepositoryProvider).professions();
});

final educationDegreesProvider = FutureProvider<List<String>>((ref) {
  return ref.watch(profileRepositoryProvider).educationDegrees();
});

final schoolMasterProvider = FutureProvider<List<String>>((ref) {
  return ref.watch(profileRepositoryProvider).schoolMasters();
});

final collegeMasterProvider = FutureProvider<List<String>>((ref) {
  return ref.watch(profileRepositoryProvider).collegeMasters();
});

final hobbyMasterProvider = FutureProvider<List<IdName>>((ref) {
  return ref.watch(profileRepositoryProvider).hobbies();
});
