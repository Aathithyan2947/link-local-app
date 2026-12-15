import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../address/presentation/address_proof_gate.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/app_config.dart';
import '../../../core/navigation/push_guard.dart';
import '../../../core/theme/app_colors.dart';
import '../../feed/presentation/widgets/share_post_sheet.dart';
import '../../home/presentation/widgets/home_widgets.dart';
import '../../payments/data/payment_charge.dart';
import '../../payments/presentation/payment_method_screen.dart';
import '../data/event_detail_models.dart';
import '../discovery_repository.dart';
import '../event_lists_refresh.dart';
import 'create_event_screen.dart';
import 'widgets/discover_cards.dart';

/// Full event detail — the "Workshop details" frame. Join (a paid event through the payment
/// flow) / rate. Ratings and reviews cover the whole series (the main event and its child
/// events); the host can create a child event (BUG-121).
class EventDetailScreen extends ConsumerStatefulWidget {
  const EventDetailScreen({super.key, required this.id});
  final int id;

  @override
  ConsumerState<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends ConsumerState<EventDetailScreen> {
  bool _busy = false;
  int _stars = 0;
  final _review = TextEditingController();

  /// The review the form was last filled from, so a reload doesn't overwrite what's being typed.
  String? _filledFrom;

  /// Reloads the page when the event starts or ends while it's open (see [_refreshAtNextChange]).
  Timer? _changeTimer;
  DateTime? _changeAt;

  @override
  void initState() {
    super.initState();
    // Event pages are kept for the session: show the saved copy at once, but fetch it again, so
    // a time changed meanwhile, or a start since, shows (BUG-124/125).
    if (ref.exists(eventDetailProvider(widget.id))) {
      Future.microtask(() {
        if (mounted) ref.invalidate(eventDetailProvider(widget.id));
      });
    }
  }

  /// Reloads the page a moment after the event starts or ends while it's open, so Join, Closed
  /// and the review form change then, not on the next visit (BUG-125).
  void _refreshAtNextChange(EventDetail e) {
    final now = DateTime.now();
    DateTime? next;
    for (final t in [e.startsAt, e.endsAt]) {
      if (t != null && t.isAfter(now) && (next == null || t.isBefore(next))) next = t;
    }
    if (next == _changeAt) return;
    _changeTimer?.cancel();
    _changeAt = next;
    if (next == null) return;
    _changeTimer = Timer(next.difference(now) + const Duration(seconds: 2), () {
      if (mounted) ref.invalidate(eventDetailProvider(widget.id));
    });
  }

  /// Fills the review form with the viewer's own review of the series, to update it: one review
  /// per person per series (BUG-121).
  void _fillMyReview(EventDetail e) {
    final mine = e.myReview;
    final key = mine == null ? null : '${mine.eventId}:${mine.rating}:${mine.review}';
    if (mine == null || key == _filledFrom) return;
    _filledFrom = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _stars = mine.rating;
        _review.text = mine.review ?? '';
      });
    });
  }

  @override
  void dispose() {
    _changeTimer?.cancel();
    _review.dispose();
    super.dispose();
  }

  DiscoveryRepository get _repo => ref.read(discoveryRepositoryProvider);

  /// [ensureAddressProof] with the buttons disabled while the status loads, so a double tap
  /// can't act twice.
  Future<bool> _hasAddressProof(String action) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final ok = await hasAddressProof(ref);
    if (!mounted) return false;
    setState(() => _busy = false);
    if (!ok) await showAddressProofRequired(context, action: action);
    return ok;
  }

  /// [proofAction]: what the action needs an address proof for, so a refusal shows the popup.
  Future<void> _run(Future<void> Function() action, String okMsg, {String? proofAction}) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      // Joins, payments and reviews change counts and ratings shown in the lists too.
      ref.invalidateEventLists();
      ref.invalidate(eventDetailProvider(widget.id));
      await ref.read(eventDetailProvider(widget.id).future);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(okMsg)));
    } catch (e) {
      if (!mounted) return;
      if (proofAction != null && handleAddressProofError(context, e, action: proofAction)) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Something went wrong')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A free event joins at once. A paid one opens the payment flow, and the backend adds the
  /// attendee only once that charge succeeds — Join itself never admits them.
  Future<void> _join(EventDetail e) async {
    // Joining needs an address proof (BUG-084), paid or free.
    if (!await _hasAddressProof('join an event')) return;
    return e.isPaid ? _pay(e) : _run(() => _repo.joinEvent(e.id), 'You have joined!', proofAction: 'join an event');
  }

  Future<void> _pay(EventDetail e) async {
    final paid = await context.pushPage<bool>(MaterialPageRoute(
      builder: (_) => PaymentMethodScreen(charge: eventCharge(e.id), total: e.price ?? 0),
    ));
    if (!mounted) return;
    if (paid == true) {
      await _run(() async {}, e.adminApprovalNeeded ? 'Paid — waiting for approval' : 'You have joined!');
    } else if (paid == false) {
      // null: backed out, or still processing (the payment screens said so already).
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Payment not completed — you haven't joined")),
      );
    }
  }
  Future<void> _withdraw(EventDetail e) => _run(() => _repo.withdrawEvent(e.id), 'You have withdrawn');

  /// The same event on another date: the form opens filled from this one (BUG-121).
  Future<void> _createChild(EventDetail e) async {
    if (!await _hasAddressProof('host an event')) return;
    if (!mounted) return;
    await context.pushPage(MaterialPageRoute(builder: (_) => CreateEventScreen(childOf: e)));
  }

  void _open(int id) => context.pushPage(MaterialPageRoute(builder: (_) => EventDetailScreen(id: id)));

  Future<void> _submitReview() async {
    if (_stars == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tap a star to rate first')));
      return;
    }
    if (!await _hasAddressProof('submit a review')) return;
    await _run(proofAction: 'submit a review', () async {
      await _repo.rateEvent(widget.id, rating: _stars, review: _review.text);
      // Profile → My Reviews is cached for the session (BUG-098).
      ref.invalidate(myReviewsProvider);
    }, 'Thanks for your review!');
    // The form stays filled: it now shows the saved review, to update (see _fillMyReview).
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(eventDetailProvider(widget.id));
    return Scaffold(
      backgroundColor: AppColors.background,
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
        error: (e, _) => _error(),
        data: (e) {
          _fillMyReview(e);
          _refreshAtNextChange(e);
          return RefreshIndicator(
            color: AppColors.primary,
            onRefresh: () => ref.refresh(eventDetailProvider(widget.id).future),
            child: ListView(
              padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
              children: [
                _hero(e),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _infoCard(e),
                      const SizedBox(height: 14),
                      if (e.description?.isNotEmpty == true) _aboutCard(e),
                      if (e.rawMaterials.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        _guidelinesCard(e),
                      ],
                      const SizedBox(height: 14),
                      _reviewsCard(e),
                      const SizedBox(height: 14),
                      _hostCard(e),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ── Hero with back / share ─────────────────────────────────
  Widget _hero(EventDetail e) {
    final topPad = MediaQuery.of(context).padding.top;
    return Stack(
      children: [
        SizedBox(
          height: 230,
          width: double.infinity,
          child: e.photoUrl != null && e.photoUrl!.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: AppConfig.assetUrl(e.photoUrl!),
                  fit: BoxFit.cover,
                  placeholder: (_, _) => Container(color: AppColors.primarySurface),
                  errorWidget: (_, _, _) => _heroFallback(),
                )
              : _heroFallback(),
        ),
        Positioned(
          top: topPad + 6,
          left: 12,
          right: 12,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _circleBtn(Icons.arrow_back, () => Navigator.of(context).maybePop()),
              // In-app to chats, like posts (BUG-100; it used to do nothing).
              _circleBtn(Icons.share_outlined, () => showShareEventSheet(context, eventId: e.id)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _heroFallback() => Container(
        decoration: const BoxDecoration(gradient: AppColors.brandGradient),
        child: const Center(child: Icon(Icons.celebration_rounded, color: Colors.white, size: 56)),
      );

  Widget _circleBtn(IconData icon, VoidCallback onTap) => Material(
        color: Colors.white,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(8), child: Icon(icon, size: 20, color: AppColors.ink)),
        ),
      );

  // ── Main info card ─────────────────────────────────────────
  Widget _infoCard(EventDetail e) {
    final dateLabel = e.date != null ? DateFormat('EEEE, MMMM d').format(e.date!) : '';
    final time = _timeRange(e);
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(e.title,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19, color: AppColors.ink)),
              ),
              // Its rating; with none yet, "New" only for a new, upcoming event (isNewEvent).
              if (e.ratingAvg != null || e.isNew) ...[
                const SizedBox(width: 8),
                Row(children: [
                  const Icon(Icons.star_rounded, color: AppColors.warning, size: 18),
                  const SizedBox(width: 2),
                  Text(
                    e.ratingAvg != null ? '${e.ratingAvg!.toStringAsFixed(1)}(${e.ratingCount})' : 'New',
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: AppColors.ink),
                  ),
                ]),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: AppColors.primarySurface, borderRadius: BorderRadius.circular(8)),
                child: Text(
                  e.isPaid ? '₹${(e.price ?? 0).toStringAsFixed(0)}' : 'Free',
                  style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              if (e.isOngoing) ...[const SizedBox(width: 8), const OngoingTag()],
              const Spacer(),
              _joinButton(e),
            ],
          ),
          const SizedBox(height: 14),
          _metaRow(Icons.calendar_today_outlined, time.isNotEmpty ? '$dateLabel  |  $time' : dateLabel),
          // The series' other dates that aren't over, to join instead (BUG-121).
          if (e.otherDates.isNotEmpty) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 23),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Also on:', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                  for (final d in e.otherDates.take(6))
                    InkWell(
                      key: ValueKey('series-date-${d.id}'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => _open(d.id),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: AppColors.primarySurface,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          d.date != null ? DateFormat('EEE, d MMM').format(d.date!) : 'Another date',
                          style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600, fontSize: 12),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (e.location != null && e.location!.isNotEmpty) ...[
            const SizedBox(height: 8),
            _metaRow(Icons.location_on_outlined, e.location!),
            // A place picked from search opens at its position; typed text is searched (BUG-122).
            if (e.mode == 'offline')
              Padding(
                padding: const EdgeInsets.only(left: 23),
                child: GestureDetector(
                  key: const ValueKey('open-in-maps'),
                  onTap: () => _openInMaps(e),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Text('Open in Maps',
                        style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600, fontSize: 13)),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 8),
          _metaRow(Icons.person_outline, 'Hosted by: ${e.host.name}'),
          // Only the host runs their event again (the server decides, BUG-121).
          if (e.canCreateChild) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('create-child-event'),
                onPressed: _busy ? null : () => _createChild(e),
                icon: const Icon(Icons.event_repeat, size: 18),
                label: const Text('Create a child event'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  minimumSize: const Size.fromHeight(42),
                  side: const BorderSide(color: AppColors.primary),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _statusChip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10)),
        child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
      );

  Widget _joinButton(EventDetail e) {
    // The host can't join (or review) their own event.
    if (e.isHost) return _statusChip('Hosting', AppColors.primary);
    if (_busy) {
      return const SizedBox(
        height: 40,
        width: 40,
        child: Center(child: SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    if (e.needsPayment) {
      return _filledBtn('Pay ₹${(e.price ?? 0).toStringAsFixed(0)}', () => _pay(e));
    }
    if (e.myStatus == 'pending_approval') return _statusChip('Pending', AppColors.warning);
    // Once it has started, attendees stay Joined (no withdrawing). It's open to join until it
    // ends, also while it runs (BUG-126), then Closed. The backend enforces all three.
    if (e.isJoined && e.hasStarted) return const JoinedBadge();
    if (!e.isJoined && e.hasEnded) return _statusChip('Closed', AppColors.textMuted);
    if (e.isJoined) {
      return OutlinedButton.icon(
        onPressed: () => _withdraw(e),
        icon: const Icon(Icons.check_circle, size: 18, color: AppColors.primary),
        label: const Text('Joined'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          minimumSize: const Size(110, 40),
          side: const BorderSide(color: AppColors.primary),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      );
    }
    return _filledBtn(e.isPaid ? 'Join ₹${(e.price ?? 0).toStringAsFixed(0)}' : 'Join', () => _join(e));
  }

  Widget _filledBtn(String label, VoidCallback onTap) => ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(120, 40),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      );

  /// Google Maps' cross-platform URL: opens the Maps app when installed, else the browser.
  /// A picked place opens at its position; a typed location is searched by its text.
  Future<void> _openInMaps(EventDetail e) async {
    final picked = e.latitude != null && e.longitude != null;
    final uri = Uri.https('www.google.com', '/maps/search/', {
      'api': '1',
      'query': picked ? '${e.latitude},${e.longitude}' : e.location!,
      if (picked && e.googlePlaceId != null) 'query_place_id': e.googlePlaceId!,
    });
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open Maps')));
    }
  }

  Widget _metaRow(IconData icon, String text) => Row(
        children: [
          Icon(icon, size: 15, color: AppColors.textSecondary),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary))),
        ],
      );

  // ── About / guidelines / reviews / host ────────────────────
  Widget _aboutCard(EventDetail e) => _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('About the Workshop'),
            const SizedBox(height: 8),
            Text(e.description!, style: const TextStyle(fontSize: 13.5, height: 1.5, color: AppColors.textSecondary)),
          ],
        ),
      );

  Widget _guidelinesCard(EventDetail e) => _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('What to Bring / Guidelines'),
            const SizedBox(height: 10),
            ...e.rawMaterials.map((m) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(children: [
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                    ),
                    Expanded(child: Text(m, style: const TextStyle(fontSize: 13.5, color: AppColors.textPrimary))),
                  ]),
                )),
          ],
        ),
      );

  Widget _reviewsCard(EventDetail e) => _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: _CardTitle('Verified Review')),
                if (e.reviews.length > 2)
                  const Text('View All >',
                      style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w600, fontSize: 12.5)),
              ],
            ),
            const SizedBox(height: 4),
            // Reviews add up across every date of a series (BUG-121).
            Text(e.isSeries ? 'Reviews from every date of this event' : 'Verified Reviews from your area',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            const SizedBox(height: 12),
            if (e.reviews.isEmpty)
              const Text('No reviews yet.', style: TextStyle(fontSize: 13, color: AppColors.textMuted))
            else
              ...e.reviews.take(3).map((r) => _reviewTile(r, showDate: e.isSeries)),
            // Only people who joined may review, once it has started — never the host. One review
            // per person per series, so an earlier one is updated.
            if (e.canReview) ...[
              const Divider(height: 24, color: AppColors.divider),
              Text(e.myReview != null ? 'Update your review' : 'Submit a Review',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 8),
              Row(
                children: List.generate(5, (i) {
                  final filled = i < _stars;
                  return GestureDetector(
                    onTap: () => setState(() => _stars = i + 1),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(filled ? Icons.star_rounded : Icons.star_border_rounded,
                          color: filled ? AppColors.warning : AppColors.textMuted, size: 28),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _review,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: 'Share your experience....',
                  filled: true,
                  fillColor: AppColors.field,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.border)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppColors.primary, width: 1.4)),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _busy ? null : _submitReview,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(46),
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(e.myReview != null ? 'Update' : 'Submit', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            ] else if (e.isJoined && !e.hasStarted) ...[
              const Divider(height: 24, color: AppColors.divider),
              const Text('You can review this event after it starts.',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            ],
          ],
        ),
      );

  /// [showDate]: in a series, which date the reviewer attended.
  Widget _reviewTile(EventReview r, {bool showDate = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Avatar(name: r.raterName, radius: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(r.raterName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                    ),
                    const SizedBox(width: 8),
                    Text(r.raterTypeLabel,
                        style: const TextStyle(color: AppColors.primary, fontSize: 11, fontWeight: FontWeight.w600)),
                  ]),
                  if (showDate && r.attendedDate != null)
                    Text('Attended ${DateFormat('EEE, d MMM').format(r.attendedDate!)}',
                        style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                  if (r.review?.isNotEmpty == true) ...[
                    const SizedBox(height: 2),
                    Text(r.review!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.4)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            RatingBadge(value: r.rating.toDouble()),
          ],
        ),
      );

  Widget _hostCard(EventDetail e) => _card(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _CardTitle('About Host'),
            const SizedBox(height: 12),
            Row(
              children: [
                Avatar(name: e.host.name, photoUrl: e.host.photoUrl, radius: 26),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.host.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      if (e.host.service != null)
                        Text(e.host.service!, style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                      // The host sees their own saved address, as on My Profile; everyone else the
                      // neighbourhood and city.
                      if ((e.isHost ? e.host.fullAddress : null) ?? e.host.location case final where?)
                        Row(children: [
                          const Icon(Icons.location_on, size: 12, color: AppColors.textMuted),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(where,
                                maxLines: e.isHost ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                          ),
                        ]),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _card(Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: child,
      );

  Widget _error() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, size: 52, color: AppColors.textMuted),
              const SizedBox(height: 14),
              const Text("Couldn't load this event", style: TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 16),
              OutlinedButton(
                  onPressed: () => ref.invalidate(eventDetailProvider(widget.id)), child: const Text('Retry')),
            ],
          ),
        ),
      );
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: AppColors.ink));
}

/// `7:00 am - 8:00 am` from the event's start time + duration.
String _timeRange(EventDetail e) {
  if (e.startTime == null) return '';
  String fmt(DateTime d) => DateFormat('h:mm a').format(d).toLowerCase();
  final start = e.startTime!;
  if (e.durationMinutes != null && e.durationMinutes! > 0) {
    return '${fmt(start)} - ${fmt(start.add(Duration(minutes: e.durationMinutes!)))}';
  }
  return fmt(start);
}
