import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:link_local/core/network/dio_client.dart';
import 'package:link_local/core/theme/app_theme.dart';
import 'package:link_local/features/address/data/address_models.dart';
import 'package:link_local/features/address/data/address_repository.dart';
import 'package:link_local/features/auth/application/auth_controller.dart';
import 'package:link_local/features/auth/data/auth_models.dart';
import 'package:link_local/features/discovery/data/group_detail_models.dart';
import 'package:link_local/features/discovery/discovery_repository.dart';
import 'package:link_local/features/discovery/presentation/group_profile_screen.dart';
import 'package:link_local/features/discovery/presentation/group_requests_screen.dart';

class _Me extends AuthController {
  @override
  AuthState build() =>
      const AuthState(status: AuthStatus.authenticated, user: AppUser(id: 5, userType: 'resident', isVerified: true));
}

/// Book Club: its people waiting to join, and my place in it.
class _Server implements DiscoveryRepository {
  _Server({this.iAmAdmin = true});
  final bool iAmAdmin;
  String? myStatus;
  final waiting = <Map<String, dynamic>>[
    {'userId': 21, 'profileId': 210, 'name': 'Meena Shah', 'isVerified': true, 'hasPaid': false},
    {'userId': 22, 'profileId': 220, 'name': 'Ravi Kumar', 'isVerified': false, 'hasPaid': true},
  ];
  final answers = <int, bool>{};
  int members = 1;
  String? refuse;

  @override
  Future<GroupDetail> group(int id) async => GroupDetail.fromJson({
        'id': 3,
        'title': 'Book Club',
        '_count': {'members': members},
        'isCreator': iAmAdmin,
        'adminApprovalNeeded': true,
        'requestCount': iAmAdmin ? waiting.length : 0,
        if (myStatus != null) 'myMembership': {'status': myStatus},
      });

  @override
  Future<List<GroupJoinRequest>> groupRequests(int id) async => [for (final w in waiting) GroupJoinRequest.fromJson(w)];

  @override
  Future<void> answerGroupRequest(int id, int userId, {required bool approve}) async {
    if (refuse case final why?) {
      final req = RequestOptions(path: '/x');
      throw DioException(
        requestOptions: req,
        response: Response(requestOptions: req, statusCode: 400, data: {'success': false, 'message': why}),
        type: DioExceptionType.badResponse,
      );
    }
    answers[userId] = approve;
    waiting.removeWhere((w) => w['userId'] == userId);
    if (approve) members++;
  }

  @override
  Future<String?> joinGroup(int id) async => myStatus = 'pending_approval';

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

Future<void> _open(WidgetTester tester, _Server server, {Widget page = const GroupProfileScreen(id: 3)}) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      dioProvider.overrideWithValue(Dio()),
      authControllerProvider.overrideWith(_Me.new),
      discoveryRepositoryProvider.overrideWithValue(server),
      myAddressProofProvider
          .overrideWith((ref) async => const AddressProofInfo(hasAddress: true, status: 'approved')),
    ],
    child: MaterialApp(theme: AppTheme.light, home: page),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the admin sees how many are waiting, and lets one in', (tester) async {
    final s = _Server();
    await _open(tester, s);
    await tester.tap(find.text('2 requests to join'));
    await tester.pumpAndSettle();
    expect(find.text('Meena Shah'), findsOneWidget);
    expect(find.text('Verified member'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);

    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();
    expect(s.answers, {21: true});
    expect(find.text('Meena Shah is now a member'), findsOneWidget);
    expect(find.text('Meena Shah'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('1 request to join'), findsOneWidget, reason: 'the group page is up to date');
    expect(find.text('2 Members'), findsOneWidget);
  });

  testWidgets('declining asks first, and says a paid one is refunded', (tester) async {
    final s = _Server();
    await _open(tester, s, page: const GroupRequestsScreen(groupId: 3));
    await tester.tap(find.text('Decline').last);
    await tester.pumpAndSettle();
    expect(find.text('Decline Ravi Kumar?'), findsOneWidget);
    expect(find.textContaining('refunded'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(s.answers, isEmpty);

    await tester.tap(find.text('Decline').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Decline'));
    await tester.pumpAndSettle();
    expect(s.answers, {22: false});
    expect(find.text('Request declined'), findsOneWidget);
    expect(find.text('Ravi Kumar'), findsNothing);
  });

  testWidgets("a refusal shows the server's reason and the request stays", (tester) async {
    final s = _Server()..refuse = 'This group is full. Raise its member limit to let more people in.';
    await _open(tester, s, page: const GroupRequestsScreen(groupId: 3));
    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('This group is full.'), findsOneWidget);
    expect(find.text('Meena Shah'), findsOneWidget);
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Approve').first).onPressed, isNotNull);
  });

  testWidgets('nobody waiting: says so', (tester) async {
    final s = _Server()..waiting.clear();
    await _open(tester, s);
    expect(find.textContaining('to join'), findsNothing);
    await _open(tester, s, page: const GroupRequestsScreen(groupId: 3));
    expect(find.text('No one is waiting to join.'), findsOneWidget);
  });

  testWidgets("asking to join says it's a request, then waits; after a decline I can ask again", (tester) async {
    final s = _Server(iAmAdmin: false);
    await _open(tester, s);
    await tester.tap(find.text('Join Group'));
    await tester.pumpAndSettle();
    expect(find.text("Request sent. We'll tell you when the admin answers."), findsOneWidget);
    expect(find.text('You have joined!'), findsNothing);
    final waiting = find.widgetWithText(ElevatedButton, "Waiting for the admin's approval");
    expect(tester.widget<ElevatedButton>(waiting).onPressed, isNull);

    s.myStatus = 'declined';
    ProviderScope.containerOf(tester.element(waiting)).invalidate(groupDetailProvider(3));
    await tester.pumpAndSettle();
    expect(tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Join Group')).onPressed, isNotNull);
  });
}
