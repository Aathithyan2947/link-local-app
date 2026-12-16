import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/api_exception.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/profile/data/profile_models.dart';
import 'package:link_local/features/profile/data/profile_repository.dart';
import 'package:link_local/features/profile/presentation/manage_email_screen.dart';

/// Answers like the backend: a code is emailed to the new address, and only that code sets it.
class _Profile implements ProfileRepository {
  String? email = 'old@example.com';
  final codesSentTo = <String>[];
  final updates = <(String?, String?)>[];

  @override
  Future<String?> requestEmailCode(String email) async {
    codesSentTo.add(email);
    return null; // a real server sends no code back
  }

  @override
  Future<void> updateEmail(String? email, {String? code}) async {
    updates.add((email, code));
    if (email != null && code != '246810') {
      throw ApiException('Invalid or expired code', details: {'code': ['Invalid or expired code']});
    }
    this.email = email;
  }

  @override
  Future<ProfileDetail> getMyProfile() async => ProfileDetail.fromJson({'id': 1, 'name': 'Me', 'user': {'email': email}});

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<_Profile> _open(WidgetTester tester) async {
  final profile = _Profile();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      profileRepositoryProvider.overrideWithValue(profile),
      myProfileProvider.overrideWith((ref) => profile.getMyProfile()),
    ],
    child: MaterialApp(theme: AppTheme.light, home: const ManageEmailScreen()),
  ));
  await tester.pumpAndSettle();
  return profile;
}

void main() {
  testWidgets('a new email is saved only with the code sent to it', (tester) async {
    final profile = await _open(tester);
    expect(find.text('old@example.com'), findsOneWidget);

    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'new@example.com');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(profile.codesSentTo, ['new@example.com'], reason: 'the code goes to the new address');
    expect(profile.updates, isEmpty, reason: 'nothing changes before the code is entered');
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('new@example.com'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('email-code')), '12');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the 6-digit code'), findsOneWidget);
    expect(profile.updates, isEmpty);

    await tester.enterText(find.byKey(const Key('email-code')), '111111');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.text('Invalid or expired code'), findsOneWidget, reason: "the server's reason, under the field");
    expect(find.text('Check your email'), findsOneWidget, reason: 'stays open to try again');

    await tester.tap(find.text('Resend code'));
    await tester.pumpAndSettle();
    expect(profile.codesSentTo, ['new@example.com', 'new@example.com']);
    expect(find.text('A new code is on its way.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('email-code')), '246810');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(profile.updates.last, ('new@example.com', '246810'));
    expect(find.text('Check your email'), findsNothing);
    expect(find.text('new@example.com'), findsOneWidget, reason: 'the screen shows the saved email');
    expect(find.text('Email verified and saved'), findsOneWidget);
  });

  testWidgets('cancelling the code step leaves the email as it was', (tester) async {
    final profile = await _open(tester);
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'new@example.com');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(profile.updates, isEmpty);
    expect(find.text('old@example.com'), findsOneWidget);
  });
}
