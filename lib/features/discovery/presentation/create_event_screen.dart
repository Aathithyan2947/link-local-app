import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../address/presentation/address_proof_gate.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../../core/config/app_config.dart';
import '../../../core/media/image_editor.dart';
import '../../../core/network/api_exception.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/validation/content_limits.dart';
import '../../../core/widgets/audience_picker.dart';
import '../../../core/widgets/input_formatters.dart';
import '../../address/presentation/widgets/place_search_field.dart';
import '../../profile/data/profile_repository.dart';
import '../data/event_detail_models.dart';
import '../discovery_repository.dart';
import '../event_lists_refresh.dart';
import 'event_detail_screen.dart';

/// Form to host a new event, edit one you already host when [event] is passed, or create a
/// child event of [childOf] (BUG-121).
/// Create uploads an optional cover image via /media then POSTs to /events and opens the
/// created event; edit PATCHes the existing event and pops back; a child event POSTs only
/// what may differ (who sees it, date, time, free/paid) to /events/:id/clone and opens it.
class CreateEventScreen extends ConsumerStatefulWidget {
  const CreateEventScreen({super.key, this.event, this.childOf});
  final EventDetail? event;
  final EventDetail? childOf;
  bool get isEdit => event != null;
  bool get isChild => childOf != null;

  @override
  ConsumerState<CreateEventScreen> createState() => _CreateEventScreenState();
}

class _CreateEventScreenState extends ConsumerState<CreateEventScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _location = TextEditingController();
  final _onlineLink = TextEditingController();
  final _price = TextEditingController();
  final _maxAttendees = TextEditingController();
  final _duration = TextEditingController(text: '60');

  /// Map position of the location when picked from place search; null when typed.
  PickedPlace? _place;
  final List<TextEditingController> _materials = [TextEditingController()];

  DateTime? _date;
  TimeOfDay? _time;
  String _mode = 'offline';
  bool _isPaid = false;
  /// "Post in" (BUG-115): who sees the event in their lists. There's no event design, so it
  /// follows Write a Post's.
  String _audience = defaultAudience;
  XFile? _image;
  String? _existingPhotoUrl;
  bool _submitting = false;
  /// The server's rejection of a field, shown under it until that field is edited.
  Map<String, String> _serverErrors = const {};
  // Date and time are pickers, not text fields, so their messages are kept here.
  String? _dateError;
  String? _timeError;

  /// What a child event can change; the rest stays as its main event has it.
  static const _childEditable = {'audience', 'date', 'startTime', 'isPaid', 'price'};

  /// Why [field] can't change, or null: a child event keeps its main event's details
  /// (`main_event`), and once people have joined the date, place and price stay put (`joined`).
  /// When editing, the server decides.
  String? _lockReason(String field) {
    if (widget.isChild) return _childEditable.contains(field) ? null : 'main_event';
    return widget.event?.lockedFields[field];
  }

  bool _locked(String field) => _lockReason(field) != null;

  @override
  void initState() {
    super.initState();
    final e = widget.event ?? widget.childOf;
    if (e == null) return;
    _title.text = e.title;
    _description.text = e.description ?? '';
    _location.text = e.location ?? '';
    if (e.latitude != null && e.longitude != null) {
      _place = PickedPlace(latitude: e.latitude!, longitude: e.longitude!, googlePlaceId: e.googlePlaceId);
    }
    _onlineLink.text = e.onlineLink ?? '';
    _price.text = e.price != null ? ContentLimits.priceText(e.price!) : '';
    _maxAttendees.text = e.maxAttendees?.toString() ?? '';
    _duration.text = e.durationMinutes?.toString() ?? '60';
    _date = e.date;
    _time = e.startTime != null ? TimeOfDay(hour: e.startTime!.hour, minute: e.startTime!.minute) : null;
    _mode = e.mode;
    _isPaid = e.isPaid;
    _audience = e.audience;
    _existingPhotoUrl = e.photoUrl;
    if (e.rawMaterials.isNotEmpty) {
      _materials
        ..clear()
        ..addAll(e.rawMaterials.map((m) => TextEditingController(text: m)));
    }
    // A child event is the same event on a new date: the host picks it. The time stays the main
    // event's (repeat sessions usually keep it) and can still be changed.
    if (widget.isChild) _date = null;
  }

  @override
  void dispose() {
    for (final c in [_title, _description, _location, _onlineLink, _price, _maxAttendees, _duration, ..._materials]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (picked == null) return;
    if (!mounted) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    final edited = await editPickedImageBytes(context, bytes);
    if (edited == null) return;
    final path = await writeEditedImageToTempFile(edited);
    setState(() => _image = XFile(path));
  }

  /// The picked date + time, as a local instant (the host is in the event's city).
  DateTime? get _startsAt => _date == null || _time == null
      ? null
      : DateTime(_date!.year, _date!.month, _date!.day, _time!.hour, _time!.minute);

  /// Only a new or rescheduled event has to start in the future — the server says the same, so
  /// editing the description of an event that has started still saves.
  bool get _startsInPast {
    final at = _startsAt;
    if (at == null) return false;
    final e = widget.event;
    if (e != null && e.date != null && e.startTime != null) {
      final was = DateTime(e.date!.year, e.date!.month, e.date!.day, e.startTime!.hour, e.startTime!.minute);
      if (was == at) return false;
    }
    return !at.isAfter(DateTime.now());
  }

  Future<void> _submit() async {
    setState(() {
      _serverErrors = const {};
      _dateError = _date == null ? 'Pick a date' : null;
      _timeError = _time == null
          ? 'Pick a start time'
          : (_startsInPast ? 'Start time must be in the future' : null);
    });
    final formOk = _formKey.currentState!.validate();
    if (!formOk || _dateError != null || _timeError != null) return;
    setState(() => _submitting = true);
    try {
      final repo = ref.read(discoveryRepositoryProvider);
      if (widget.isChild) {
        final id = await repo.cloneEvent(widget.childOf!.id, {
          'date': _date!.toIso8601String(),
          'startTime': '${_time!.hour.toString().padLeft(2, '0')}:${_time!.minute.toString().padLeft(2, '0')}',
          'audience': _audience,
          'isPaid': _isPaid,
          if (_isPaid && _price.text.trim().isNotEmpty) 'price': double.tryParse(_price.text.trim()),
        });
        if (!mounted) return;
        ref.invalidateEventLists();
        ref.invalidate(eventDetailProvider(widget.childOf!.id));
        Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => EventDetailScreen(id: id)));
        return;
      }
      String? photoUrl;
      if (_image != null) photoUrl = await repo.uploadImage(_image!.path, type: 'event');

      final materials = _materials.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();
      final data = {
        'title': _title.text.trim(),
        if (_description.text.trim().isNotEmpty) 'description': _description.text.trim(),
        'photoUrl': ?photoUrl,
        'date': _date!.toIso8601String(),
        'startTime': '${_time!.hour.toString().padLeft(2, '0')}:${_time!.minute.toString().padLeft(2, '0')}',
        if (_duration.text.trim().isNotEmpty) 'durationMinutes': int.tryParse(_duration.text.trim()),
        'mode': _mode,
        if (_mode == 'offline' && _location.text.trim().isNotEmpty) 'location': _location.text.trim(),
        // Sent explicitly (null included) so an edit that switches to typed text clears them.
        if (_mode == 'offline') ...{
          'latitude': _place?.latitude,
          'longitude': _place?.longitude,
          'googlePlaceId': _place?.googlePlaceId,
        },
        if (_mode == 'online' && _onlineLink.text.trim().isNotEmpty) 'onlineLink': _onlineLink.text.trim(),
        'isPaid': _isPaid,
        'audience': _audience,
        if (_isPaid && _price.text.trim().isNotEmpty) 'price': double.tryParse(_price.text.trim()),
        if (_maxAttendees.text.trim().isNotEmpty) 'maxAttendees': int.tryParse(_maxAttendees.text.trim()),
        if (materials.isNotEmpty) 'rawMaterials': materials,
      };

      if (widget.isEdit) {
        final id = widget.event!.id;
        await repo.updateEvent(id, data);
        if (!mounted) return;
        ref.invalidateEventLists();
        ref.invalidate(eventDetailProvider(id));
        await ref.read(eventDetailProvider(id).future);
        if (!mounted) return;
        Navigator.of(context).pop();
      } else {
        final id = await repo.createEvent(data);
        if (!mounted) return;
        ref.invalidateEventLists();
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => EventDetailScreen(id: id)),
        );
      }
    } catch (e) {
      if (!mounted) return;
      if (handleAddressProofError(context, ApiException.from(e), action: 'host an event')) return;
      _showSubmitError(e);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// A rejected field goes under that field; anything else says what the server said, not a
  /// generic "Could not create event" (BUG-074).
  void _showSubmitError(Object e) {
    final err = ApiException.from(e);
    final fields = err.fieldErrors;
    if (fields.isNotEmpty) {
      setState(() {
        _serverErrors = fields;
        _dateError = fields['date'];
        _timeError = fields['startTime'];
      });
      _formKey.currentState!.validate();
      // A field the form has no message spot for (or a locked one) still gets said.
      final unshown = fields.entries.where((f) => !_shownErrorFields.contains(f.key) || _locked(f.key));
      if (unshown.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(unshown.first.value)));
      }
      return;
    }
    final fallback = widget.isEdit ? 'Could not save event' : 'Could not create event';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(err.message == 'Something went wrong' ? fallback : err.message)),
    );
  }

  /// Server field errors the form shows under a field of its own.
  static const _shownErrorFields = {
    'title', 'description', 'date', 'startTime', 'durationMinutes', 'location', 'onlineLink', 'price',
    'maxAttendees', 'rawMaterials',
  };

  /// A locked field stays visible but greyed out and can't be touched.
  Widget _lockable(String field, Widget child) => _locked(field)
      ? KeyedSubtree(
          key: ValueKey('locked-$field'),
          child: AbsorbPointer(child: Opacity(opacity: 0.5, child: child)),
        )
      : child;

  /// Says why fields are greyed out: a child event, or people have joined.
  Widget? _lockNote() {
    final String text;
    if (widget.isChild) {
      text = 'A child event copies "${widget.childOf!.title}". You can change who sees it, the date, the time '
          'and the price.';
    } else if (widget.event?.lockedFields.containsValue('main_event') == true) {
      text = 'This is a child event: only who can see it, the date, the time and the price can be changed.';
    } else if (widget.event?.lockedFields.containsValue('joined') == true) {
      text = "People have joined, so the date, time, place and price can't be changed. Create a child event "
          'for a new date, or contact support.';
    } else {
      return null;
    }
    return Container(
      key: const ValueKey('lock-note'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.primarySurface, borderRadius: BorderRadius.circular(12)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.lock_outline, size: 18, color: AppColors.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13, height: 1.4, color: AppColors.ink))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = ref.watch(myProfileProvider).asData?.value.place;
    final lockNote = _lockNote();
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
          title: Text(widget.isChild ? 'Create a child event' : (widget.isEdit ? 'Edit Event' : 'Host an Event'))),
      body: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ?lockNote,
            Align(
              alignment: Alignment.centerLeft,
              child: AudiencePicker(
                label: 'Post in',
                value: _audience,
                options:
                    audienceOptions(building: place?.building, lane: place?.lane, area: place?.area, city: place?.city),
                onChanged: (v) => setState(() => _audience = v),
              ),
            ),
            const SizedBox(height: 12),
            _lockable('photoUrl', _imagePicker()),
            const SizedBox(height: 16),
            // Same rules and counters as Start a Group's name and description.
            _field(_title, 'Event title', serverKey: 'title',
                maxLength: ContentLimits.titleMax,
                formatters: [ContentLimits.titleInputFormatter],
                validator: (v) => ContentLimits.titleError('Event title', v)),
            const SizedBox(height: 12),
            _field(_description, 'Description', serverKey: 'description', maxLines: 3,
                maxLength: ContentLimits.description, validator: ContentLimits.descriptionError),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: _lockable('date', _dateField())),
              const SizedBox(width: 12),
              Expanded(child: _lockable('startTime', _timeField())),
            ]),
            const SizedBox(height: 12),
            _field(_duration, 'Duration (minutes)', serverKey: 'durationMinutes',
                keyboard: TextInputType.number, formatters: kIntegerInput, validator: ContentLimits.durationError),
            const SizedBox(height: 16),
            _lockable('mode', _modeSelector()),
            const SizedBox(height: 12),
            if (_mode == 'offline')
              _lockable(
                'location',
                PlaceSearchField(
                  controller: _location,
                  initiallyPinned: _place != null,
                  // Suggestions come from the host's own city.
                  cityId: ref.watch(myProfileProvider).asData?.value.cityId,
                  onChanged: (p) {
                    _place = p;
                    if (_serverErrors.containsKey('location')) {
                      setState(() => _serverErrors = {..._serverErrors}..remove('location'));
                    }
                  },
                  validator: (v) =>
                      _locked('location') ? null : _serverErrors['location'] ?? ContentLimits.locationError(v ?? ''),
                ),
              )
            else
              _field(_onlineLink, 'Online link', serverKey: 'onlineLink', keyboard: TextInputType.url,
                  validator: ContentLimits.onlineLinkError),
            const SizedBox(height: 16),
            _lockable(
              'isPaid',
              SwitchListTile.adaptive(
                key: const ValueKey('paid-switch'),
                contentPadding: EdgeInsets.zero,
                activeTrackColor: AppColors.primary,
                title: const Text('Paid event', style: TextStyle(fontWeight: FontWeight.w600)),
                value: _isPaid,
                onChanged: (v) => setState(() => _isPaid = v),
              ),
            ),
            if (_isPaid)
              _field(_price, 'Price (₹)', serverKey: 'price', keyboard: kDecimalKeyboard, formatters: kDecimalInput,
                  validator: (v) => ContentLimits.priceError(v, what: 'event')),
            const SizedBox(height: 12),
            _field(_maxAttendees, 'Max attendees (optional)', serverKey: 'maxAttendees',
                keyboard: TextInputType.number, formatters: kIntegerInput, validator: ContentLimits.maxAttendeesError),
            const SizedBox(height: 20),
            const Text('What to bring / Guidelines', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 8),
            _lockable(
              'rawMaterials',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ..._materials.asMap().entries.map((e) => _materialRow(e.key)),
                  if (_serverErrors['rawMaterials'] case final msg?)
                    Text(msg, style: const TextStyle(color: AppColors.error, fontSize: 12)),
                  // At most 20 items, the server's limit too.
                  if (_materials.length < ContentLimits.materialItems && !_locked('rawMaterials'))
                    TextButton.icon(
                      onPressed: () => setState(() => _materials.add(TextEditingController())),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add item'),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              onPressed: _submitting ? null : _submit,
              child: _submitting
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                  : Text(widget.isChild ? 'Create Child Event' : (widget.isEdit ? 'Save Changes' : 'Create Event')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _imagePicker() => GestureDetector(
        onTap: _pickImage,
        child: Container(
          height: 160,
          decoration: BoxDecoration(
            color: AppColors.field,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
            image: _image != null
                ? DecorationImage(image: FileImage(File(_image!.path)), fit: BoxFit.cover)
                : (_existingPhotoUrl != null
                    ? DecorationImage(image: NetworkImage(AppConfig.assetUrl(_existingPhotoUrl!)), fit: BoxFit.cover)
                    : null),
          ),
          child: (_image != null || _existingPhotoUrl != null)
              ? null
              : const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_photo_alternate_outlined, size: 34, color: AppColors.textMuted),
                      SizedBox(height: 6),
                      Text('Add a cover photo', style: TextStyle(color: AppColors.textMuted)),
                    ],
                  ),
                ),
        ),
      );

  /// A form field whose message comes from [validator] (the shared ContentLimits rules), or
  /// from the server for [serverKey] until the field is edited again. A locked field (see
  /// [_lockReason]) is greyed out and not checked: it can't be fixed here.
  Widget _field(TextEditingController c, String label,
      {required String serverKey,
      required String? Function(String) validator,
      int maxLines = 1,
      int? maxLength,
      TextInputType? keyboard,
      List<TextInputFormatter>? formatters}) {
    if (_locked(serverKey)) {
      return _lockable(serverKey, TextFormField(controller: c, maxLines: maxLines, decoration: InputDecoration(labelText: label)));
    }
    return TextFormField(
      controller: c,
      maxLines: maxLines,
      // With a limit, the field shows "12/80" under it and stops at the limit (BUG-071).
      maxLength: maxLength,
      keyboardType: keyboard,
      inputFormatters: formatters,
      decoration: InputDecoration(labelText: label, errorMaxLines: 3),
      onChanged: (_) {
        if (_serverErrors.containsKey(serverKey)) {
          setState(() => _serverErrors = {..._serverErrors}..remove(serverKey));
        }
      },
      validator: (v) => _serverErrors[serverKey] ?? validator(v ?? ''),
    );
  }

  Widget _dateField() => InkWell(
        onTap: () async {
          final now = DateTime.now();
          final picked = await showDatePicker(
            context: context,
            initialDate: _date ?? now,
            firstDate: now,
            lastDate: now.add(const Duration(days: 365)),
          );
          if (picked != null) {
            setState(() {
              _date = picked;
              _dateError = null;
              if (_timeError == 'Start time must be in the future') _timeError = null;
            });
          }
        },
        child: InputDecorator(
          decoration: InputDecoration(labelText: 'Date', errorText: _dateError, errorMaxLines: 2),
          child: Text(_date != null ? DateFormat('EEE, MMM d').format(_date!) : 'Select',
              style: TextStyle(color: _date != null ? AppColors.textPrimary : AppColors.textMuted)),
        ),
      );

  Widget _timeField() => InkWell(
        onTap: () async {
          final picked = await showTimePicker(context: context, initialTime: _time ?? TimeOfDay.now());
          if (picked != null) {
            setState(() {
              _time = picked;
              _timeError = null;
            });
          }
        },
        child: InputDecorator(
          decoration: InputDecoration(labelText: 'Start time', errorText: _timeError, errorMaxLines: 2),
          child: Text(_time != null ? _time!.format(context) : 'Select',
              style: TextStyle(color: _time != null ? AppColors.textPrimary : AppColors.textMuted)),
        ),
      );

  Widget _modeSelector() => Row(
        children: [
          for (final m in const ['offline', 'online'])
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 10),
                child: ChoiceChip(
                  label: Text(m == 'offline' ? 'In person' : 'Online'),
                  selected: _mode == m,
                  onSelected: (_) => setState(() => _mode = m),
                  selectedColor: AppColors.primarySurface,
                  labelStyle: TextStyle(
                      color: _mode == m ? AppColors.primary : AppColors.textSecondary,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
      );

  Widget _materialRow(int i) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _materials[i],
                decoration: const InputDecoration(hintText: 'e.g. Yoga mat', isDense: true, errorMaxLines: 2),
                validator: (v) => _locked('rawMaterials') ? null : ContentLimits.materialError(v ?? ''),
              ),
            ),
            if (_materials.length > 1 && !_locked('rawMaterials'))
              IconButton(
                icon: const Icon(Icons.remove_circle_outline, color: AppColors.textMuted),
                onPressed: () => setState(() {
                  _materials[i].dispose();
                  _materials.removeAt(i);
                }),
              ),
          ],
        ),
      );
}
