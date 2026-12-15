import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/location/place_session_token.dart';
import '../../../../core/theme/app_colors.dart';
import '../../data/address_models.dart';
import '../../data/address_repository.dart';

/// A place picked from search: its map position and Google id alongside the text.
class PickedPlace {
  const PickedPlace({required this.latitude, required this.longitude, this.googlePlaceId});
  final double latitude;
  final double longitude;
  final String? googlePlaceId;
}

/// A location text field with place search: suggestions from Google as the member types,
/// plus a "Use … as typed" row for spots Google doesn't know ("Tower B terrace"). An event's
/// place (Host an Event): anywhere in India, nearest [cityId] first, so "Vasai" is found from
/// Mumbai (BUG-122), with or without a city.
///
/// [controller] always holds the location text. [onChanged] reports the map position when a
/// suggestion is picked, and null once the text is typed or edited by hand — so a stale
/// position never outlives the text it belonged to. A line under the field says which it is
/// (BUG-122): pinned on the map, or saved as typed.
class PlaceSearchField extends ConsumerStatefulWidget {
  const PlaceSearchField({
    super.key,
    required this.controller,
    required this.cityId,
    required this.onChanged,
    this.label = 'Location',
    this.validator,
    this.initiallyPinned = false,
  });

  final TextEditingController controller;
  final int? cityId;
  final ValueChanged<PickedPlace?> onChanged;
  final String label;

  /// The text already has a map position (an event being edited).
  final bool initiallyPinned;

  /// Checked with the surrounding Form, like any other field.
  final FormFieldValidator<String>? validator;

  @override
  ConsumerState<PlaceSearchField> createState() => _PlaceSearchFieldState();
}

/// What the field's text is: nothing said yet, on the map, or text only.
enum _Capture { none, pinned, typed, notFound }

class _PlaceSearchFieldState extends ConsumerState<PlaceSearchField> {
  final _focus = FocusNode();
  final _fieldKey = GlobalKey();
  final _listKey = GlobalKey();
  Timer? _debounce;
  List<PlaceSuggestion> _suggestions = [];
  bool _searching = false;
  bool _open = false;
  int _seq = 0;
  String? _session;
  late _Capture _capture = widget.initiallyPinned ? _Capture.pinned : _Capture.none;

  /// The text as last set by a pick, so the listener can tell a pick from typing.
  String? _pickedText;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) setState(() => _open = false);
    });
  }

  /// The field sits mid-form, so its list opens where the keyboard is: scroll the list into
  /// view above it, without pushing the field itself off the top (BUG-122).
  void _revealList() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final list = _listKey.currentContext;
      if (!mounted || list == null || !_focus.hasFocus) return;
      await Scrollable.ensureVisible(list,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut);
      final field = _fieldKey.currentContext;
      if (!mounted || field == null || !field.mounted) return;
      await Scrollable.ensureVisible(field,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _onTyped(String text) {
    if (text == _pickedText) return;
    _pickedText = null;
    widget.onChanged(null); // hand-edited text no longer matches any picked position
    _debounce?.cancel();
    final term = text.trim();
    if (term.length < 3) {
      _seq++;
      setState(() {
        _suggestions = [];
        _searching = false;
        _open = term.isNotEmpty;
        _capture = _Capture.none;
      });
      if (_open) _revealList();
      return;
    }
    setState(() {
      _open = true;
      _capture = _Capture.none;
    });
    _revealList();
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(term));
  }

  Future<void> _search(String term) async {
    final seq = ++_seq;
    setState(() => _searching = true);
    List<PlaceSuggestion> results;
    try {
      results = await ref
          .read(addressRepositoryProvider)
          .autocomplete(term,
              sessionToken: _session ??= newPlaceSessionToken(), cityId: widget.cityId, venue: true);
    } catch (_) {
      results = []; // search is a convenience; typing still works
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _suggestions = results;
      _searching = false;
    });
    _revealList();
  }

  Future<void> _pick(PlaceSuggestion s) async {
    final session = _session;
    _session = null; // details closes the Google session
    final text = [s.primaryText, s.secondaryText].whereType<String>().where((t) => t.isNotEmpty).join(', ');
    _set(text);
    _focus.unfocus();
    PlaceAddress? place;
    try {
      place = await ref.read(addressRepositoryProvider).placeDetails(s.placeId, sessionToken: session);
    } catch (_) {
      place = null; // the text is kept; it just has no map position
    }
    if (!mounted || widget.controller.text != text) return;
    widget.onChanged(
      place == null
          ? null
          : PickedPlace(latitude: place.geo.latitude, longitude: place.geo.longitude, googlePlaceId: s.placeId),
    );
    setState(() => _capture = place == null ? _Capture.notFound : _Capture.pinned);
  }

  void _useAsTyped() {
    widget.onChanged(null);
    _focus.unfocus();
    setState(() {
      _open = false;
      _capture = _Capture.typed;
    });
  }

  void _set(String text) {
    _pickedText = text;
    _seq++;
    widget.controller.text = text;
    setState(() {
      _open = false;
      _suggestions = [];
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final typed = widget.controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: _fieldKey,
          controller: widget.controller,
          focusNode: _focus,
          onChanged: _onTyped,
          validator: widget.validator,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: widget.label,
            errorMaxLines: 2,
            helperMaxLines: 2,
            hintText: 'Search a place, or type it',
            helperText: switch (_capture) {
              _Capture.none => null,
              _Capture.pinned => 'Pinned on the map',
              _Capture.typed => 'Saved as typed, without a map pin',
              _Capture.notFound => "Couldn't find this place on the map. It's saved as typed.",
            },
            helperStyle: TextStyle(
              color: _capture == _Capture.pinned ? AppColors.primary : AppColors.textSecondary,
              fontSize: 12,
            ),
            suffixIcon: _capture == _Capture.pinned
                ? const Icon(Icons.where_to_vote_outlined, color: AppColors.primary, key: ValueKey('place-pinned'))
                : const Icon(Icons.search, color: AppColors.textMuted),
          ),
        ),
        if (_open && typed.isNotEmpty)
          // Part of the field's tap region, so tapping a suggestion doesn't count as tapping
          // away (which would close the list before the tap lands).
          TextFieldTapRegion(
            key: _listKey,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              // A Material (not a coloured box) so the rows' tap ripples show.
              child: Material(
                color: AppColors.surface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: const BorderSide(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_searching) const LinearProgressIndicator(minHeight: 2),
                    ..._suggestions.map(
                      (s) => ListTile(
                        dense: true,
                        leading: const Icon(Icons.place_outlined, color: AppColors.primary),
                        title: Text(s.primaryText, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: s.secondaryText == null
                            ? null
                            : Text(s.secondaryText!, maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => _pick(s),
                      ),
                    ),
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.edit_location_alt_outlined, color: AppColors.textSecondary),
                      title: Text('Use "$typed" as typed'),
                      onTap: _useAsTyped,
                    ),
                    // Google's terms require attribution wherever its suggestions show without a map.
                    if (_suggestions.isNotEmpty)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(0, 0, 12, 6),
                        child: Text(
                          'Powered by Google',
                          textAlign: TextAlign.right,
                          style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
