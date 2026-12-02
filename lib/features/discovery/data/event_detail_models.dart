import '../../../core/time/server_time.dart';
import '../../home/data/home_models.dart' show isNewEvent;

int _asInt(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;
double? _asDouble(dynamic v) => v == null ? null : (v is num ? v.toDouble() : double.tryParse('$v'));

/// A review left on an event (or on another date of its series).
class EventReview {
  const EventReview({
    required this.raterName,
    required this.raterType,
    required this.rating,
    this.review,
    this.attendedDate,
  });
  final String raterName;
  final String raterType;
  final int rating;
  final String? review;

  /// The date of the series the reviewer attended (BUG-121).
  final DateTime? attendedDate;

  String get raterTypeLabel => switch (raterType) {
        'service_provider' => 'Service Provider',
        'business_listing' => 'Business',
        _ => 'Resident',
      };

  factory EventReview.fromJson(Map<String, dynamic> j) {
    final user = j['user'] as Map<String, dynamic>?;
    final profile = user?['profile'] as Map<String, dynamic>?;
    final attended = (j['event'] as Map<String, dynamic>?)?['date'] as String?;
    return EventReview(
      raterName: profile?['name'] as String? ?? 'Member',
      raterType: user?['userType'] as String? ?? 'resident',
      rating: _asInt(j['rating']),
      review: j['review'] as String?,
      attendedDate: attended != null ? DateTime.tryParse(attended) : null,
    );
  }
}

/// The event's host (creator profile summary).
class EventHost {
  const EventHost({required this.name, this.photoUrl, this.aboutMe, this.service, this.location, this.fullAddress});
  final String name;
  final String? photoUrl;
  final String? aboutMe;
  final String? service;

  /// Neighbourhood and city — what everyone sees.
  final String? location;

  /// The host's own saved address; the API sends it only when the viewer is the host.
  final String? fullAddress;

  factory EventHost.fromJson(Map<String, dynamic>? creator) {
    final profile = creator?['profile'] as Map<String, dynamic>?;
    final serviceTypes = (profile?['serviceTypes'] as List?) ?? [];
    final service = serviceTypes.isNotEmpty
        ? (serviceTypes.first['subcategory']?['name'] as String?)
        : null;
    final address = profile?['address'] as Map<String, dynamic>?;
    final area = address?['area'] as Map<String, dynamic>?;
    final city = area?['city'] as Map<String, dynamic>?;
    final parts = <String>[
      if ((area?['areaName'] as String?)?.isNotEmpty == true) area!['areaName'] as String,
      if ((city?['name'] as String?)?.isNotEmpty == true) city!['name'] as String,
    ];
    return EventHost(
      name: profile?['name'] as String? ?? 'Host',
      photoUrl: profile?['photoUrl'] as String?,
      aboutMe: profile?['aboutMe'] as String?,
      service: service,
      location: parts.isEmpty ? null : parts.join(', '),
      fullAddress: (address?['fullAddress'] as String?)?.trim().isNotEmpty == true
          ? (address!['fullAddress'] as String).trim()
          : null,
    );
  }
}

/// One date of an event series: the main event or one of its child events (BUG-121).
class EventSeriesDate {
  const EventSeriesDate({required this.id, this.date, this.startTime, this.hasEnded = false});
  final int id;
  final DateTime? date;
  final DateTime? startTime;
  final bool hasEnded;

  factory EventSeriesDate.fromJson(Map<String, dynamic> j) => EventSeriesDate(
        id: _asInt(j['id']),
        date: j['date'] != null ? DateTime.tryParse(j['date'] as String) : null,
        startTime: j['startTime'] != null ? DateTime.tryParse(j['startTime'] as String) : null,
        hasEnded: j['hasEnded'] as bool? ?? false,
      );
}

/// The viewer's own review of the series (one per person, on whichever date they last rated).
class MyEventReview {
  const MyEventReview({required this.eventId, required this.rating, this.review});
  final int eventId;
  final int rating;
  final String? review;
}

/// Full event detail backing the Workshop-details screen.
class EventDetail {
  const EventDetail({
    required this.id,
    required this.title,
    this.description,
    this.photoUrl,
    this.date,
    this.startTime,
    this.durationMinutes,
    required this.mode,
    this.location,
    this.latitude,
    this.longitude,
    this.googlePlaceId,
    this.onlineLink,
    this.isPaid = false,
    this.audience = 'city',
    this.price,
    this.maxAttendees,
    required this.attendeesCount,
    this.ratingAvg,
    required this.ratingCount,
    this.rawMaterials = const [],
    this.reviews = const [],
    required this.host,
    this.myStatus,
    this.myPaymentStatus,
    this.isHost = false,
    this.adminApprovalNeeded = false,
    this.hasStarted = false,
    this.hasEnded = false,
    this.startsAt,
    this.endsAt,
    this.createdAt,
    this.canReview = false,
    this.isChild = false,
    this.mainEventId,
    this.canCreateChild = false,
    this.seriesDates = const [],
    this.lockedFields = const {},
    this.myReview,
  });

  final int id;
  final String title;
  final String? description;
  final String? photoUrl;
  final DateTime? date;
  final DateTime? startTime;
  final int? durationMinutes;
  final String mode;
  final String? location;

  /// Map position of [location] when it was picked from place search.
  final double? latitude;
  final double? longitude;
  final String? googlePlaceId;
  final String? onlineLink;
  final bool isPaid;
  /// Who it's for: society | lane | area | city of the host's address (BUG-115).
  final String audience;
  final double? price;
  final int? maxAttendees;
  final int attendeesCount;
  final double? ratingAvg;
  final int ratingCount;
  final List<String> rawMaterials;
  final List<EventReview> reviews;
  final EventHost host;
  final String? myStatus; // joined | withdrawn | pending_approval | null
  final String? myPaymentStatus; // paid | unpaid | null

  /// The viewer created this event.
  final bool isHost;
  /// The host approves each attendee, so a paid join waits for approval.
  final bool adminApprovalNeeded;
  final bool hasStarted;
  final bool hasEnded;

  /// Running now: open to join until it ends (BUG-126).
  bool get isOngoing => hasStarted && !hasEnded;

  /// When it starts and ends (instants, from the server), so an open page refreshes then.
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// When the event was created; with [hasStarted] decides the "New" badge ([isNewEvent]).
  final DateTime? createdAt;
  bool get isNew => isNewEvent(createdAt: createdAt, hasStarted: hasStarted);

  /// Decided by the backend: the viewer joined, the event has started, and they aren't the host.
  final bool canReview;

  /// A child event: the host cloned [mainEventId] for another date (BUG-121).
  final bool isChild;
  final int? mainEventId;

  /// The host can run this event again on another date.
  final bool canCreateChild;

  /// Every date of the series, this one included, soonest first.
  final List<EventSeriesDate> seriesDates;
  bool get isSeries => seriesDates.length > 1;

  /// The series' other dates that aren't over, to join instead.
  List<EventSeriesDate> get otherDates => [for (final d in seriesDates) if (d.id != id && !d.hasEnded) d];

  /// The form fields the host can't change, and why: `main_event` (a child event keeps them)
  /// or `joined` (people have signed up). Decided by the server; empty for everyone else.
  final Map<String, String> lockedFields;

  final MyEventReview? myReview;

  bool get isJoined => myStatus == 'joined';
  bool get needsPayment => isPaid && isJoined && myPaymentStatus != 'paid';

  factory EventDetail.fromJson(Map<String, dynamic> j) {
    final count = j['_count'] as Map<String, dynamic>?;
    final mine = j['myAttendance'] as Map<String, dynamic>?;
    final myReview = j['myReview'] as Map<String, dynamic>?;
    return EventDetail(
      id: _asInt(j['id']),
      title: j['title'] as String? ?? '',
      description: j['description'] as String?,
      photoUrl: j['photoUrl'] as String?,
      // Calendar values (a day and a clock time), not instants: kept as sent — unlike
      // timestamps, which go through parseServerTime.
      date: j['date'] != null ? DateTime.tryParse(j['date'] as String) : null,
      startTime: j['startTime'] != null ? DateTime.tryParse(j['startTime'] as String) : null,
      durationMinutes: j['durationMinutes'] != null ? _asInt(j['durationMinutes']) : null,
      mode: j['mode'] as String? ?? 'offline',
      location: j['location'] as String?,
      latitude: _asDouble(j['latitude']),
      longitude: _asDouble(j['longitude']),
      googlePlaceId: j['googlePlaceId'] as String?,
      onlineLink: j['onlineLink'] as String?,
      isPaid: j['isPaid'] as bool? ?? false,
      audience: j['audience'] as String? ?? 'city',
      price: _asDouble(j['price']),
      maxAttendees: j['maxAttendees'] != null ? _asInt(j['maxAttendees']) : null,
      attendeesCount: _asInt(count?['attendees']),
      ratingAvg: _asDouble(j['ratingAvg']),
      ratingCount: _asInt(j['ratingCount']),
      rawMaterials: ((j['rawMaterials'] as List?) ?? [])
          .map((e) => (e as Map<String, dynamic>)['material'] as String? ?? '')
          .where((s) => s.isNotEmpty)
          .toList(),
      reviews: ((j['ratings'] as List?) ?? [])
          .map((e) => EventReview.fromJson(e as Map<String, dynamic>))
          .toList(),
      host: EventHost.fromJson(j['creator'] as Map<String, dynamic>?),
      myStatus: mine?['status'] as String?,
      isHost: j['isHost'] as bool? ?? false,
      adminApprovalNeeded: j['adminApprovalNeeded'] as bool? ?? false,
      hasStarted: j['hasStarted'] as bool? ?? false,
      hasEnded: j['hasEnded'] as bool? ?? false,
      startsAt: parseServerTime(j['startsAt']),
      endsAt: parseServerTime(j['endsAt']),
      createdAt: parseServerTime(j['createdAt']),
      canReview: j['canReview'] as bool? ?? false,
      myPaymentStatus: mine?['paymentStatus'] as String?,
      isChild: j['isChild'] as bool? ?? false,
      mainEventId: j['mainEventId'] != null ? _asInt(j['mainEventId']) : null,
      canCreateChild: j['canCreateChild'] as bool? ?? false,
      seriesDates: ((j['seriesEvents'] as List?) ?? [])
          .map((e) => EventSeriesDate.fromJson(e as Map<String, dynamic>))
          .toList(),
      lockedFields: {
        for (final MapEntry(:key, :value) in ((j['lockedFields'] as Map?) ?? const {}).entries) '$key': '$value',
      },
      myReview: myReview != null
          ? MyEventReview(
              eventId: _asInt(myReview['eventId']),
              rating: _asInt(myReview['rating']),
              review: myReview['review'] as String?,
            )
          : null,
    );
  }
}
