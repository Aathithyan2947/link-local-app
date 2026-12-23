import '../../../core/time/server_time.dart';
import '../../home/data/home_models.dart';

int _asInt(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;
double? _asDouble(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));

/// One joined member, for the Members action on the group profile.
class GroupMember {
  const GroupMember({
    required this.userId,
    required this.name,
    this.photoUrl,
    this.isCreator = false,
    bool? isAdmin,
    this.profileId,
    this.isServiceProvider = false,
    this.joinedAt,
  }) : isAdmin = isAdmin ?? isCreator;
  final int userId;
  final String name;
  final String? photoUrl;
  final bool isCreator;

  /// Runs the group (the creator or a co-admin): listed under "Admin" on the Group Members page.
  final bool isAdmin;

  /// When they joined the group; null from older servers.
  final DateTime? joinedAt;

  /// Opens their profile from the Members sheet; null from older backends (the row then
  /// stays plain text).
  final int? profileId;
  final bool isServiceProvider;

  factory GroupMember.fromJson(Map<String, dynamic> j) => GroupMember(
        userId: _asInt(j['userId']),
        name: j['name'] as String? ?? 'Member',
        photoUrl: j['photoUrl'] as String?,
        isCreator: j['isCreator'] as bool? ?? false,
        // Older servers don't send it; their creator is the only admin they know of.
        isAdmin: j['isAdmin'] as bool?,
        profileId: j['profileId'] == null ? null : _asInt(j['profileId']),
        isServiceProvider: j['isServiceProvider'] as bool? ?? false,
        joinedAt: parseServerTime(j['joinedAt']),
      );
}

/// Someone waiting for the group's admin to let them in.
class GroupJoinRequest {
  const GroupJoinRequest({
    required this.userId,
    required this.name,
    this.photoUrl,
    this.profileId,
    this.isServiceProvider = false,
    this.isVerified = false,
    this.hasPaid = false,
  });
  final int userId;
  final String name;
  final String? photoUrl;
  final int? profileId;
  final bool isServiceProvider;
  final bool isVerified;

  /// They paid for a paid group already; declining refunds them.
  final bool hasPaid;

  factory GroupJoinRequest.fromJson(Map<String, dynamic> j) => GroupJoinRequest(
        userId: _asInt(j['userId']),
        name: j['name'] as String? ?? 'Member',
        photoUrl: j['photoUrl'] as String?,
        profileId: j['profileId'] == null ? null : _asInt(j['profileId']),
        isServiceProvider: j['isServiceProvider'] as bool? ?? false,
        isVerified: j['isVerified'] as bool? ?? false,
        hasPaid: j['hasPaid'] as bool? ?? false,
      );
}

/// A group's members as this viewer may see them. Members whose Profile visibility leaves the
/// viewer out (or who are in a block with them) aren't listed, only counted (BUG-104).
class GroupMembers {
  const GroupMembers(this.members, {this.hiddenCount = 0});
  final List<GroupMember> members;
  final int hiddenCount;
}

/// Full interest-group detail backing the Group Profile screen.
class GroupDetail {
  const GroupDetail({
    required this.id,
    required this.title,
    this.description,
    this.photoUrl,
    required this.creatorName,
    this.createdAt,
    required this.membersCount,
    this.isPaid = false,
    this.price,
    this.ratingAvg,
    required this.ratingCount,
    this.discussions = const [],
    this.myStatus,
    this.myPaymentStatus,
    this.isCreator = false,
    this.isPrivate = false,
    this.audience = 'city',
    this.maxMembers,
    this.adminApprovalNeeded = false,
    this.area,
    this.isMuted = false,
    this.requestCount = 0,
  });

  final int id;
  final String title;
  final String? description;
  final String? photoUrl;
  final String creatorName;
  final DateTime? createdAt;
  final int membersCount;
  final bool isPaid;
  final double? price;
  final double? ratingAvg;
  final int ratingCount;
  final List<DiscussionItem> discussions;
  final String? myStatus; // joined | pending_approval | declined | exited | null
  final String? myPaymentStatus; // paid | unpaid | null
  final bool isCreator;
  final bool isPrivate;
  /// "Members from": society | lane | area | city of the creator's address (BUG-115).
  final String audience;
  final int? maxMembers;
  final bool adminApprovalNeeded;
  /// Where the group is anchored — the creator's area. Names the discussions header.
  final String? area;
  final bool isMuted;

  /// People waiting to be let in; only its admin is told.
  final int requestCount;

  /// A paid group's member must have paid; one joined before payment was enforced is
  /// shown the pay button instead.
  bool get isMember => isCreator || (myStatus == 'joined' && !needsPayment);
  bool get isPending => myStatus == 'pending_approval';
  bool get needsPayment => isPaid && myStatus == 'joined' && myPaymentStatus != 'paid';

  factory GroupDetail.fromJson(Map<String, dynamic> j) {
    final count = j['_count'] as Map<String, dynamic>?;
    final creatorProfile = (j['creator'] as Map<String, dynamic>?)?['profile'] as Map<String, dynamic>?;
    final mine = j['myMembership'] as Map<String, dynamic>?;
    return GroupDetail(
      id: _asInt(j['id']),
      title: j['title'] as String? ?? '',
      description: j['description'] as String?,
      photoUrl: j['photoUrl'] as String?,
      creatorName: creatorProfile?['name'] as String? ?? 'Owner',
      createdAt: parseServerTime(j['createdAt']),
      membersCount: _asInt(count?['members']),
      isPaid: j['isPaid'] as bool? ?? false,
      price: _asDouble(j['price']),
      ratingAvg: _asDouble(j['ratingAvg']),
      ratingCount: _asInt(j['ratingCount']),
      discussions: ((j['discussions'] as List?) ?? [])
          .map((e) => DiscussionItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      myStatus: mine?['status'] as String?,
      myPaymentStatus: mine?['paymentStatus'] as String?,
      isCreator: j['isCreator'] as bool? ?? false,
      isPrivate: j['isPrivate'] as bool? ?? false,
      audience: j['audience'] as String? ?? 'city',
      maxMembers: j['maxMembers'] != null ? _asInt(j['maxMembers']) : null,
      adminApprovalNeeded: j['adminApprovalNeeded'] as bool? ?? false,
      area: j['area'] as String?,
      isMuted: mine?['muted'] as bool? ?? false,
      requestCount: _asInt(j['requestCount']),
    );
  }
}
