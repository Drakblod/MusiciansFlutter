import '../widgets/band_map_disclaimer.dart';
import '../widgets/map_track.dart';
import '../widgets/request_management_gate.dart';
import '../utils/catalogue_loading.dart';
import '../utils/description_labels.dart';
import '../utils/sub_request_card_helper.dart';
import '../utils/substitute_role.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/band.dart';
import '../models/band_event.dart';
import '../config/feature_toggles.dart';
import '../data/skills_taxonomy.dart';
import '../models/sub_request.dart';
import '../models/canonical_location.dart';
import '../services/location_service.dart';
import '../widgets/location_picker_field.dart';
import '../utils/event_address_map.dart';
import '../utils/member_band_location.dart';
import '../models/user_profile.dart';
import '../providers/app_state.dart';
import '../services/route_observer.dart';
import '../theme/app_theme.dart';
import '../utils/band_event_presentation.dart';
import '../utils/date_parser.dart' show formatBandEventRsvpDate;
import '../utils/thousands_separator_input_formatter.dart';
import '../widgets/animated_tap_detector.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/authorized_band_gate.dart';
import '../widgets/searchable_category_multi_select_sheet.dart';
import '../utils/sub_request_map_target.dart';
import '../widgets/request_map_visibility_field.dart';

class ResponderItem {
  final String userId;
  final String name;
  final String instruments;
  final String location;

  ResponderItem({
    required this.userId,
    required this.name,
    required this.instruments,
    required this.location,
  });
}

class SubstituteSlotDraft {
  final String slotId;
  final String? eventId;
  final String? subRequestId;
  final SubRequest? performanceRequest;
  String instrument;
  String searchSource;
  Set<String> selectedFavoriteIds;
  String? replacedMemberId;
  String? replacedMemberName;
  String? rsvpStatus;
  bool get readyToPublish => status == 'draft' && (!isSuggested || isConfirmed);
  bool isSuggested;
  bool isConfirmed;
  String status;
  String? assignedUserId;
  String? assignedUserName;
  int? assignedAt;
  List<ResponderItem> candidates;
  bool isExpanded;
  bool isFavoritesListOpen;
  bool isAddFavoriteOpen;
  String addFavoriteQuery;

  SubstituteSlotDraft({
    required this.slotId,
    this.eventId,
    this.subRequestId,
    this.performanceRequest,
    required this.instrument,
    this.searchSource = 'search_all',
    Set<String>? selectedFavoriteIds,
    this.replacedMemberId,
    this.replacedMemberName,
    this.rsvpStatus,
    this.isSuggested = false,
    this.isConfirmed = false,
    this.status = 'draft',
    this.assignedUserId,
    this.assignedUserName,
    this.assignedAt,
    List<ResponderItem>? candidates,
    this.isExpanded = true,
    this.isFavoritesListOpen = false,
    this.isAddFavoriteOpen = false,
    this.addFavoriteQuery = '',
  })  : selectedFavoriteIds = selectedFavoriteIds ?? {},
        candidates = candidates ?? [];
}

class EventStaffingSection {
  final BandEvent event;
  final int sequence;
  final EventRehearsal? part;
  final bool existingOnly;
  // Only a local draft discriminator. The server binds a performance
  // to the published request ID. Keep long member IDs out of those keys.
  String get draftPrefix => part == null ? 'draft_${event.id ?? 'event'}_' : 'draft_s${sequence}_';
  final List<SubstituteSlotDraft> slots;
  bool showOnMapView;
  final MapTrackDraft track;
  int get draftCount => slots.where((slot) => slot.status == 'draft').length;
  final TextEditingController titleController;
  String? selectedEventType;
  final TextEditingController descriptionController;
  final TextEditingController locationController;
  final TextEditingController venueController;
  CanonicalLocation? canonicalLocation;
  CanonicalLocation? manualPin;

  CanonicalLocation? get currentPin {
    final pin = manualPin;
    return pin != null && locationController.text.trim() == pin.locationLabel ? pin : null;
  }

  // An older linked event can store street and city separately. Never
  // borrow the event's town after the organizer edits the street.
  String get previewAddress {
    final address = locationController.text.trim();
    final saved = part?.location ?? event.location;
    if (LocationService.eventAddressKey(address) != LocationService.eventAddressKey(saved) ||
        !RegExp(r"^[\p{L}\p{M} .'-]+\s+\d{1,5}\s?\p{L}?$", unicode: true).hasMatch(address)) {
      return address;
    }
    final town = LocationService.resolveRecruitmentCity(
      (part == null ? event.city : part!.city) ?? '',
    );
    return town == null ? address : '$address, ${town.locationLabel}';
  }

  void _invalidatePin() {
    if (manualPin != null && currentPin == null) manualPin = null;
  }

  DateTime selectedDate;
  TimeOfDay startTime;
  TimeOfDay endTime;

  EventStaffingSection({
    required this.event,
    required this.sequence,
    this.part,
    this.existingOnly = false,
    required this.slots,
    this.showOnMapView = false,
    MapTrackDraft? initialTrack,
    required this.titleController,
    this.selectedEventType,
    required this.descriptionController,
    required this.locationController,
    required this.venueController,
    this.canonicalLocation,
    required this.selectedDate,
    required this.startTime,
    required this.endTime,
  }) : track = initialTrack ?? MapTrackDraft() {
    locationController.addListener(_invalidatePin);
  }

  void dispose() {
    locationController.removeListener(_invalidatePin);
    titleController.dispose();
    descriptionController.dispose();
    locationController.dispose();
    venueController.dispose();
  }
}

class FindSubScreen extends StatelessWidget {
  final String? eventId;
  final String? bandId;
  final SubRequest? initialRequest;
  final ({String uid, MapTrackDraft track})? _bandAudio;
  final bool _ownEventPlace;
  final String? _scheduleItemId;

  const FindSubScreen({super.key, this.eventId, this.bandId, this.initialRequest})
      : _ownEventPlace = false,
        _bandAudio = null,
        _scheduleItemId = null;

  FindSubScreen.withBandAudio({
    super.key,
    required String bandId,
    required String uid,
    required MapTrackDraft track,
  }) : bandId = bandId,
       eventId = null,
       initialRequest = null,
       _ownEventPlace = false,
       _bandAudio = (uid: uid, track: track),
       _scheduleItemId = null;

  const FindSubScreen.forOwnEvent({
    super.key,
    required String bandId,
    required String eventId,
    String? scheduleItemId,
  })  : bandId = bandId,
        eventId = eventId,
        initialRequest = null,
        _scheduleItemId = scheduleItemId,
        _bandAudio = null,
        _ownEventPlace = true;

  @override
  Widget build(BuildContext context) {
    if (_ownEventPlace) {
      return _OwnEventSubstituteForm(
        bandId: bandId!, eventId: eventId!, scheduleItemId: _scheduleItemId,
      );
    }
    final audio = _bandAudio;
    if (audio != null && context.select<AppState, String?>((state) => state.currentUserId) != audio.uid) {
      return const GradientScaffold(body: NoBandState(staffing: true, managerRequired: true));
    }
    if (bandId != null && initialRequest?.bandId != null && bandId != initialRequest!.bandId) {
      return const GradientScaffold(body: NoBandState(staffing: true, managerRequired: true));
    }
    return AuthorizedBandGate(
      requestedBandId: bandId ?? initialRequest?.bandId, staffing: true,
      builder: (band) => _FindSubForm(
        eventId: eventId,
        bandId: band.id,
        bandName: band.name,
        bandLocation: MemberBandLocation.fromBand(band),
        hasMapPermission: band.hasMapPermission,
        initialTrack: band.hasMapPermission ? audio?.track : null,
        initialRequest: initialRequest,
      ),
    );
  }
}

/// Member entry point into the same server-owned publication flow. Only the
/// verified place is shown and the form offers no staffing management actions.
class _OwnEventSubstituteForm extends StatefulWidget {
  const _OwnEventSubstituteForm({
    required this.bandId,
    required this.eventId,
    this.scheduleItemId,
  });

  final String bandId;
  final String eventId;
  final String? scheduleItemId;

  @override
  State<_OwnEventSubstituteForm> createState() => _OwnEventSubstituteFormState();
}

class _OwnEventSubstituteFormState extends State<_OwnEventSubstituteForm> {
  late final AppState _appState;
  String? _uid;
  Map<String, dynamic>? _preview;
  Stream<String?>? _statusUpdates;
  String? _error;
  bool _isPublishing = false;
  bool _publicationConfirmed = false;
  bool _isLoading = true;

  bool get _isCurrent => mounted && _uid != null && _appState.currentUserId == _uid;

  @override
  void initState() {
    super.initState();
    _appState = context.read<AppState>();
    _uid = _appState.currentUserId;
    _loadPreview();
  }

  String _message(Object error) {
    if (error is FirebaseFunctionsException &&
        const {'permission-denied', 'failed-precondition', 'aborted'}.contains(error.code)) {
      return error.message ?? 'Your Event place could not be verified.';
    }
    return 'Could not load or publish this request. Try again.';
  }

  Future<void> _loadPreview() async {
    if (!_isCurrent) return;
    setState(() {
      _isLoading = true;
      _preview = null;
      _statusUpdates = null;
      _error = null;
    });
    try {
      final preview = await _appState.firebaseService.ownEventSubstituteRequestAsync(
        bandId: widget.bandId,
        eventId: widget.eventId,
        scheduleItemId: widget.scheduleItemId,
      );
      final requestId = preview['requestId'];
      if (preview['stamp'] is! String || requestId is! String) {
        throw StateError('Missing Event verification.');
      }
      if (!_isCurrent) return;
      setState(() {
        _preview = preview;
        _statusUpdates = _appState.firebaseService.watchOwnEventSubstituteStatus(
          requestId: requestId,
          bandId: widget.bandId,
          eventId: widget.eventId,
          scheduleItemId: widget.scheduleItemId,
        );
      });
    } catch (error) {
      if (_isCurrent) setState(() => _error = _message(error));
    } finally {
      if (_isCurrent) setState(() => _isLoading = false);
    }
  }

  Future<void> _publish(String stamp) async {
    if (!_isCurrent || _isPublishing) return;
    setState(() {
      _isPublishing = true;
      _error = null;
    });
    try {
      final result = await _appState.firebaseService.ownEventSubstituteRequestAsync(
        bandId: widget.bandId,
        eventId: widget.eventId,
        scheduleItemId: widget.scheduleItemId,
        stamp: stamp,
      );
      if (result['success'] != true) throw StateError('Missing publication confirmation.');
      if (!_isCurrent) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(result['alreadyPublished'] == true
            ? 'A substitute request for your place has already been published.'
            : 'Substitute request published.'),
      ));
      setState(() => _publicationConfirmed = true);
    } catch (error) {
      if (_isCurrent) {
        setState(() {
          _error = _message(error);
          if (error is FirebaseFunctionsException &&
              const {'permission-denied', 'failed-precondition'}.contains(error.code)) {
            _preview = null;
          }
        });
      }
    } finally {
      if (_isCurrent) setState(() => _isPublishing = false);
    }
  }

  Widget _buildRequestPublication(String stamp) {
    return StreamBuilder<String?>(
      stream: _statusUpdates,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Could not load the saved request status.'),
              TextButton(
                onPressed: _isPublishing ? null : _loadPreview,
                child: const Text('Retry'),
              ),
            ],
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Text('Loading request status…');
        }
        final status = snapshot.data;
        if (status != null) {
          final label = switch (status) {
            'published' || 'open' || 'active' => 'Open',
            'assigned' || 'filled' => 'Assigned',
            'closed' || 'cancelled' || 'canceled' || 'archived' => 'Closed',
            _ => null,
          };
          return Text(label == null
              ? 'The saved request status is unavailable.'
              : 'Request status: $label');
        }
        if (_publicationConfirmed) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Waiting for the saved request status.'),
              TextButton(onPressed: _loadPreview, child: const Text('Retry')),
            ],
          );
        }
        return FilledButton(
          onPressed: _isPublishing ? null : () => _publish(stamp),
          child: Text(_isPublishing ? 'Publishing…' : 'Publish Substitute Request'),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = context.watch<AppState>().currentUserId;
    final preview = _preview;
    String field(String key) => preview?[key] is String ? preview![key] as String : '';
    final place = formatBandEventVenueAddress(field('venue'), field('address'));
    return GradientScaffold(
      appBar: const CustomTopBar(title: 'Find a Substitute', showBack: true),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (uid == null || uid != _uid)
              const Text('Your session changed. Reopen the Event.')
            else if (_isLoading)
              const Center(child: CircularProgressIndicator())
            else ...[
              if (_error != null) Text(_error!),
              if (preview == null)
                TextButton(onPressed: _loadPreview, child: const Text('Retry'))
              else ...[
                Text(field('bandName'), style: Theme.of(context).textTheme.titleLarge),
                Text(field('title')),
                Text("Role / Instrument: ${field('role')}"),
                Text("Date & Time: ${field('date')}, ${field('startTime')}–${field('endTime')}"),
                if (field('eventType').isNotEmpty) Text("Event Type: ${field('eventType')}"),
                if (place != null) Text('$bandEventVenueAddressLabel: $place'),
                const SizedBox(height: 16),
                const Text(
                  'These details will appear in Find Gigs. A Bandleader or admin manages responses and assignments.',
                ),
                const SizedBox(height: 16),
                _buildRequestPublication(field('stamp')),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _FindSubForm extends StatefulWidget {
  final String? eventId;
  final String? bandId;
  final SubRequest? initialRequest;

  final bool hasMapPermission;
  final MapTrackDraft? initialTrack;
  final MemberBandLocation? bandLocation;
  final String? bandName;

  const _FindSubForm({
    required this.bandName,
    required this.bandLocation,
    required this.hasMapPermission,
    this.initialTrack,
    this.eventId,
    this.bandId,
    this.initialRequest,
  });

  @override
  State<_FindSubForm> createState() => _FindSubScreenState();
}

enum _FavoritesState { idle, loading, ready, failed }

class _FindSubScreenState extends State<_FindSubForm> {
  final _messageController = TextEditingController();
  final _locationController = TextEditingController();
  final _amountController = TextEditingController();
  final _payDetailsController = TextEditingController();
  final _newMemberDescriptionController = TextEditingController();
  final _newMemberLocationController = TextEditingController();
  CanonicalLocation? _newMemberCanonicalLocation;
  CanonicalLocation? _memberPin;
  MemberBandLocation? _memberBandLocation;
  bool get _followsBandLocation {
    final initial = widget.initialRequest;
    return initial == null || !initial.isNewMember || initial.usesBandMapAddress ||
        ((initial.city ?? '').trim().isEmpty && (initial.location ?? '').trim().isEmpty);
  }
  bool get _hasMemberCity => _newMemberCanonicalLocation?.precision == LocationPrecision.city &&
      _newMemberCanonicalLocation!.hasValidCoordinates;
  String? _existingRequestGroupId;
  String? _canonicalMultipleEventParentId;

  String _currentMode = 'substitute';
  String _selectedRequestType = 'Substitute';
  String _selectedNewMemberInstrument = 'Electric Guitar';
  String _newMemberSource = 'search_all';
  bool _showNewMemberOnMap = false;
  Set<String> _selectedNewMemberFavorites = {};
  bool _isNewMemberFavoritesOpen = false;
  bool _isNewMemberAddFavoriteOpen = false;
  String _newMemberAddFavoriteQuery = '';

  String _selectedOtherInstrument = 'DJ';
  String _otherSource = 'search_all';
  bool _showOtherOnMap = false;
  Set<String> _selectedOtherFavorites = {};
  bool _isOtherFavoritesOpen = false;
  bool _isOtherAddFavoriteOpen = false;
  String _otherAddFavoriteQuery = '';

  DateTime _selectedDate = DateTime.now().add(const Duration(days: 4));
  TimeOfDay _startTime = const TimeOfDay(hour: 18, minute: 0);
  TimeOfDay _endTime = const TimeOfDay(hour: 21, minute: 0);
  bool _isPaid = false;
  int? get _paymentAmount => _isPaid
      ? ThousandsSeparatorInputFormatter.parse(_amountController.text)
      : null;
  bool _isSubmitting = false;
  String? _mapPublishError;
  late bool _hasMapPermission = widget.hasMapPermission;

  bool _openingBandSettings = false;

  bool _refreshMemberLocation(Band band) {
    if (!_followsBandLocation) return false;
    final next = MemberBandLocation.fromBand(band);
    if (_memberBandLocation?.streetAddress == next?.streetAddress &&
        _memberBandLocation?.city.locationLabel == next?.city.locationLabel) {
      return false;
    }
    setState(() {
      _memberBandLocation = next;
      _newMemberCanonicalLocation = next?.city;
      _memberPin = null;
      _newMemberLocationController.text = next == null ? '' : '${next.city.locationLabel}, Sweden';
    });
    return true;
  }

  Future<void> _openBandSettings() async {
    if (_openingBandSettings || _isSubmitting) return;
    final state = context.read<AppState>();
    final uid = state.currentUserId;
    _openingBandSettings = true;
    try {
      final band = await state.resolveAuthorizedBand(widget.bandId, requireManager: true);
      if (!mounted || band == null || uid != state.currentUserId || _isSubmitting) return;
      await Navigator.of(context).pushNamed('/edit-band', arguments: band);
      if (!mounted || uid != state.currentUserId) return;
      final refreshed = await state.resolveAuthorizedBand(widget.bandId, requireManager: true);
      if (!mounted || refreshed == null || uid != state.currentUserId) return;
      setState(() => _hasMapPermission = refreshed.hasMapPermission);
      _refreshMemberLocation(refreshed);
    } catch (_) {
      if (mounted && uid == state.currentUserId) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not load band settings. Please try again.'),
        ));
      }
    } finally {
      _openingBandSettings = false;
    }
  }

  void _permissionMissing() {
    setState(() => _hasMapPermission = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: const Text(BandMapDisclaimer.guidance),
      action: SnackBarAction(label: 'Edit Band', onPressed: () {
        if (mounted) _openBandSettings();
      }),
    ));
  }

  Future<bool> _canPublish(AppState state, bool onMap, {bool newMember = false}) async {
    final band = await state.resolveAuthorizedBand(widget.bandId, requireManager: true);
    if (!mounted || band == null) return false;
    if (newMember && _refreshMemberLocation(band)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('The band location changed. Review the location and publish again.'),
      ));
      return false;
    }
    if (onMap && !band.hasMapPermission) {
      _permissionMissing();
      return false;
    }
    return true;
  }

  bool _isLoading = true;

  String? _staffingError;
  String? get _bandName => widget.bandName;
  _FavoritesState _favoritesState = _FavoritesState.idle;
  int? _activeBandSubCount;
  bool _activeBandCountFailed = false;
  int _activeBandCountGeneration = 0;
  List<UserProfile> _favorites = [];
  List<UserProfile> _allMusicianProfiles = [];
  List<EventStaffingSection> _eventSections = [];

  static Map<String, List<String>> get _allSkillsCategoryMap =>
      SkillsTaxonomy.categoryMapFor(SkillTaxonomyContext.findSub);

  List<UserProfile> _getFilteredFavoritesForInstrument(String? instrument) {
    if (instrument == null || instrument.trim().isEmpty) return _favorites;
    final instrumentLower = instrument.trim().toLowerCase();
    return _favorites.where((m) {
      final userTypeLower = (m.userType ?? '').trim().toLowerCase();
      final matchesUserType = userTypeLower.isNotEmpty && userTypeLower == instrumentLower;
      final matchesInstrument = m.instruments.any((i) => i.trim().toLowerCase() == instrumentLower);
      return matchesUserType || matchesInstrument;
    }).toList();
  }

  String _shortenTitle(String title, {int maxLength = 24}) {
    if (title.length <= maxLength) return title;
    return title.substring(0, maxLength - 3) + '...';
  }

  void _ensureFavoritesLoaded() {
    if (_favoritesState == _FavoritesState.idle) {
      unawaited(_loadFavoritesAndProfiles());
    }
  }

  Future<void> _loadFavoritesAndProfiles() async {
    if (_favoritesState == _FavoritesState.loading) return;
    setState(() => _favoritesState = _FavoritesState.loading);
    final scope = CatalogueScope(context.read<AppState>());
    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final favIds = await appState.firebaseService.getFavoriteUserIdsAsync();

      final List<UserProfile> loadedFavs = [];
      for (final id in favIds) {
        if (!mounted || !scope.current) return;
        final profile = await appState.firebaseService.getUserProfileAsync(id);
        if (profile != null) {
          loadedFavs.add(profile);
        }
      }

      if (!mounted || !scope.current) return;
      List<UserProfile> allProfiles = [];
      try {
        allProfiles = await appState.firebaseService.getAllUsersAsync();
      } catch (e) {
        debugPrint('Note: getAllUsersAsync not available or empty: ' + e.toString());
      }

      if (mounted && scope.current) {
        setState(() {
          _favoritesState = _FavoritesState.ready;
          _favorites = loadedFavs;
          _allMusicianProfiles = allProfiles;
        });
      }
    } catch (e) {
      if (mounted && scope.current) {
        setState(() => _favoritesState = _FavoritesState.failed);
      }
      debugPrint('Error loading favorites or profiles: ' + e.toString());
    } finally { scope.dispose(); }
  }

  @override
  void initState() {
    super.initState();
    // Only the locality belongs in a member request. Never copy a street
    // or a substitute's pin into the public recruitment fields.
    final initial = widget.initialRequest;
    final savedMember = initial != null && initial.isNewMember ? initial : null;
    // Keep an explicitly chosen city when reopening a city-only request.
    _memberBandLocation = _followsBandLocation ? widget.bandLocation : null;
    final city = savedMember?.city ?? savedMember?.location ?? '';
    _newMemberCanonicalLocation = _memberBandLocation?.city ?? LocationService.resolveEventCity(city);
    if (_newMemberCanonicalLocation == null && savedMember != null &&
        savedMember.locationPrecision == LocationPrecision.city &&
        LocationService.isValidCoordinate(savedMember.latitude, savedMember.longitude) &&
        city.trim().isNotEmpty) {
      _newMemberCanonicalLocation = CanonicalLocation.city(
        cityName: city, latitude: savedMember.latitude!, longitude: savedMember.longitude!,
      );
    }
    final savedPin = savedMember?.savedMemberPin;
    if (savedMember?.showOnMapView == true && savedPin != null &&
        savedPin.locationLabel == _newMemberCanonicalLocation?.locationLabel) {
      _memberPin = savedPin;
    }
    final label = _newMemberCanonicalLocation?.locationLabel ?? city;
    _newMemberLocationController.text = LocationService.resolveRecruitmentCity(label) != null
        ? '$label, Sweden' : label;
    if (widget.initialRequest != null) {
      final init = widget.initialRequest!;
      final reqTypeNorm = init.requestType?.trim().toLowerCase();
      final roleNorm = init.role?.trim().toLowerCase();

      if (init.isNewMember) {
        _selectedRequestType = 'New Member';
        _currentMode = 'new_member';
        _selectedNewMemberInstrument = (init.voicePart != null && init.voicePart!.isNotEmpty) ? init.voicePart! : 'Electric Guitar';
        _messageController.text = init.description ?? '';
        _newMemberDescriptionController.text = init.description ?? '';
        _newMemberSource = init.searchSource ?? 'search_all';
        _showNewMemberOnMap = init.showOnMapView ?? false;
        if (init.targetUserIds != null) {
          _selectedNewMemberFavorites = init.targetUserIds!.toSet();
        }
      } else if (reqTypeNorm == 'other' || (reqTypeNorm == null && roleNorm == 'other')) {
        _selectedRequestType = 'Other';
        _currentMode = 'other';
        _selectedOtherInstrument = (init.voicePart != null && init.voicePart!.isNotEmpty) ? init.voicePart! : 'DJ';
        _messageController.text = init.description ?? '';
        _otherSource = init.searchSource ?? 'search_all';
        _showOtherOnMap = init.showOnMapView ?? false;
        if (init.targetUserIds != null) {
          _selectedOtherFavorites = init.targetUserIds!.toSet();
        }
        _isPaid = init.isPaid;
        if (init.payAmount != null) {
          _amountController.text = ThousandsSeparatorInputFormatter.format(init.payAmount);
        }
        if (init.payDetails != null) {
          _payDetailsController.text = init.payDetails!;
        }
      } else {
        _selectedRequestType = 'Substitute';
        _currentMode = 'substitute';
        _messageController.text = init.description ?? '';
        _isPaid = init.isPaid;
        if (init.payAmount != null) {
          _amountController.text = ThousandsSeparatorInputFormatter.format(init.payAmount);
        }
        if (init.payDetails != null) {
          _payDetailsController.text = init.payDetails!;
        }
      }
    }
    _loadDataAsync();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _locationController.dispose();
    _amountController.dispose();
    _payDetailsController.dispose();
    _newMemberDescriptionController.dispose();
    _newMemberLocationController.dispose();
    for (final section in _eventSections) {
      section.dispose();
    }
    super.dispose();
  }

  bool _loadingFinalized = false;

  Future<void> _chooseFinalizedEvent(AppState appState) async {
    final bandId = widget.bandId;
    final uid = appState.currentUserId;
    if (bandId == null || uid == null || _loadingFinalized) return;
    final activeBand = appState.activeBandId;
    bool current() => mounted && uid == appState.currentUserId &&
        activeBand == appState.activeBandId && bandId == widget.bandId;
    setState(() => _loadingFinalized = true);
    try {
      final events = await appState.firebaseService.getManagerBandEventsListAsync(bandId);
      if (!current()) return;
      final now = DateTime.now();
      // Same upcoming/finalized scope as Band Room → Events.
      final upcoming = events.where((event) {
        final start = DateTime.tryParse(event.startDateTime);
        final end = DateTime.tryParse(event.endDateTime) ?? start;
        return event.id?.isNotEmpty == true && start != null && end!.isAfter(now) &&
            (event.isLocked || !event.requireResponse);
      }).toList()
        ..sort((a, b) => DateTime.parse(a.startDateTime).compareTo(DateTime.parse(b.startDateTime)));
      if (upcoming.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No upcoming finalized events for this band.')),
        );
        return;
      }
      final id = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: AppTheme.cardBackground,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Choose a finalized event')),
              for (final event in upcoming)
                ListTile(
                  title: Text(event.title.trim().isEmpty ? event.eventType : event.title),
                  subtitle: Text(formatBandEventRsvpDate(event)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.pop(sheet, event.id),
                ),
            ],
          ),
        ),
      );
      if (!current() || id == null) return;
      // Use the event's saved staffing sections. Keep any unrelated draft intact.
      await Navigator.push(context, MaterialPageRoute<void>(
        builder: (_) => FindSubScreen(bandId: bandId, eventId: id),
      ));
      if (current()) await _refreshActiveBandRequestCount(appState, bandId);
    } catch (_) {
      if (current()) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load finalized events. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingFinalized = false);
    }
  }

  Future<void> _refreshActiveBandRequestCount(AppState appState, String bandId) async {
    if (!mounted || bandId != (widget.bandId ?? appState.activeBandId)) return;
    final uid = appState.currentUserId;
    final activeBandId = appState.activeBandId;
    final generation = ++_activeBandCountGeneration;
    bool current() => mounted &&
        generation == _activeBandCountGeneration &&
        uid == appState.currentUserId &&
        activeBandId == appState.activeBandId;
    if (uid == null) return;
    setState(() {
      _activeBandSubCount = null;
      _activeBandCountFailed = false;
    });
    try {
      final count = await loadActiveManageRequestCount(
        service: appState.firebaseService,
        userId: uid,
        bandId: bandId,
        isCurrent: current,
      );
      if (current()) setState(() {
        _activeBandSubCount = count;
        _activeBandCountFailed = count == null;
      });
    } catch (_) {
      if (current()) setState(() => _activeBandCountFailed = true);
    }
  }

  Future<List<SubRequest>> _loadStaffingRequests(
    AppState appState,
    String bandId,
    String eventId,
    BandEvent managerEvent,
  ) async {
    final service = appState.firebaseService;
    final uid = appState.currentUserId;
    final requests = [...await service.getSubRequestsForEventAsync(bandId, eventId)];
    bool current() => mounted && uid != null && appState.currentUserId == uid;
    if (!current()) return [];

    // Assigned requests leave the candidate feeds. Use the already-authorized
    // manager model to find the exact requests, including removed performances.
    if (!current()) return [];
    final known = requests.map((request) => request.subRequestId ?? request.id).toSet();
    for (final assignment in managerEvent.substituteAssignments.values) {
      final requestId = assignment.subRequestId;
      if (requestId == null || assignment.scheduleItemId == null || known.contains(requestId)) continue;
      try {
        final access = await service.authorizeRequestManagement(
          bandId: bandId, requestId: requestId, isCurrent: current,
        );
        final request = access.request;
        if (request != null && request.eventId == eventId &&
            request.scheduleItemId == assignment.scheduleItemId &&
            request.assignedUserId == assignment.assignedUserId) {
          requests.add(request);
          known.add(requestId);
        }
      } catch (_) {
        // A stale or inaccessible assignment does not hide the visible requests.
      }
      if (!current()) return [];
    }
    return requests;
  }

  Future<void> _loadDataAsync() async {
    setState(() {
      _isLoading = true;
      _staffingError = null;
    });
    final appState = Provider.of<AppState>(context, listen: false);

    // Existing requests can have preselected recipients. A blank form only
    // needs profiles when the user opens Favorites List.
    if (widget.initialRequest != null || (widget.eventId?.isNotEmpty ?? false)) {
      await _loadFavoritesAndProfiles();
      if (!mounted) return;
    }

    final effectiveBandId = widget.bandId ?? appState.activeBandId;
    final effectiveEventId = widget.eventId;

    if (effectiveBandId != null && effectiveBandId.isNotEmpty) {
      unawaited(_refreshActiveBandRequestCount(appState, effectiveBandId));
    }

    if (effectiveBandId != null && effectiveBandId.isNotEmpty && effectiveEventId != null && effectiveEventId.isNotEmpty) {
      try {
          // Personal event projections only contain the viewer's own answers.
          final event = await appState.firebaseService
              .getManagerBandEventOnceAsync(effectiveBandId, effectiveEventId);
          if (!mounted) return;
          if (event == null) {
            // Existing requests may outlive their event. Keep management
            // available without generating new positions from missing data.
            final existing = await appState.firebaseService
                .getSubRequestsForEventAsync(effectiveBandId, effectiveEventId);
            if (existing.isEmpty) throw StateError('Manager RSVP data unavailable');
            final section = await _staffingSection(
              appState, BandEvent.fromJson(const {}, effectiveEventId),
              effectiveEventId, null, existing, const [], {}, 1, existingOnly: true,
            );
            if (!mounted) {
              section.dispose();
              return;
            }
            for (final previous in _eventSections) {
              previous.dispose();
            }
            setState(() {
              _eventSections = [section];
              _isLoading = false;
            });
            return;
          }
          List<BandEvent> relatedEvents = [];
          final allBandEvents = event.rehearsals.isNotEmpty && event.parentEventId == null
              ? <BandEvent>[]
              : await appState.firebaseService.getManagerBandEventsListAsync(effectiveBandId);
          final parentId = event.parentEventId;
          final currentId = event.id ?? effectiveEventId;
          final hasChildEvents = allBandEvents.any((e) => e.parentEventId == currentId);
          final isMulti = event.eventType.toLowerCase().contains('multiple') ||
              hasChildEvents ||
              (parentId != null && parentId.isNotEmpty);

          final effectiveParentId = (parentId != null && parentId.isNotEmpty)
              ? parentId
              : (isMulti ? currentId : null);

          _canonicalMultipleEventParentId = effectiveParentId;

          if (effectiveParentId != null && effectiveParentId.isNotEmpty) {
            final explicitChildren = allBandEvents
                .where((e) => e.parentEventId == effectiveParentId)
                .toList();

            if (explicitChildren.isNotEmpty) {
              // The parent BandEvent is a group/header. Render only real playable child occurrences.
              relatedEvents = explicitChildren;
            } else {
              relatedEvents = allBandEvents
                  .where((e) => e.parentEventId == effectiveParentId || e.id == effectiveParentId)
                  .toList();
            }

            relatedEvents.sort((a, b) {
              final seqA = a.subEventSequence ?? 1;
              final seqB = b.subEventSequence ?? 1;
              return seqA.compareTo(seqB);
            });
          }

          if (relatedEvents.isEmpty) {
            relatedEvents = [event];
          }

          final sections = <EventStaffingSection>[];
          final profiles = <String, UserProfile?>{};
          List<BandMember>? members;
          for (final ev in relatedEvents) {
            final evId = ev.id ?? effectiveEventId;
            final requests = await _loadStaffingRequests(appState, effectiveBandId, evId, ev);
            if (!mounted) return;
            final schedule = sortedBandEventSchedule(ev.rehearsals);
            final ids = bandEventRsvpScheduleIds(schedule);
            final covered = <String?>{};
            for (final part in schedule.isEmpty ? <EventRehearsal?>[null] : schedule) {
              if (part != null && (!ids.contains(part.id) || part.id != part.id.trim() ||
                  schedule.where((item) => item.id.trim() == part.id).length != 1 ||
                  RegExp(r'^\d+$').hasMatch(part.id))) {
                continue;
              }
              covered.add(part?.id);
              final matching = requests.where((r) => r.scheduleItemId == part?.id).toList();
              if (matching.isEmpty && ev.requireResponse) {
                members ??= await appState.firebaseService.getBandMembersAsync(effectiveBandId);
              }
              sections.add(await _staffingSection(
                appState, ev, evId, part, matching, members ?? const [], profiles,
                part == null ? ev.subEventSequence ?? sections.length + 1 : sections.length + 1,
              ));
            }
            // Keep earlier event-wide requests and removed dates manageable,
            // without treating them as a vacancy on another performance.
            final unmatched = requests.where((r) => !covered.contains(r.scheduleItemId)).toList();
            if (unmatched.isNotEmpty) {
              sections.add(await _staffingSection(
                appState, ev, evId, null, unmatched, const [], profiles,
                sections.length + 1, existingOnly: true,
              ));
            }
            if (schedule.isNotEmpty && covered.length != schedule.length) {
              _staffingError = 'A performance has no unique saved ID. Only verified dates can be staffed.';
            }
          }
          if (!mounted) {
            for (final section in sections) {
              section.dispose();
            }
            return;
          }
          for (final previous in _eventSections) {
            previous.dispose();
          }
          _eventSections = sections;
      } catch (e) {
        debugPrint('Error loading event staffing structure: ' + e.toString());
        if (!mounted) return;
        _staffingError = 'Could not load event details and RSVP answers. Please try again.';
        for (final previous in _eventSections) {
          previous.dispose();
        }
        _eventSections = [];
      }
    }

    if (_eventSections.isEmpty && _staffingError == null) {
      final isStandalone = (widget.eventId == null || widget.eventId!.isEmpty);
      final dummyEvent = BandEvent(
        id: widget.eventId,
        title: isStandalone ? '' : (_bandName ?? appState.activeBandName ?? ''),
        description: '',
        additionalNotes: '',
        eventType: isStandalone ? '' : 'Gig',
        location: isStandalone ? '' : _locationController.text.trim(),
        startDateTime: _selectedDate.toIso8601String(),
        endDateTime: _selectedDate.add(const Duration(hours: 3)).toIso8601String(),
        createdBy: appState.currentUserId ?? 'user',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        requireResponse: true,
      );

      final initialSlot = SubstituteSlotDraft(
        slotId: (widget.initialRequest?.slotId != null && widget.initialRequest!.slotId!.isNotEmpty) ? widget.initialRequest!.slotId! : 'draft_initial_0',
        eventId: widget.eventId,
        subRequestId: widget.initialRequest?.id ?? widget.initialRequest?.subRequestId,
        instrument: (widget.initialRequest?.voicePart != null && widget.initialRequest!.voicePart!.isNotEmpty) ? widget.initialRequest!.voicePart! : 'Electric Guitar',
        searchSource: widget.initialRequest?.searchSource ?? 'search_all',
        selectedFavoriteIds: widget.initialRequest?.targetUserIds != null
            ? widget.initialRequest!.targetUserIds!.toSet()
            : <String>{},
        status: widget.initialRequest?.status ?? 'draft',
        assignedUserId: widget.initialRequest?.assignedUserId,
        assignedUserName: widget.initialRequest?.assignedUserName,
        assignedAt: widget.initialRequest?.assignedAt,
        isExpanded: true,
      );

      final initialRequest = widget.initialRequest;
      final gigRequest = initialRequest?.isNewMember == false ? initialRequest : null;
      _eventSections = [
        EventStaffingSection(
          event: dummyEvent,
          sequence: 1,
          slots: [initialSlot],
          initialTrack: widget.initialTrack,
          showOnMapView: _selectedRequestType == 'Substitute' &&
              initialSlot.status == 'draft' &&
              (widget.initialTrack?.attached == true || gigRequest?.showOnMapView == true),
          titleController: TextEditingController(text: dummyEvent.title),
          selectedEventType: isStandalone ? null : (dummyEvent.eventType.isNotEmpty ? dummyEvent.eventType : null),
          descriptionController: TextEditingController(text: isStandalone ? '' : _messageController.text),
          locationController: TextEditingController(
            text: gigRequest?.location ?? dummyEvent.location,
          ),
          venueController: TextEditingController(text: gigRequest?.venue),
          selectedDate: _selectedDate,
          startTime: _startTime,
          endTime: _endTime,
        ),
      ];
    }

    if (mounted) setState(() => _isLoading = false);
  }

  Future<EventStaffingSection> _staffingSection(
    AppState appState,
    BandEvent ev,
    String evId,
    EventRehearsal? part,
    List<SubRequest> existingSubRequests,
    List<BandMember> bandMembers,
    Map<String, UserProfile?> profiles,
    int seq, {
    bool existingOnly = false,
  }) async {
    final List<SubstituteSlotDraft> slots = [];
    for (int sIdx = 0; sIdx < existingSubRequests.length; sIdx++) {
      final subReq = existingSubRequests[sIdx];
      if (subReq.status == 'draft' && _existingRequestGroupId == null && subReq.requestGroupId != null && subReq.requestGroupId!.isNotEmpty) {
        _existingRequestGroupId = subReq.requestGroupId;
      }
      if (sIdx == 0 && part == null && !existingOnly) {
        _isPaid = subReq.isPaid;
        if (subReq.payAmount != null) {
          _amountController.text = ThousandsSeparatorInputFormatter.format(subReq.payAmount);
        }
        if (subReq.payDetails != null && subReq.payDetails!.isNotEmpty) {
          _payDetailsController.text = subReq.payDetails!;
        }
      }

      final subVoicePart = (subReq.voicePart != null && subReq.voicePart!.isNotEmpty) ? subReq.voicePart! : 'Electric Guitar';
      final subSlotId = (subReq.slotId != null && subReq.slotId!.isNotEmpty) ? subReq.slotId! : ('slot_' + evId + '_' + sIdx.toString());

      final candidates = await _loadCandidatesForSubRequest(subReq);
      final targetFavIds = subReq.targetUserIds != null && subReq.targetUserIds!.isNotEmpty
          ? subReq.targetUserIds!.toSet()
          : <String>{};

      slots.add(
        SubstituteSlotDraft(
          slotId: subSlotId,
          eventId: evId,
          subRequestId: subReq.id ?? subReq.subRequestId,
          performanceRequest: subReq.scheduleItemId == null ? null : subReq,
          instrument: subVoicePart,
          replacedMemberId: subReq.replacedMemberId,
          replacedMemberName: subReq.replacedMemberName,
          searchSource: subReq.searchSource ?? 'search_all',
          selectedFavoriteIds: targetFavIds,
          status: subReq.status,
          assignedUserId: subReq.assignedUserId,
          assignedUserName: subReq.assignedUserName,
          assignedAt: subReq.assignedAt,
          candidates: candidates,
          isExpanded: true,
        ),
      );
    }

    if (slots.isEmpty) {
      final rsvpResponses = part == null
          ? ev.responses : ev.scheduleResponses[part.id] ?? const <String, EventResponse>{};

      if (ev.requireResponse && (part != null || rsvpResponses.isNotEmpty)) {
        for (final member in bandMembers) {
          final memberUserId = member.userId ?? '';
          if (memberUserId.isEmpty || !member.isActive ||
              ev.excludedMemberIds.contains(memberUserId)) continue;
          final response = classifyEventResponse(rsvpResponses[memberUserId]?.status);
          if (response == EventResponseStatus.yes) continue;
          final status = response == EventResponseStatus.uncertain ? 'UNCERTAIN' : 'NO ANSWER';
          if (!profiles.containsKey(memberUserId)) {
            profiles[memberUserId] = await appState.firebaseService.getUserProfileAsync(memberUserId);
          }
          final memberProf = profiles[memberUserId];
          final roleStr = member.role ?? '';
          final nicknameStr = member.nickname ?? '';
          final String instrument = (memberProf?.instruments.isNotEmpty ?? false)
              ? memberProf!.instruments.first
              : ((memberProf?.userType != null && memberProf!.userType!.isNotEmpty)
                  ? memberProf.userType!
                  : (roleStr.isNotEmpty && roleStr != 'Member' && roleStr != 'Leader' ? roleStr : 'Electric Guitar'));

          final isNo = response == EventResponseStatus.no;
          slots.add(
            SubstituteSlotDraft(
              slotId: part == null ? 'draft_${evId}_$memberUserId' : 'draft_s${seq}_${slots.length}',
              eventId: evId,
              instrument: instrument,
              replacedMemberId: memberUserId,
              replacedMemberName: (memberProf?.displayName != null && memberProf!.displayName!.isNotEmpty)
                  ? memberProf.displayName
                  : (nicknameStr.isNotEmpty ? nicknameStr : ('Musician ' + memberUserId)),
              searchSource: 'search_all',
              selectedFavoriteIds: <String>{},
              status: 'draft',
              rsvpStatus: isNo ? null : status,
              isSuggested: !isNo,
              isConfirmed: isNo,
              isExpanded: true,
            ),
          );
        }
      }

      if (slots.isEmpty && part == null) {
        final defaultInstrument = _suggestDefaultInstrument(ev, seq);
        slots.add(
          SubstituteSlotDraft(
            slotId: 'draft_' + evId + '_0',
            eventId: evId,
            instrument: defaultInstrument,
            searchSource: 'search_all',
            selectedFavoriteIds: <String>{},
            status: 'draft',
            isConfirmed: true,
            isExpanded: true,
          ),
        );
      }
    }


    final initial = widget.initialRequest;
    final matching = initial != null && !initial.isNewMember &&
        initial.eventId == evId && initial.scheduleItemId == part?.id ? initial : null;
    final start = DateTime.tryParse(ev.startDateTime)?.toLocal();
    final end = DateTime.tryParse(ev.endDateTime)?.toLocal();
    final title = part == null ? ev.title : bandEventScheduleItemTitle(part, ev.title) ?? ev.title;
    final type = part?.type ?? ev.eventType;
    final description = part?.description ?? (ev.description.isNotEmpty ? ev.description : ev.additionalNotes);
    final location = part?.location ?? matching?.location ?? ev.location;
    final venue = part?.venue ?? (matching == null ? ev.venue : matching.venue);
    TimeOfDay wallTime(String value) {
      final time = DateTime.parse('2000-01-01T$value');
      return TimeOfDay(hour: time.hour, minute: time.minute);
    }
    // Never opt new positions in based on a published role or a mixed set of drafts.
    final drafts = existingSubRequests.where((request) => request.status == 'draft');
    return EventStaffingSection(
      event: ev,
      showOnMapView: drafts.isNotEmpty && drafts.every((request) => request.showOnMapView == true),
      part: part,
      existingOnly: existingOnly,
      sequence: seq,
      slots: slots,
      titleController: TextEditingController(text: title),
      selectedEventType: type.isEmpty ? null : type,
      descriptionController: TextEditingController(text: description),
      locationController: TextEditingController(text: location),
      venueController: TextEditingController(text: venue),
      selectedDate: part != null ? DateTime.parse(part.date) : start ?? _selectedDate,
      startTime: part != null ? wallTime(part.startTime)
          : start == null ? _startTime : TimeOfDay.fromDateTime(start),
      endTime: part != null ? wallTime(part.endTime)
          : end == null ? _endTime : TimeOfDay.fromDateTime(end),
    );
  }

  String _suggestDefaultInstrument(BandEvent ev, int sequence) {
    return 'Electric Guitar';
  }

  Future<List<ResponderItem>> _loadCandidatesForSubRequest(SubRequest subReq) async {
    final subRequestId = subReq.id ?? subReq.subRequestId ?? '';
    if (subRequestId.isEmpty) return [];
    try {
      final appState = Provider.of<AppState>(context, listen: false);
      Map<String, dynamic> rawResponses = Map<String, dynamic>.from(subReq.responses);
      if (rawResponses.isEmpty) {
        rawResponses = await appState.firebaseService.getSubRequestResponsesAsync(subRequestId);
      }
      final List<ResponderItem> list = [];
      for (final entry in rawResponses.entries) {
        if (entry.value != true && entry.value != 1 && entry.value != 'true') continue;
        final userId = entry.key;
        final profile = await appState.firebaseService.getUserProfileAsync(userId);
        list.add(
          ResponderItem(
            userId: userId,
            name: profile?.displayName ?? profile?.nickname ?? 'Musician',
            instruments: profile?.instruments.join(', ') ?? 'Vocalist / Musician',
            location: profile?.location ?? 'Stockholm, Sweden',
          ),
        );
      }
      return list;
    } catch (e) {
      debugPrint('Error loading candidates: ' + e.toString());
      return [];
    }
  }

  void _addSubstituteToEvent(EventStaffingSection section) {
    setState(() {
      var newSlotIndex = section.slots.length;
      while (section.slots.any((slot) => slot.slotId == '${section.draftPrefix}$newSlotIndex')) {
        newSlotIndex++;
      }
      final defaultInstrument = 'Electric Guitar';

      section.slots.add(
        SubstituteSlotDraft(
          slotId: '${section.draftPrefix}$newSlotIndex',
          eventId: section.event.id ?? widget.eventId,
          instrument: defaultInstrument,
          searchSource: 'search_all',
          selectedFavoriteIds: <String>{},
          status: 'draft',
          isExpanded: true,
        ),
      );
    });
  }

  void _removeSlot(EventStaffingSection section, SubstituteSlotDraft slot) {
    setState(() {
      section.slots.remove(slot);
      if (section.draftCount == 0) {
        section.showOnMapView = false;
        section.track.clear();
      }
      if (section.part == null && section.slots.isEmpty && _eventSections.length == 1) {
        section.slots.add(
          SubstituteSlotDraft(
            slotId: 'draft_0',
            eventId: section.event.id,
            instrument: 'Electric Guitar',
            searchSource: 'search_all',
            selectedFavoriteIds: <String>{},
            status: 'draft',
          ),
        );
      }
    });
  }

  Future<void> _cancelPublishedSlot(EventStaffingSection section, SubstituteSlotDraft slot) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.cardBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2E2A4E), width: 1),
        ),
        title: Text('Cancel Substitute Request?', style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text('Are you sure you want to cancel this published substitute slot?', style: GoogleFonts.inter(color: AppTheme.textSecondary)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Keep', style: GoogleFonts.inter(color: Colors.white70))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Cancel Request', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final appState = Provider.of<AppState>(context, listen: false);
      final currentUserId = appState.currentUserId ?? '';
      final subRequestId = slot.subRequestId ?? slot.slotId;

      setState(() => _isLoading = true);
      try {
        await appState.firebaseService.deleteSubRequestAsync(currentUserId, subRequestId);
        if (!mounted) return;
        setState(() {
          section.slots.remove(slot);
        });
        final bandId = widget.bandId ?? appState.activeBandId;
        if (bandId != null) unawaited(_refreshActiveBandRequestCount(appState, bandId));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Substitute request cancelled.'), backgroundColor: AppTheme.success),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to cancel request. Please try again.'), backgroundColor: AppTheme.danger),
          );
        }
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _openInstrumentPicker(SubstituteSlotDraft slot) async {
    final selectedList = await SearchableCategoryMultiSelectSheet.show(
      context: context,
      title: 'Select Role / Instrument',
      categoryMap: _allSkillsCategoryMap,
      initialSelected: [slot.instrument],
      isSingleSelect: true,
      showBandleader: false,
      presentation: CategoryPickerPresentation.skillsHierarchy,
    );
    if (selectedList != null && selectedList.isNotEmpty) {
      setState(() {
        slot.instrument = selectedList.first;
        final matchingIds = _getFilteredFavoritesForInstrument(slot.instrument)
            .map((f) => f.userId)
            .where((id) => id != null && id.isNotEmpty)
            .cast<String>()
            .toSet();
        slot.selectedFavoriteIds = slot.selectedFavoriteIds.intersection(matchingIds);
      });
    }
  }

  void _showMissingGigAddress() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Please enter the gig address.'),
        backgroundColor: AppTheme.danger,
      ),
    );
  }

  CanonicalLocation? _substituteLocation(EventStaffingSection section) {
    final address = section.locationController.text.trim();
    if (address.isEmpty) return null;
    return _savedAddressLocation(section) ?? CanonicalLocation.unresolved(address);
  }

  CanonicalLocation? _savedAddressLocation(EventStaffingSection section) {
    final address = section.locationController.text.trim();
    if (address.isEmpty) return null;
    bool matches(String label) =>
        address.toLowerCase() == label.trim().toLowerCase();
    final selected = section.canonicalLocation;
    if (selected != null && selected.hasValidCoordinates &&
        matches(selected.locationLabel)) {
      return selected;
    }
    final part = section.part;
    if (part != null) {
      if (!matches(part.location) || part.locationPrecision == 'city' ||
          !LocationService.isValidCoordinate(part.latitude, part.longitude)) return null;
      return CanonicalLocation.exact(locationLabel: address,
          latitude: part.latitude!, longitude: part.longitude!);
    }
    final event = section.event;
    if (!matches(event.location) ||
        event.locationPrecision == 'city' ||
        !LocationService.isValidCoordinate(event.latitude, event.longitude)) {
      return null;
    }
    return CanonicalLocation.exact(locationLabel: address,
        latitude: event.latitude!, longitude: event.longitude!);
  }

  CanonicalLocation? _draftMapLocation(EventStaffingSection section, {bool cityOnly = false}) {
    final saved = cityOnly ? _newMemberCanonicalLocation : section.currentPin ?? _savedAddressLocation(section);
    if (cityOnly) {
      return saved != null && saved.precision == LocationPrecision.city && saved.hasValidCoordinates
          ? saved : null;
    }
    return SubRequestMapTarget.resolveLocation(
      address: section.locationController.text,
      latitude: saved?.latitude,
      longitude: saved?.longitude,
      cityPrecision: saved?.precision == LocationPrecision.city,
    );
  }

  Widget _formSectionHeading(String title) => Text(
    title,
    style: GoogleFonts.inter(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: Colors.white,
    ),
  );

  bool get _useBandStreet => _memberBandLocation?.streetAddress != null;

  Future<void> _pickMemberPin() async {
    final city = _newMemberCanonicalLocation;
    if (city == null || !_hasMemberCity || !_showNewMemberOnMap || !_hasMapPermission) return;
    final label = city.locationLabel;
    final pin = await showRequestMapPinPicker(
      context, label, initialPin: _memberPin, recruitment: true,
      preview: _memberPin == null && _useBandStreet && widget.bandId != null
          ? context.read<AppState>().firebaseService.previewRequestAddress(
              widget.bandId!, _memberBandLocation!.streetAddress!)
          : null,
    );
    if (!mounted || pin == null || !_showNewMemberOnMap ||
        city != _newMemberCanonicalLocation || _isSubmitting) return;
    setState(() => _memberPin = pin);
  }

  String get _memberMapHelp {
    if (_memberPin != null && _showNewMemberOnMap) {
      return 'Map View will show the exact spot you selected for this request. '
          'The listing will still show only the city.';
    }
    final city = _memberBandLocation?.city;
    if (city == null) {
      return !_hasMemberCity
          ? 'Confirm your city to show an approximate pin in Map View. No street address is shown.'
          : 'Map View will show an approximate city location.';
    }
    if (!_useBandStreet) {
      return 'Map View will show an approximate location in ${city.locationLabel}.';
    }
    return 'Map View may show this address or an approximate location in ${city.locationLabel}. '
        'The listing will only show the city.';
  }

  Widget _memberLocationSource(MemberBandLocation location) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(location.streetAddress == null ? 'Band city' : 'Official Band Address',
                style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textSecondary)),
            const SizedBox(height: 4),
            Text(location.streetAddress ?? '${location.city.locationLabel}, Sweden',
                style: GoogleFonts.inter(fontSize: 14, color: Colors.white)),
          ],
        ),
      ),
      TextButton(
        onPressed: _isSubmitting ? null : _openBandSettings,
        child: const Text('Edit Band'),
      ),
    ],
  );

  Widget _mapVisibilityHeading(EventStaffingSection section, {bool cityOnly = false}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: cityOnly
        ? MapPinLocationInfo(
            hasPin: _memberPin != null && _showNewMemberOnMap,
            memberDetails: _memberMapHelp,
          )
        : ValueListenableBuilder<TextEditingValue>(
            valueListenable: section.locationController,
            builder: (context, _, _) => MapPinLocationInfo(
              hasPin: (section.currentPin ?? _savedAddressLocation(section))?.precision ==
                  LocationPrecision.exact,
            ),
          ),
  );

  Widget _requestMapPreview(EventStaffingSection section) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: section.locationController,
        builder: (context, _, _) {
          final address = section.previewAddress;
          final point = section.currentPin ?? _savedAddressLocation(section) ??
              LocationService.resolveEventCity(address);
          return MapViewPreviewButton(
            location: point,
            address: address,
            bandId: widget.bandId,
            enabled: !_isSubmitting,
          );
        },
      );

  Widget _mapPinButton(EventStaffingSection section) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: section.locationController,
        builder: (context, value, _) {
          final address = value.text.trim();
          if (address.isEmpty) return const SizedBox.shrink();
          final saved = section.currentPin ?? _savedAddressLocation(section);
          final initial = saved?.precision == LocationPrecision.exact ? saved : null;
          return TextButton(
            onPressed: _isSubmitting ? null : () async {
              final bandId = widget.bandId ?? context.read<AppState>().activeBandId;
              final pin = await showRequestMapPinPicker(
                context, address, initialPin: initial,
                preview: initial == null && bandId != null && eventLocationMapUri(address) != null
                    ? context.read<AppState>().firebaseService.previewRequestAddress(bandId, address)
                    : null,
              );
              if (!mounted || pin == null || !_eventSections.contains(section) ||
                  section.locationController.text.trim() != address) {
                return;
              }
              setState(() {
                section.manualPin = pin;
                _mapPublishError = null;
              });
            },
            child: Text(MapPinLocationInfo.actionLabel(initial != null)),
          );
        },
      );

  Widget _mapVisibilityField(EventStaffingSection section, {
    required bool enabled,
    required ValueChanged<bool> onChanged,
    bool cityOnly = false,
    String? scopeLabel,
  }) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: cityOnly ? _newMemberLocationController : section.locationController,
    builder: (context, _, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RequestMapVisibilityField(
          enabled: enabled,
          location: cityOnly && enabled && _memberPin != null
              ? _memberPin
              : cityOnly && _useBandStreet ? null : _draftMapLocation(section, cityOnly: cityOnly),
          resolvesOnPublish: !cityOnly,
          cityOnly: cityOnly,
          scopeLabel: scopeLabel,
          onChanged: _isSubmitting ? null : (value) {
            setState(() => _mapPublishError = null);
            onChanged(value);
          },
        ),
        if (enabled && !_hasMapPermission) ...[
          const Text(BandMapDisclaimer.guidance),
          if (!cityOnly || _memberBandLocation == null)
            TextButton(
              onPressed: _isSubmitting ? null : _openBandSettings,
              child: const Text('Edit Band'),
            ),
        ],
      ],
    ),
  );

  bool _handleMapPublishError(Object error) {
    if (error is! FirebaseFunctionsException || error.details is! Map) return false;
    if ((error.details as Map)['reason'] == 'band-map-permission-required') {
      _permissionMissing();
      return true;
    }
    final message = switch ((error.details as Map)['reason']) {
      'map-address-unresolved' => 'Add or correct the locality in the address, or turn off map visibility to publish in the list.',
      _ => null,
    };
    if (message == null) return false;
    setState(() => _mapPublishError = message);
    return true;
  }

  Widget _buildMapPublishError() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      liveRegion: true,
      child: Text(_mapPublishError!, style: const TextStyle(color: AppTheme.danger)),
    ),
  );

  Future<void> _publishAllDraftRequests() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final effectiveBandId = widget.bandId ?? appState.activeBandId;

    for (final sec in _eventSections) {
      if (sec.existingOnly || !sec.slots.any((slot) => slot.readyToPublish)) continue;
      if (sec.selectedEventType == null || sec.selectedEventType!.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select an Event Type before publishing.'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
      final startMin = sec.startTime.hour * 60 + sec.startTime.minute;
      final endMin = sec.endTime.hour * 60 + sec.endTime.minute;
      if (endMin <= startMin) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('End time must be after start time.'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
    }

    if (_isSubmitting) return;
    final draftSlots = <SubstituteSlotDraft>{};
    for (final section in _eventSections) {
      for (final slot in section.slots) {
        if (!section.existingOnly && slot.readyToPublish) {
          if (slot.instrument.trim().isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Please select Role / Instrument before publishing.'),
                backgroundColor: AppTheme.danger,
              ),
            );
            return;
          }
          if (isBandleaderRole(slot.instrument)) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'BANDLEADER is unavailable for Substitute requests. Choose another Role / Instrument.',
                ),
                backgroundColor: AppTheme.danger,
              ),
            );
            return;
          }
          if (slot.searchSource == 'favorites' && slot.selectedFavoriteIds.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Please choose a favorite substitute or switch to Search All.'),
                backgroundColor: AppTheme.danger,
              ),
            );
            return;
          }
          draftSlots.add(slot);
        }
      }
    }

    if (draftSlots.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No draft substitute positions to publish.'), backgroundColor: Colors.orangeAccent),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _mapPublishError = null;
    });

    try {
      final now = DateTime.now();
      final safeBandId = (effectiveBandId ?? 'freelance').replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final parentOrEventId = _canonicalMultipleEventParentId ?? widget.eventId ?? 'event';
      final safeEventId = parentOrEventId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final groupId = _existingRequestGroupId ?? ('req_group_${safeBandId}_${safeEventId}_${now.millisecondsSinceEpoch}');
      final bandName = _bandName ?? appState.activeBandName ?? 'Freelance Gig';
      final pubId = 'pub_${groupId}_${now.millisecondsSinceEpoch}';

      final List<SubRequest> requestsToSave = [];
      final uid = appState.currentUserId;
      final onMap = _eventSections.any((section) =>
          section.showOnMapView && section.slots.any(draftSlots.contains));
      if (!await _canPublish(appState, onMap)) return;
      bool submittedTrack = false;

      for (final section in _eventSections) {
        if (section.existingOnly || !section.slots.any(draftSlots.contains)) continue;
        final evId = section.event.id ?? widget.eventId ?? 'freelance_event';
        final evTitle = section.titleController.text.trim().isNotEmpty
            ? section.titleController.text.trim()
            : (section.event.title.isNotEmpty ? section.event.title : bandName);
        final evType = (section.selectedEventType != null && section.selectedEventType!.trim().isNotEmpty)
            ? section.selectedEventType!.trim()
            : (section.event.eventType.isNotEmpty ? section.event.eventType : 'Gig');
        final descStr = section.descriptionController.text.trim();
        final dateStr = section.selectedDate.toIso8601String();
        final startTimeStr = (section.startTime.hour.toString().padLeft(2, '0') + ':' + section.startTime.minute.toString().padLeft(2, '0'));
        final endTimeStr = (section.endTime.hour.toString().padLeft(2, '0') + ':' + section.endTime.minute.toString().padLeft(2, '0'));

        final rawInputLoc = section.locationController.text.trim();
        final automatic = _substituteLocation(section);
        if (automatic == null) {
          _showMissingGigAddress();
          return;
        }

        final trackId = section.showOnMapView && section.track.attached
            ? await section.track.upload(
                appState.firebaseService,
                bandId: effectiveBandId ?? 'freelance',
              )
            : null;
        if (!mounted || uid != appState.currentUserId) return;
        submittedTrack |= trackId != null;
        for (final slot in section.slots) {
          if (!draftSlots.contains(slot)) continue;

          final manual = section.showOnMapView ? section.currentPin : null;
          final canonLoc = manual ?? automatic;
          final effectiveLocationLabel = canonLoc.locationLabel.trim().isNotEmpty
              ? canonLoc.locationLabel.trim()
              : rawInputLoc;
          final req = SubRequest(
            id: slot.subRequestId,
            subRequestId: slot.subRequestId,
            slotId: slot.slotId,
            eventId: evId,
            scheduleItemId: section.part?.id,
            bandId: effectiveBandId,
            bandName: bandName,
            role: 'Substitute',
            requestType: 'Substitute',
            eventType: evType,
            voicePart: slot.instrument,
            description: descStr,
            date: dateStr,
            startTime: startTimeStr,
            endTime: endTimeStr,
            location: effectiveLocationLabel,
            city: LocationService.extractCityLabel(effectiveLocationLabel),
            latitude: canonLoc.latitude,
            longitude: canonLoc.longitude,
            locationPrecision: canonLoc.hasValidCoordinates ? canonLoc.precision : null,
            placeId: canonLoc.placeId,
            locationStatus: canonLoc.status,
            showOnMapView: section.showOnMapView,
            isPaid: _isPaid,
            payAmount: _paymentAmount,
            currency: 'SEK',
            payDetails: _isPaid && _payDetailsController.text.trim().isNotEmpty ? _payDetailsController.text.trim() : null,
            searchSource: slot.searchSource,
            targetUserIds: slot.searchSource == 'favorites' ? slot.selectedFavoriteIds.toList() : null,
            status: 'published',
            replacedMemberId: slot.replacedMemberId,
            replacedMemberName: slot.replacedMemberName,
            requestGroupId: groupId,
            eventSequence: section.sequence,
            eventTitle: evTitle,
            createdAt: now.millisecondsSinceEpoch,
            extraFields: {
              'PublicationId': pubId,
              'eventType': evType,
              if (trackId != null) 'mapTrackId': trackId,
              if (section.showOnMapView && manual == null) 'resolveMapLocationOnPublish': true,
              if (section.venueController.text.trim().isNotEmpty)
                'venue': section.venueController.text.trim(),
            },
          );

          requestsToSave.add(req);
        }
      }

      if (!mounted || uid != appState.currentUserId) return;
      await appState.firebaseService.publishSubRequestGroupAsync(
        bandId: effectiveBandId,
        requestGroupId: groupId,
        requests: requestsToSave,
        bandName: bandName,
      );
      if (requestsToSave.any((request) => request.showOnMapView == true)) {
        appRouteObserver.didPublishEventOrMapRequest();
      }

      if (!mounted || uid != appState.currentUserId) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          action: SnackBarAction(label: 'Manage Requests', onPressed: () {
            if (!mounted || uid != appState.currentUserId) return;
            Navigator.pushNamed(context, '/sub-request-responses',
                arguments: {'bandId': effectiveBandId});
          }),
          content: Text('${requestsToSave.length} substitute position(s) published successfully!'
              '${submittedTrack ? ' Audio will be available after review.' : ''}'),
          backgroundColor: AppTheme.success,
        ),
      );

      await _loadDataAsync();
    } catch (e) {
      if (mounted && !_handleMapPublishError(e)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is MapTrackUploadError
              ? 'Audio upload failed. Retry or remove the audio before publishing.'
              : 'Failed to publish requests. Please try again.'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _assignCandidate(
    EventStaffingSection section,
    SubstituteSlotDraft slot,
    ResponderItem candidate,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.cardBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2E2A4E), width: 1),
        ),
        title: Text(
          'Confirm Assignment',
          style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Assign ' + candidate.name + ' as substitute for ' + slot.instrument + '? This will mark them as attending for this event position.',
          style: GoogleFonts.inter(color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: GoogleFonts.inter(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.success),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Assign Substitute', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (!mounted) return;
      final appState = Provider.of<AppState>(context, listen: false);
      final currentUserId = appState.currentUserId;
      final bandId = widget.bandId ?? appState.activeBandId ?? 'freelance';
      final eventId = slot.eventId ?? widget.eventId ?? '';
      final subRequestId = slot.subRequestId ?? slot.slotId;

      setState(() => _isLoading = true);
      try {
        if (currentUserId != null && subRequestId.isNotEmpty) {
          await appState.firebaseService.assignSubstituteCandidateAsync(
            subRequestId: subRequestId,
            candidateUserId: candidate.userId,
            bandId: bandId,
            eventId: eventId,
            roleOrInstrument: slot.instrument,
            candidateName: candidate.name,
            slotId: slot.slotId,
            replacedMemberId: slot.replacedMemberId,
            replacedMemberName: slot.replacedMemberName,
          );

          if (!mounted) return;
          setState(() {
            slot.status = 'assigned';
            slot.assignedUserId = candidate.userId;
            slot.assignedUserName = candidate.name;
            slot.assignedAt = DateTime.now().millisecondsSinceEpoch;
          });
          unawaited(_refreshActiveBandRequestCount(appState, bandId));

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(candidate.name + ' successfully assigned as substitute!'),
              backgroundColor: AppTheme.success,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to assign candidate. Please try again.'), backgroundColor: AppTheme.danger),
          );
        }
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _revokeAssignment(
    EventStaffingSection section,
    SubstituteSlotDraft slot,
  ) async {
    final candidateId = slot.assignedUserId;
    if (candidateId == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.cardBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2E2A4E), width: 1),
        ),
        title: Text(
          'Revoke Assignment?',
          style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: Text(
          slot.performanceRequest == null
              ? 'Reopen this position for other candidates? ${slot.assignedUserName ?? 'Musician'} will no longer be marked as assigned.'
              : 'Remove this substitute from the performance? The request can reopen if the performance is still available.',
          style: GoogleFonts.inter(color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: GoogleFonts.inter(color: Colors.white70)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Revoke', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      if (!mounted) return;
      final appState = Provider.of<AppState>(context, listen: false);
      final subRequestId = slot.subRequestId ?? slot.slotId;

      setState(() => _isLoading = true);
      try {
        await appState.firebaseService.revokeSubstituteAssignmentAsync(
          subRequestId: subRequestId,
          candidateUserId: candidateId,
          bandId: widget.bandId ?? appState.activeBandId ?? 'freelance',
          eventId: slot.eventId ?? widget.eventId ?? '',
          slotId: slot.slotId,
        );

        if (!mounted) return;
        if (slot.performanceRequest != null) {
          await _loadDataAsync();
        } else {
          setState(() {
            slot.status = 'published';
            slot.assignedUserId = null;
            slot.assignedUserName = null;
            slot.assignedAt = null;
          });
          final bandId = widget.bandId ?? appState.activeBandId;
          if (bandId != null) unawaited(_refreshActiveBandRequestCount(appState, bandId));
        }

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Assignment revoked.'), backgroundColor: AppTheme.success),
        );
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to revoke assignment. Please try again.'), backgroundColor: AppTheme.danger),
          );
        }
      } finally {
        if (mounted) setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final activeDraftSlots = _eventSections
        .where((section) => !section.existingOnly)
        .expand((section) => section.slots)
        .where((slot) => slot.readyToPublish)
        .toList();
    final isMultipleEvents = _eventSections.length > 1;

    final String publishButtonLabel;
    if (isMultipleEvents) {
      publishButtonLabel = 'PUBLISH MULTIPLE REQUEST';
    } else if (activeDraftSlots.length > 1) {
      publishButtonLabel = 'PUBLISH SUBSTITUTE REQUESTS (' + activeDraftSlots.length.toString() + ')';
    } else if (activeDraftSlots.length == 1) {
      publishButtonLabel = 'PUBLISH SUBSTITUTE REQUESTS (1)';
    } else {
      publishButtonLabel = 'PUBLISH SUBSTITUTE REQUESTS';
    }

    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'Find Musician',
        showBack: true,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
          : _eventSections.isEmpty
              ? Center(child: TextButton(onPressed: _loadDataAsync, child: Text(_staffingError ?? 'Retry')))
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                physics: const BouncingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'FIND MUSICIAN/VOCALIST',
                      style: GoogleFonts.outfit(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 16),

                    if (_bandName != null || appState.activeBandName != null) ...[
                      Text(
                        _bandName ?? appState.activeBandName!,
                        style: GoogleFonts.outfit(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryAccent,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    if (_activeBandCountFailed)
                      TextButton(
                        onPressed: () {
                          final bandId = widget.bandId ?? appState.activeBandId;
                          if (bandId != null) _refreshActiveBandRequestCount(appState, bandId);
                        },
                        child: const Text('Could not load active requests. Retry'),
                      )
                    else if (_activeBandSubCount == null)
                      const Text('Loading active requests…')
                    else if (_activeBandSubCount! > 0) ...[
                      RequestManagementGate(
                        hideWhenDenied: true,
                        bandId: widget.bandId ?? appState.activeBandId,
                        builder: (access) => Container(
                            margin: const EdgeInsets.only(bottom: 16),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1B1638),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.primaryAccent.withOpacity(0.4)),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: AppTheme.primaryAccent.withOpacity(0.2),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.people_outline_rounded,
                                    color: AppTheme.primaryAccent,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$_activeBandSubCount Active Request${_activeBandSubCount == 1 ? '' : 's'}',
                                        style: GoogleFonts.outfit(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Review applicants or manage active postings',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryAccent,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    elevation: 0,
                                  ),
                                  onPressed: () async {
                                    await Navigator.pushNamed(
                                      context,
                                      '/sub-request-responses',
                                      arguments: {'bandId': access.bandId},
                                    );
                                    if (mounted) {
                                      await _refreshActiveBandRequestCount(appState, access.bandId);
                                    }
                                  },
                                  child: Text(
                                    'Manage',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ),
                    ],

                    if (_staffingError != null)
                      Text(_staffingError!, style: const TextStyle(color: Colors.orangeAccent)),
                    if (_selectedRequestType == 'New Member' || _currentMode == 'new_member') ...[
                      _buildEventInformationCard(_eventSections.first, context),
                      const SizedBox(height: 24),
                      _buildPublishButton('PUBLISH NEW BAND MEMBER SEARCH', onPressed: _submitNewMemberRequest),
                      const SizedBox(height: 30),
                    ] else if (_selectedRequestType == 'Other' || _currentMode == 'other') ...[
                      ..._eventSections.map((sec) => _buildEventInformationCard(sec, context)),
                      _buildOtherView(context, appState),
                    ] else ...[
                      if (widget.eventId == null && widget.initialRequest == null && widget.bandId != null)
                        TextButton.icon(
                          onPressed: _loadingFinalized ? null : () => _chooseFinalizedEvent(appState),
                          icon: const Icon(Icons.event_available, size: 18),
                          label: Text(_loadingFinalized ? 'Loading events…' : 'Find a substitute for a finalized event'),
                        ),
                      for (final sec in _eventSections) ...[
                        if (!sec.existingOnly) _buildEventInformationCard(sec, context),
                        _buildSubstituteSectionCard(sec),
                      ],
                      if (_eventSections.any((sec) => !sec.existingOnly)) ...[
                        _buildPaidGigSection(),
                        const SizedBox(height: 24),
                        if (_mapPublishError != null) _buildMapPublishError(),
                        _buildPublishButton(publishButtonLabel),
                      ],
                      const SizedBox(height: 30),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  String _buildEventHeaderLabel(EventStaffingSection section) {
    if (section.existingOnly) return 'Existing requests outside the current schedule';
    final title = section.titleController.text.trim();
    final rawType = (section.selectedEventType != null && section.selectedEventType!.trim().isNotEmpty)
        ? section.selectedEventType!.trim()
        : (section.event.eventType.trim().isNotEmpty ? section.event.eventType.trim() : 'EVENT');
    final typeStr = rawType.toUpperCase();
    final hasMeaningfulTitle = title.isNotEmpty &&
        title.toLowerCase() != 'event' &&
        title.toLowerCase() != 'name of event';
    if (hasMeaningfulTitle) {
      return 'EVENT ' + section.sequence.toString() + ' - ' + typeStr + ': "' + title + '"';
    }
    return 'EVENT ' + section.sequence.toString() + ' - ' + typeStr;
  }

  Future<void> _pickDateForSection(EventStaffingSection section) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: section.selectedDate,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 730)),
      builder: (context, child) {
        return Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppTheme.primaryAccent,
              onPrimary: Colors.white,
              surface: Color(0xFF1E1A3A),
              onSurface: Colors.white,
            ),
            dialogBackgroundColor: const Color(0xFF16122B),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        section.selectedDate = picked;
      });
    }
  }

  Future<void> _pickTimeForSection(EventStaffingSection section, bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? section.startTime : section.endTime,
      builder: (context, child) {
        return Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppTheme.primaryAccent,
              onPrimary: Colors.white,
              surface: Color(0xFF1E1A3A),
              onSurface: Colors.white,
            ),
            dialogBackgroundColor: const Color(0xFF16122B),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          section.startTime = picked;
        } else {
          section.endTime = picked;
        }
      });
    }
  }

  Widget _buildRequestDescription(EventStaffingSection section) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          requestDescriptionLabel,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: section.descriptionController,
          maxLines: 2,
          style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(
            hintText: 'Add description',
            hintStyle: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 14),
            filled: true,
            fillColor: const Color(0xFF1E1A3A),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOtherRequestFields() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Other Request',
          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
        ),
        const SizedBox(height: 4),
        Text(
          'Producer, Sound Engineer, DJ, etc.',
          style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 16),

        Text(
          'Role / Instrument',
          style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: _openOtherInstrumentPicker,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1A3A),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF2E2A4E)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    _selectedOtherInstrument,
                    style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Icon(Icons.arrow_drop_down, color: AppTheme.primaryAccent),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEventInformationCard(EventStaffingSection section, BuildContext context) {
    final isNewMember = _selectedRequestType == 'New Member' || _currentMode == 'new_member';
    final isOther = _selectedRequestType == 'Other' || _currentMode == 'other';
    final isSubstitute = !isNewMember && !isOther;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((_eventSections.length > 1 || section.part != null) && !isNewMember)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF1A1635),
                borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _buildEventHeaderLabel(section),
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Request Type (always at the very top of the form)
                if (section.sequence == 1 && section.part == null) ...[
                  Text(
                    'Request Type',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: _selectedRequestType,
                    dropdownColor: const Color(0xFF1E1A3A),
                    style: GoogleFonts.inter(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF1E1A3A),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'Substitute',
                        child: Text('Substitute', style: TextStyle(color: Colors.white)),
                      ),
                      DropdownMenuItem(
                        value: 'New Member',
                        child: Text('New Band Member', style: TextStyle(color: Colors.white)),
                      ),
                      DropdownMenuItem(
                        value: 'Other',
                        child: Text('Other', style: TextStyle(color: Colors.white)),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null && val != _selectedRequestType) {
                        setState(() {
                          _selectedRequestType = val;
                          for (final section in _eventSections) {
                            section.manualPin = null;
                          }
                          if (val == 'Substitute') {
                            _currentMode = 'substitute';
                            // Changing to Substitute: invalidate city-level coordinates so they cannot be silently used as exact venue
                            for (final s in _eventSections) {
                              if (s.canonicalLocation != null && (s.canonicalLocation!.precision == LocationPrecision.city || !s.canonicalLocation!.hasValidCoordinates)) {
                                s.canonicalLocation = CanonicalLocation.unresolved(s.locationController.text);
                              }
                            }
                          } else if (val == 'New Member') {
                            _currentMode = 'new_member';
                          } else {
                            _currentMode = 'other';
                            for (final s in _eventSections) {
                              if (s.canonicalLocation != null && (s.canonicalLocation!.precision == LocationPrecision.city || !s.canonicalLocation!.hasValidCoordinates)) {
                                s.canonicalLocation = CanonicalLocation.unresolved(s.locationController.text);
                              }
                            }
                          }
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  if (isOther) ...[
                    _buildOtherRequestFields(),
                    const SizedBox(height: 14),
                  ],
                ],

                if (isNewMember) ...[
                  // 2. Role / Instrument
                  Text(
                    'Role / Instrument',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: _openNewMemberInstrumentPicker,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1A3A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF2E2A4E)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              _selectedNewMemberInstrument,
                              style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Icons.arrow_drop_down, color: AppTheme.primaryAccent),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  _buildRequestDescription(section),
                  const SizedBox(height: 14),

                  // Search Source
                  Text(
                    'Search Source',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            _ensureFavoritesLoaded();
                            setState(() {
                              if (_newMemberSource != 'favorites') {
                                _newMemberSource = 'favorites';
                                _isNewMemberFavoritesOpen = true;
                              } else {
                                _isNewMemberFavoritesOpen = !_isNewMemberFavoritesOpen;
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _newMemberSource == 'favorites'
                                  ? AppTheme.primaryAccent.withValues(alpha: 0.2)
                                  : const Color(0xFF1E1A3A),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _newMemberSource == 'favorites'
                                    ? AppTheme.primaryAccent
                                    : const Color(0xFF2E2A4E),
                              ),
                            ),
                            child: Center(
                              child: Text(
                                'Favorites List',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: _newMemberSource == 'favorites' ? Colors.white : AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: InkWell(
                          onTap: () {
                            setState(() {
                              _newMemberSource = 'search_all';
                              _isNewMemberFavoritesOpen = false;
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: _newMemberSource == 'search_all'
                                  ? AppTheme.primaryAccent.withValues(alpha: 0.2)
                                  : const Color(0xFF1E1A3A),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: _newMemberSource == 'search_all'
                                    ? AppTheme.primaryAccent
                                    : const Color(0xFF2E2A4E),
                              ),
                            ),
                            child: Center(
                              child: Text(
                                'Search All',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: _newMemberSource == 'search_all' ? Colors.white : AppTheme.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_newMemberSource == 'favorites' && _isNewMemberFavoritesOpen) ...[
                    const SizedBox(height: 10),
                    _buildFavoritesListPanel(
                      filterInstrument: _selectedNewMemberInstrument,
                      selectedIds: _selectedNewMemberFavorites,
                      onSelect: (uid, selected) {
                        setState(() {
                          if (selected) {
                            _selectedNewMemberFavorites.add(uid);
                          } else {
                            _selectedNewMemberFavorites.remove(uid);
                          }
                        });
                      },
                      onSelectAllFavorites: () {
                        setState(() {
                          final allFavIds = _getFilteredFavoritesForInstrument(_selectedNewMemberInstrument)
                              .map((f) => f.userId)
                              .where((id) => id != null && id.isNotEmpty)
                              .cast<String>()
                              .toSet();
                          _selectedNewMemberFavorites.addAll(allFavIds);
                        });
                      },
                      isAddFavoriteOpen: _isNewMemberAddFavoriteOpen,
                      onToggleAddFavorite: () {
                        setState(() {
                          _isNewMemberAddFavoriteOpen = !_isNewMemberAddFavoriteOpen;
                        });
                      },
                      addFavoriteQuery: _newMemberAddFavoriteQuery,
                      onAddFavoriteQueryChanged: (val) {
                        setState(() {
                          _newMemberAddFavoriteQuery = val;
                        });
                      },
                      onFavoriteAdded: () {
                        setState(() {
                          _isNewMemberFavoritesOpen = true;
                        });
                      },
                    ),
                  ],
                  const SizedBox(height: 14),

                  if (_memberBandLocation case final location?)
                    _memberLocationSource(location)
                  else
                    LocationPickerField(
                      wrapCitySuggestion: true,
                      key: ValueKey('location_picker_new_member_'),
                      controller: _newMemberLocationController,
                      initialLocation: _newMemberCanonicalLocation,
                      onLocationChanged: (loc) => setState(() {
                        if (!loc.hasValidCoordinates || loc.locationLabel != _newMemberCanonicalLocation?.locationLabel) {
                          _memberPin = null;
                        }
                        _newMemberCanonicalLocation = loc;
                      }),
                      cityPrecisionOnly: true,
                      label: 'City / Country',
                      hint: 'e.g. Solna, Sweden',
                      showMapConfirmation: false,
                    ),
                  _mapVisibilityField(section,
                    enabled: _showNewMemberOnMap,
                    onChanged: (value) => setState(() => _showNewMemberOnMap = value),
                    cityOnly: true,
                  ),
                  _mapVisibilityHeading(section, cityOnly: true),
                  if (FeatureToggles.enableMapView && _showNewMemberOnMap &&
                      _hasMapPermission && _hasMemberCity)
                    Wrap(children: [
                      MapViewPreviewButton(
                        location: _memberPin ?? _newMemberCanonicalLocation,
                        address: _memberBandLocation?.streetAddress,
                        bandId: widget.bandId,
                        enabled: !_isSubmitting,
                      ),
                      TextButton(
                        onPressed: _isSubmitting ? null : _pickMemberPin,
                        child: Text(MapPinLocationInfo.actionLabel(_memberPin != null)),
                      ),
                      if (_memberPin != null)
                        TextButton(
                          onPressed: _isSubmitting ? null : () => setState(() => _memberPin = null),
                          child: const Text('Use automatic location'),
                        ),
                    ]),
                ] else ...[
                  // For Substitute and Other:
                  // 2. Event Type
                  Text(
                    'Event Type',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: (section.selectedEventType != null && section.selectedEventType!.isNotEmpty) ? section.selectedEventType : null,
                    dropdownColor: const Color(0xFF1E1A3A),
                    style: GoogleFonts.inter(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                    hint: Text('Select Event Type', style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 14)),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: const Color(0xFF1E1A3A),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
                      ),
                    ),
                    items: () {
                      final types = List<String>.from(BandEvent.standardEventTypes);
                      if (section.selectedEventType != null &&
                          section.selectedEventType!.isNotEmpty &&
                          !types.contains(section.selectedEventType)) {
                        types.add(section.selectedEventType!);
                      }
                      return types.map((t) => DropdownMenuItem<String>(
                        value: t,
                        child: Text(t, style: GoogleFonts.inter(color: Colors.white, fontSize: 14), overflow: TextOverflow.ellipsis),
                      )).toList();
                    }(),
                    onChanged: section.part != null ? null : (val) {
                      setState(() {
                        section.selectedEventType = val;
                      });
                    },
                  ),
                  const SizedBox(height: 14),

                  if (isSubstitute) ...[
                    _buildRequestDescription(section),
                    const SizedBox(height: 14),
                  ],

                  // Date & Time
                  Text(
                    'Date & Time',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Column(
                    children: [
                      InkWell(
                        onTap: section.part != null ? null : () => _pickDateForSection(section),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E1A3A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF2E2A4E)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.calendar_today_rounded, color: AppTheme.primaryAccent, size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  DateFormat('EEEE, MMMM d, yyyy').format(section.selectedDate),
                                  style: GoogleFonts.inter(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w500),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: InkWell(
                              onTap: section.part != null ? null : () => _pickTimeForSection(section, true),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E1A3A),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF2E2A4E)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.access_time_rounded, color: AppTheme.primaryAccent, size: 18),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        section.startTime.format(context),
                                        style: GoogleFonts.inter(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: InkWell(
                              onTap: section.part != null ? null : () => _pickTimeForSection(section, false),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E1A3A),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFF2E2A4E)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.access_time_rounded, color: AppTheme.primaryAccent, size: 18),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        section.endTime.format(context),
                                        style: GoogleFonts.inter(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 4. Venue and gig address.
                  TextField(
                    controller: section.venueController,
                    decoration: InputDecoration(
                      labelText: 'Venue',
                      floatingLabelBehavior: isSubstitute
                          ? FloatingLabelBehavior.always
                          : FloatingLabelBehavior.auto,
                      hintText: isSubstitute ? 'Name of Venue (Optional)' : null,
                      helperText: isSubstitute ? null : 'Name of Venue (Optional)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  LocationPickerField(
                    wrapCitySuggestion: true,
                    key: ValueKey('location_picker_substitute_${section.part?.id ?? ''}'),
                    controller: section.locationController,
                    initialLocation: section.canonicalLocation,
                    onLocationChanged: (loc) => setState(() => section.canonicalLocation = loc),
                    label: 'Address',
                    hint: mapAddressHint,
                    hintMaxLines: mapAddressHintMaxLines,
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    addressTextOnly: !FeatureToggles.enableMapAuthoringInForms,
                  ),
                  if (isSubstitute && section.draftCount > 0) ...[
                    _mapVisibilityField(
                      section,
                      enabled: section.showOnMapView,
                      onChanged: (value) => setState(() => section.showOnMapView = value),
                      scopeLabel: section.draftCount > 1
                          ? 'Applies to all new positions for this date.'
                          : null,
                    ),
                    _mapVisibilityHeading(section),
                  ],
                  if (!isSubstitute && identical(section, _eventSections.first)) ...[
                    _mapVisibilityField(section,
                      enabled: _showOtherOnMap,
                      onChanged: (value) => setState(() => _showOtherOnMap = value),
                    ),
                    _mapVisibilityHeading(section),
                  ],
                  if (isSubstitute
                      ? section.draftCount > 0 && section.showOnMapView
                      : identical(section, _eventSections.first) && _showOtherOnMap)
                    _mapPinButton(section),
                  if (isSubstitute && _hasMapPermission && section.draftCount > 0 && section.showOnMapView &&
                      FeatureToggles.enableMapView)
                    MapTrackField(
                      key: ObjectKey(section.track),
                      draft: section.track,
                      enabled: !_isSubmitting,
                      checkSupport: () => context.read<AppState>().firebaseService.supportsMapTracks(),
                    ),
                  if (FeatureToggles.enableMapView)
                    _requestMapPreview(section),
                  if (isOther) ...[
                    const SizedBox(height: 14),
                    _buildRequestDescription(section),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubstituteSectionCard(EventStaffingSection section) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (section.existingOnly || _eventSections.length > 1)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                color: Color(0xFF1A1635),
                borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _buildEventHeaderLabel(section),
                      style: GoogleFonts.outfit(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(14.0),
            child: Column(
              children: [
                ...section.slots.asMap().entries.map((entry) {
                  final slotIdx = entry.key;
                  final slot = entry.value;
                  return _buildSlotCard(section, slot, slotIdx);
                }),

                const SizedBox(height: 8),

                if (!section.existingOnly) SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.primaryAccent,
                      side: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () => _addSubstituteToEvent(section),
                    child: Text(
                      section.slots.isEmpty ? '+ Add Substitute' : '+ Add another Substitute',
                      style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSlotCard(EventStaffingSection section, SubstituteSlotDraft slot, int slotIndex) {
    final isDraft = slot.status == 'draft';
    final bool isAssigned = slot.assignedUserId != null && slot.assignedUserId!.trim().isNotEmpty;
    final bool showSlotNumber = section.slots.length > 1;
    final performance = slot.performanceRequest;
    final performanceDate = performance == null ? null : formatSubRequestDateTime(
      date: performance.date,
      startTime: performance.startTime,
      endTime: performance.endTime,
    );

    // Resolve Chosen Substitute(s) name if favorite(s) are selected for this slot
    String? chosenSubstituteHeading;
    String? chosenSubstituteText;
    if (slot.selectedFavoriteIds.length == 1) {
      chosenSubstituteHeading = 'Chosen Substitute';
      final chosenId = slot.selectedFavoriteIds.first;
      final fav = _favorites.where((f) => f.userId == chosenId).firstOrNull ??
          _allMusicianProfiles.where((p) => p.userId == chosenId).firstOrNull;
      chosenSubstituteText = fav?.displayName ?? fav?.nickname ?? chosenId;
    } else if (slot.selectedFavoriteIds.length > 1) {
      chosenSubstituteHeading = 'Chosen Substitutes';
      final names = slot.selectedFavoriteIds.map((chosenId) {
        final fav = _favorites.where((f) => f.userId == chosenId).firstOrNull ??
            _allMusicianProfiles.where((p) => p.userId == chosenId).firstOrNull;
        return fav?.displayName ?? fav?.nickname ?? chosenId;
      }).toList();
      chosenSubstituteText = names.join(', ');
    }

    final slotContent = Padding(
      padding: const EdgeInsets.all(12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (performance != null) ...[
            Text(
              [performance.eventTitle, performanceDate]
                  .whereType<String>()
                  .where((text) => text.isNotEmpty)
                  .join(' · '),
              style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 8),
          ],
          // 1. Assigned substitute (Render ONLY when a substitute is actually assigned)
          if (isAssigned) ...[
            Text(
              'Assigned substitute',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.success.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.success.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Assigned: ' + (slot.assignedUserName ?? 'Musician'),
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => _revokeAssignment(section, slot),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Revoke',
                      style: GoogleFonts.inter(color: AppTheme.danger, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // 2. Replacing (Show only when replacedMemberName is present)
          if (slot.replacedMemberName != null && slot.replacedMemberName!.trim().isNotEmpty) ...[
            Text(
              'Replacing',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1A3A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF2E2A4E)),
              ),
              child: Text(
                slot.replacedMemberName!,
                style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
            const SizedBox(height: 12),
          ],

          // 3. Role / Instrument (Singular)
          InkWell(
            onTap: isDraft ? () => _openInstrumentPicker(slot) : null,
            borderRadius: BorderRadius.circular(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Role / Instrument',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1A3A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF2E2A4E)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          slot.instrument,
                          style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isDraft)
                        const Icon(Icons.arrow_drop_down, color: AppTheme.primaryAccent, size: 20),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Chosen Substitute / Chosen Substitutes (appears directly below Instrument/Skill when chosen)
          if (chosenSubstituteHeading != null && chosenSubstituteText != null && chosenSubstituteText.isNotEmpty) ...[
            const SizedBox(height: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chosenSubstituteHeading,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1A3A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF2E2A4E)),
                  ),
                  child: Text(
                    chosenSubstituteText,
                    style: GoogleFonts.inter(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),

          // 4. Source Selector (Favorites List | Search All - Favorites List on the left)
          if (isDraft) ...[
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () {
                      _ensureFavoritesLoaded();
                      setState(() {
                        if (slot.searchSource != 'favorites') {
                          slot.searchSource = 'favorites';
                          slot.isFavoritesListOpen = true;
                        } else {
                          slot.isFavoritesListOpen = !slot.isFavoritesListOpen;
                        }
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: slot.searchSource == 'favorites'
                            ? AppTheme.primaryAccent.withValues(alpha: 0.2)
                            : const Color(0xFF1E1A3A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: slot.searchSource == 'favorites'
                              ? AppTheme.primaryAccent
                              : const Color(0xFF2E2A4E),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          'Favorites List',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: slot.searchSource == 'favorites' ? Colors.white : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: () {
                      setState(() {
                        slot.searchSource = 'search_all';
                        slot.isFavoritesListOpen = false;
                      });
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: slot.searchSource == 'search_all'
                            ? AppTheme.primaryAccent.withValues(alpha: 0.2)
                            : const Color(0xFF1E1A3A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: slot.searchSource == 'search_all'
                              ? AppTheme.primaryAccent
                              : const Color(0xFF2E2A4E),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          'Search All',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: slot.searchSource == 'search_all' ? Colors.white : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (slot.searchSource == 'favorites' && slot.isFavoritesListOpen) ...[
              _buildFavoritesListPanel(
                filterInstrument: slot.instrument,
                selectedIds: slot.selectedFavoriteIds,
                onSelect: (uid, selected) {
                  setState(() {
                    if (selected) {
                      slot.selectedFavoriteIds.add(uid);
                    } else {
                      slot.selectedFavoriteIds.remove(uid);
                    }
                  });
                },
                onSelectAllFavorites: () {
                  setState(() {
                    final allIds = _getFilteredFavoritesForInstrument(slot.instrument)
                        .map((f) => f.userId)
                        .where((id) => id != null && id.isNotEmpty)
                        .cast<String>()
                        .toSet();
                    slot.selectedFavoriteIds.addAll(allIds);
                  });
                },
                isAddFavoriteOpen: slot.isAddFavoriteOpen,
                onToggleAddFavorite: () {
                  setState(() {
                    slot.isAddFavoriteOpen = !slot.isAddFavoriteOpen;
                  });
                },
                addFavoriteQuery: slot.addFavoriteQuery,
                onAddFavoriteQueryChanged: (val) {
                  setState(() {
                    slot.addFavoriteQuery = val;
                  });
                },
                onFavoriteAdded: () {
                  setState(() {
                    slot.isFavoritesListOpen = true;
                  });
                },
              ),
            ],
          ],

                  if (slot.isSuggested && !slot.isConfirmed) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.amber.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amber.withOpacity(0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'RSVP: ${slot.rsvpStatus ?? 'Uncertain'}. Explicitly confirm to publish this slot.',
                            style: GoogleFonts.inter(fontSize: 12, color: Colors.white70),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.amber[700],
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            onPressed: () {
                              setState(() {
                                slot.isConfirmed = true;
                              });
                            },
                            child: Text('CONFIRM & INCLUDE POSITION', style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
                          ),
                        ],
                      ),
                    ),
                  ],

                  if (!isAssigned && slot.candidates.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'CANDIDATES (' + slot.candidates.length.toString() + ')',
                      style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryAccent),
                    ),
                    const SizedBox(height: 6),
                    ...slot.candidates.map((cand) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E1A3A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF2E2A4E)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(cand.name, style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                                  Text(cand.instruments + ' · ' + cand.location, style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 11)),
                                ],
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryAccent,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              ),
                              onPressed: () => _assignCandidate(section, slot, cand),
                              child: Text('Assign', style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
                            ),
                          ],
                        ),
                      );
                    }),
                  ],

                  if (!isAssigned) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerRight,
                      child: isDraft
                        ? TextButton.icon(
                            onPressed: () => _removeSlot(section, slot),
                            icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger, size: 16),
                            label: Text('Remove Substitute', style: GoogleFonts.inter(color: AppTheme.danger, fontSize: 12)),
                          )
                        : TextButton.icon(
                            onPressed: () => _cancelPublishedSlot(section, slot),
                            icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger, size: 16),
                            label: Text('Cancel Slot Request', style: GoogleFonts.inter(color: AppTheme.danger, fontSize: 12)),
                          ),
                    ),
                  ],
                ],
              ),
            );

    final rawTitle = section.titleController.text.trim().isNotEmpty
        ? section.titleController.text.trim()
        : section.event.title.trim();
    final hasRealTitle = rawTitle.isNotEmpty &&
        rawTitle.toLowerCase() != 'event' &&
        rawTitle.toLowerCase() != 'name of event';
    final slotHeaderLabel = hasRealTitle
        ? 'SUBSTITUTE ${(slotIndex + 1)} - "$rawTitle"'
        : 'SUBSTITUTE ${(slotIndex + 1)}';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF16122C),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isAssigned
              ? AppTheme.success.withValues(alpha: 0.4)
              : (slot.isSuggested && !slot.isConfirmed
                  ? Colors.amber.withValues(alpha: 0.4)
                  : const Color(0xFF231F45)),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showSlotNumber) ...[
            // Slot Header
            InkWell(
              onTap: () {
                setState(() {
                  slot.isExpanded = !slot.isExpanded;
                });
              },
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        slotHeaderLabel,
                        style: GoogleFonts.outfit(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    _buildStatusBadge(slot),
                    const SizedBox(width: 6),
                    Icon(
                      slot.isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                      color: Colors.white70,
                    ),
                  ],
                ),
              ),
            ),
            if (slot.isExpanded) ...[
              const Divider(color: Color(0xFF231F45), height: 1),
              slotContent,
            ],
          ] else ...[
            slotContent,
          ],
        ],
      ),
    );
  }

  Widget _buildFavoritesListPanel({
    String? filterInstrument,
    required Set<String> selectedIds,
    required void Function(String uid, bool selected) onSelect,
    VoidCallback? onSelectAllFavorites,
    required bool isAddFavoriteOpen,
    required VoidCallback onToggleAddFavorite,
    required String addFavoriteQuery,
    required ValueChanged<String> onAddFavoriteQueryChanged,
    required VoidCallback onFavoriteAdded,
  }) {
    final appState = Provider.of<AppState>(context, listen: false);
    if (_favoritesState == _FavoritesState.loading) {
      return const Text('Loading favorites…', style: TextStyle(color: AppTheme.textSecondary));
    }
    if (_favoritesState == _FavoritesState.failed) {
      return TextButton(
        onPressed: _loadFavoritesAndProfiles,
        child: const Text('Could not load favorites. Retry'),
      );
    }
    final displayedFavorites = (filterInstrument != null && filterInstrument.trim().isNotEmpty)
        ? _getFilteredFavoritesForInstrument(filterInstrument)
        : _favorites;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1A3A),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2E2A4E)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Favorites List',
            style: GoogleFonts.outfit(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),

          if (_favorites.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No favorites yet. Use + Add Favorite(s) below to add musicians to your favorites.',
                style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary),
              ),
            )
          else if (displayedFavorites.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'No favorites saved for "$filterInstrument". Use + Add Favorite(s) below to add musicians to your favorites.',
                style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary),
              ),
            )
          else ...[
            if (onSelectAllFavorites != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: onSelectAllFavorites,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Select All',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.primaryAccent,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
            ...displayedFavorites.map((fav) {
              final uid = fav.userId ?? '';
              final isChecked = selectedIds.contains(uid);
              return CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: isChecked,
                activeColor: AppTheme.primaryAccent,
                checkColor: Colors.white,
                title: Text(
                  fav.displayName ?? fav.nickname ?? 'Musician',
                  style: GoogleFonts.inter(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                ),
                subtitle: Text(
                  fav.instruments.isNotEmpty ? fav.instruments.join(', ') : (fav.userType ?? ''),
                  style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 11),
                ),
                onChanged: (val) => onSelect(uid, val == true),
              );
            }),
          ],

          const SizedBox(height: 8),
          const Divider(color: Color(0xFF2E2A4E), height: 1),
          const SizedBox(height: 8),

          // + Add Favorite(s) control
          InkWell(
            onTap: onToggleAddFavorite,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.add_circle_outline_rounded, color: AppTheme.primaryAccent, size: 18),
                  const SizedBox(width: 6),
                  Text(
                    '+ Add Favorite(s)',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryAccent,
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (isAddFavoriteOpen) ...[
            const SizedBox(height: 8),
            TextField(
              onChanged: onAddFavoriteQueryChanged,
              style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search musicians to add as favorite...',
                hintStyle: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 13),
                prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.primaryAccent, size: 18),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFF16122C),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
                ),
              ),
            ),

            if (addFavoriteQuery.trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              Builder(
                builder: (context) {
                  final currentUserId = appState.currentUserId;
                  final existingFavIds = _favorites.map((f) => f.userId).toSet();
                  final query = addFavoriteQuery.trim().toLowerCase();

                  final results = _allMusicianProfiles.where((p) {
                    if (p.userId == null || p.userId == currentUserId) return false;
                    if (existingFavIds.contains(p.userId)) return false;
                    final name = (p.displayName ?? p.nickname ?? '').toLowerCase();
                    final uType = (p.userType ?? '').toLowerCase();
                    final insts = p.instruments.map((i) => i.toLowerCase()).toList();
                    return name.contains(query) || uType.contains(query) || insts.any((i) => i.contains(query));
                  }).toList();

                  if (results.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        'No matching musicians to add.',
                        style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                    );
                  }

                  return Container(
                    constraints: const BoxConstraints(maxHeight: 160),
                    decoration: BoxDecoration(
                      color: const Color(0xFF16122C),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF2E2A4E)),
                    ),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: results.length,
                      itemBuilder: (context, idx) {
                        final prof = results[idx];
                        return ListTile(
                          dense: true,
                          title: Text(
                            prof.displayName ?? prof.nickname ?? 'Musician',
                            style: GoogleFonts.inter(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            prof.instruments.join(', '),
                            style: GoogleFonts.inter(fontSize: 10, color: AppTheme.textSecondary),
                          ),
                          trailing: TextButton.icon(
                            icon: const Icon(Icons.star_rounded, color: AppTheme.primaryAccent, size: 18),
                            label: Text('Add', style: GoogleFonts.inter(color: AppTheme.primaryAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                            onPressed: () async {
                              try {
                                await appState.firebaseService.toggleFavoriteAsync(prof.userId!, true);
                                setState(() {
                                  if (!_favorites.any((f) => f.userId == prof.userId)) {
                                    _favorites.add(prof);
                                  }
                                  onFavoriteAdded();
                                });
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('${prof.displayName ?? 'Musician'} added to Favorites.'),
                                    backgroundColor: AppTheme.success,
                                  ),
                                );
                              } catch (e) {
                                if (!mounted) return;
                                ScaffoldMessenger.of(context).hideCurrentSnackBar();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Failed to add favorite. Please try again.'), backgroundColor: AppTheme.danger),
                                );
                              }
                            },
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildStatusBadge(SubstituteSlotDraft slot) {
    final bool isAssigned = slot.assignedUserId != null && slot.assignedUserId!.trim().isNotEmpty;
    if (isAssigned) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: AppTheme.success.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.success.withValues(alpha: 0.5)),
        ),
        child: Text(
          slot.assignedUserName != null ? (slot.assignedUserName! + ' assigned') : 'Assigned',
          style: GoogleFonts.inter(fontSize: 10, color: AppTheme.success, fontWeight: FontWeight.bold),
        ),
      );
    } else if (slot.status == 'published' || slot.status == 'assigned') {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: AppTheme.primaryAccent.withOpacity(0.2),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: AppTheme.primaryAccent.withOpacity(0.5)),
        ),
        child: Text(
          'Waiting for answers',
          style: GoogleFonts.inter(fontSize: 10, color: AppTheme.primaryAccent, fontWeight: FontWeight.bold),
        ),
      );
    } else if (slot.status == 'draft') {
      if (slot.isSuggested && !slot.isConfirmed) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: Colors.amber.withOpacity(0.2),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.amber.withOpacity(0.5)),
          ),
          child: Text(
            'Suggested (' + (slot.rsvpStatus ?? 'Uncertain') + ')',
            style: GoogleFonts.inter(fontSize: 10, color: Colors.amber, fontWeight: FontWeight.bold),
          ),
        );
      }
      return const SizedBox.shrink();
    } else {
      return const SizedBox.shrink();
    }
  }

  Widget _buildPaidGigSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2E2A4E), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _formSectionHeading('Paid Gig'),
              Switch(
                key: const ValueKey('paid-gig'),
                value: _isPaid,
                activeColor: AppTheme.primaryAccent,
                onChanged: (val) {
                  setState(() {
                    _isPaid = val;
                  });
                },
              ),
            ],
          ),
          if (_isPaid) ...[
            const SizedBox(height: 12),
            Text(
              'Payment',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _amountController,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                ThousandsSeparatorInputFormatter(),
              ],
              style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
              decoration: InputDecoration(
                prefixText: 'SEK ',
                prefixStyle: GoogleFonts.inter(
                  color: AppTheme.primaryAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
                hintText: 'e.g. 1.500',
                hintStyle: GoogleFonts.inter(color: Colors.white30),
                filled: true,
                fillColor: const Color(0xFF1E1A3A),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Payment Details',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _payDetailsController,
              maxLines: 3,
              style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'e.g. Travel expenses included, payment after invoice, hotel included',
                hintStyle: GoogleFonts.inter(color: Colors.white30),
                filled: true,
                fillColor: const Color(0xFF1E1A3A),
                contentPadding: const EdgeInsets.all(12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppTheme.primaryAccent, width: 1.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPublishButton(String publishButtonLabel, {VoidCallback? onPressed}) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primaryAccent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          elevation: 4,
        ),
        onPressed: _isSubmitting ? null : (onPressed ?? _publishAllDraftRequests),
        child: _isSubmitting
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
              )
            : Text(
                publishButtonLabel,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 0.5,
                ),
              ),
      ),
    );
  }

  Future<void> _openNewMemberInstrumentPicker() async {
    final selectedList = await SearchableCategoryMultiSelectSheet.show(
      context: context,
      title: 'Select Role / Instrument',
      categoryMap: _allSkillsCategoryMap,
      initialSelected: [_selectedNewMemberInstrument],
      isSingleSelect: true,
      presentation: CategoryPickerPresentation.skillsHierarchy,
    );
    if (selectedList != null && selectedList.isNotEmpty) {
      setState(() {
        _selectedNewMemberInstrument = selectedList.first;
        final matchingIds = _getFilteredFavoritesForInstrument(_selectedNewMemberInstrument)
            .map((f) => f.userId)
            .where((id) => id != null && id.isNotEmpty)
            .cast<String>()
            .toSet();
        _selectedNewMemberFavorites = _selectedNewMemberFavorites.intersection(matchingIds);
      });
    }
  }

  Future<void> _submitNewMemberRequest() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final effectiveBandId = widget.bandId ?? appState.activeBandId;

    if (_selectedNewMemberInstrument.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select Role / Instrument before publishing.'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    if (_newMemberSource == 'favorites' && _selectedNewMemberFavorites.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please choose a favorite candidate or switch to Search All.'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final sec = _eventSections.isNotEmpty ? _eventSections.first : null;
      final newMemberDesc = (sec != null && sec.descriptionController.text.trim().isNotEmpty)
          ? sec.descriptionController.text.trim()
          : _newMemberDescriptionController.text.trim();
      final effectiveCanon = _newMemberCanonicalLocation;
      // New Band Member strictly requires confirmed city-level location.
      // Exact venue coordinates from a previous selection or unconfirmed text must never be silently accepted.
      if (effectiveCanon == null || !effectiveCanon.hasValidCoordinates || effectiveCanon.precision != LocationPrecision.city) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please confirm a valid city or location before publishing.'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }

      double mLat = double.parse(effectiveCanon.latitude!.toStringAsFixed(1));
      double mLng = double.parse(effectiveCanon.longitude!.toStringAsFixed(1));
      LocationPrecision mPrec = LocationPrecision.city;
      String? mPlaceId; // Stale placeId and exact-address metadata are cleared for New Band Member
      LocationResolutionStatus mStatus = LocationResolutionStatus.resolved;
      final cleanCityLabel = LocationService.extractCityLabel(effectiveCanon.locationLabel);
      final finalLocLabel = cleanCityLabel.isNotEmpty ? cleanCityLabel : effectiveCanon.locationLabel;
      final effectiveBandName = _bandName ?? appState.activeBandName ?? 'Freelance Band';
      final now = DateTime.now();
      final groupId = 'req_group_member_${now.microsecondsSinceEpoch}';
      final pubId = 'pub_member_${now.microsecondsSinceEpoch}';

      final req = SubRequest(
        role: 'New Member',
        requestType: 'New Member',
        voicePart: _selectedNewMemberInstrument,
        description: newMemberDesc,
        date: null,
        startTime: null,
        endTime: null,
        location: finalLocLabel,
        city: cleanCityLabel.isNotEmpty ? cleanCityLabel : finalLocLabel,
        latitude: mLat,
        longitude: mLng,
        locationPrecision: mPrec,
        placeId: mPlaceId,
        locationStatus: mStatus,
        showOnMapView: _showNewMemberOnMap,
        bandId: effectiveBandId,
        bandName: effectiveBandName,
        eventId: null,
        eventTitle: effectiveBandName,
        searchSource: _newMemberSource,
        targetUserIds: _newMemberSource == 'favorites' ? _selectedNewMemberFavorites.toList() : null,
        status: 'published',
        requestGroupId: groupId,
        createdAt: now.millisecondsSinceEpoch,
        extraFields: {
          'PublicationId': pubId,
          if (_showNewMemberOnMap && _useBandStreet) 'useBandMapAddress': true,
          if (_showNewMemberOnMap && _memberPin != null &&
              _memberPin!.locationLabel == effectiveCanon.locationLabel)
            'memberMapPin': {
              'city': finalLocLabel,
              'latitude': _memberPin!.latitude,
              'longitude': _memberPin!.longitude,
            },
        },
      );

      if (!mounted || !await _canPublish(appState, _showNewMemberOnMap, newMember: true)) return;
      await appState.firebaseService.publishSubRequestGroupAsync(
        bandId: effectiveBandId,
        requestGroupId: groupId,
        requests: [req],
        bandName: effectiveBandName,
      );
      if (req.showOnMapView == true) {
        appRouteObserver.didPublishEventOrMapRequest();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('New band member request published!'), backgroundColor: AppTheme.success),
        );
      }
    } catch (e) {
      if (mounted && !_handleMapPublishError(e)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to publish. Please try again.'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Widget _buildOtherView(BuildContext context, AppState appState) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.cardBackground,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Search Source',
                style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        _ensureFavoritesLoaded();
                        setState(() {
                          if (_otherSource != 'favorites') {
                            _otherSource = 'favorites';
                            _isOtherFavoritesOpen = true;
                          } else {
                            _isOtherFavoritesOpen = !_isOtherFavoritesOpen;
                          }
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _otherSource == 'favorites'
                              ? AppTheme.primaryAccent.withValues(alpha: 0.2)
                              : const Color(0xFF1E1A3A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _otherSource == 'favorites'
                                ? AppTheme.primaryAccent
                                : const Color(0xFF2E2A4E),
                          ),
                        ),
                        child: Center(
                          child: Text(
                            'Favorites List',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: _otherSource == 'favorites' ? Colors.white : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          _otherSource = 'search_all';
                          _isOtherFavoritesOpen = false;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _otherSource == 'search_all'
                              ? AppTheme.primaryAccent.withValues(alpha: 0.2)
                              : const Color(0xFF1E1A3A),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _otherSource == 'search_all'
                                ? AppTheme.primaryAccent
                                : const Color(0xFF2E2A4E),
                          ),
                        ),
                        child: Center(
                          child: Text(
                            'Search All',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: _otherSource == 'search_all' ? Colors.white : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_otherSource == 'favorites' && _isOtherFavoritesOpen) ...[
                const SizedBox(height: 10),
                _buildFavoritesListPanel(
                  filterInstrument: _selectedOtherInstrument,
                  selectedIds: _selectedOtherFavorites,
                  onSelect: (uid, selected) {
                    setState(() {
                      if (selected) {
                        _selectedOtherFavorites.add(uid);
                      } else {
                        _selectedOtherFavorites.remove(uid);
                      }
                    });
                  },
                  onSelectAllFavorites: () {
                    setState(() {
                      final allFavIds = _getFilteredFavoritesForInstrument(_selectedOtherInstrument)
                          .map((f) => f.userId)
                          .where((id) => id != null && id.isNotEmpty)
                          .cast<String>()
                          .toSet();
                      _selectedOtherFavorites.addAll(allFavIds);
                    });
                  },
                  isAddFavoriteOpen: _isOtherAddFavoriteOpen,
                  onToggleAddFavorite: () {
                    setState(() {
                      _isOtherAddFavoriteOpen = !_isOtherAddFavoriteOpen;
                    });
                  },
                  addFavoriteQuery: _otherAddFavoriteQuery,
                  onAddFavoriteQueryChanged: (val) {
                    setState(() {
                      _otherAddFavoriteQuery = val;
                    });
                  },
                  onFavoriteAdded: () {
                    setState(() {
                      _isOtherFavoritesOpen = true;
                    });
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildPaidGigSection(),
        const SizedBox(height: 24),

        if (_mapPublishError != null) _buildMapPublishError(),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryAccent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: _isSubmitting ? null : _submitOtherRequest,
            child: _isSubmitting
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : Text(
                    'PUBLISH REQUEST',
                    style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
          ),
        ),
        const SizedBox(height: 30),
      ],
    );
  }

  Future<void> _openOtherInstrumentPicker() async {
    final selectedList = await SearchableCategoryMultiSelectSheet.show(
      context: context,
      title: 'Select Role / Instrument',
      categoryMap: _allSkillsCategoryMap,
      initialSelected: [_selectedOtherInstrument],
      isSingleSelect: true,
      presentation: CategoryPickerPresentation.skillsHierarchy,
    );
    if (selectedList != null && selectedList.isNotEmpty) {
      setState(() {
        _selectedOtherInstrument = selectedList.first;
        final matchingIds = _getFilteredFavoritesForInstrument(_selectedOtherInstrument)
            .map((f) => f.userId)
            .where((id) => id != null && id.isNotEmpty)
            .cast<String>()
            .toSet();
        _selectedOtherFavorites = _selectedOtherFavorites.intersection(matchingIds);
      });
    }
  }

  Future<void> _submitOtherRequest() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final effectiveBandId = widget.bandId ?? appState.activeBandId;

    if (_eventSections.isNotEmpty) {
      final sec = _eventSections.first;
      if (sec.selectedEventType == null || sec.selectedEventType!.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please select an Event Type before publishing.'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }

      final startMin = sec.startTime.hour * 60 + sec.startTime.minute;
      final endMin = sec.endTime.hour * 60 + sec.endTime.minute;
      if (endMin <= startMin) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('End time must be after start time.'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
    }

    if (_selectedOtherInstrument.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select Role / Instrument before publishing.'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    if (_otherSource == 'favorites' && _selectedOtherFavorites.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please choose a favorite candidate or switch to Search All.'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _mapPublishError = null;
    });

    try {
      final sec = _eventSections.isNotEmpty ? _eventSections.first : null;
      final locStr = sec?.locationController.text.trim() ?? '';
      if (sec == null || locStr.isEmpty) {
        _showMissingGigAddress();
        return;
      }
      final description = sec.descriptionController.text.trim();
      final descStr = description.isEmpty ? _messageController.text.trim() : description;
      final manual = _showOtherOnMap ? sec.currentPin : null;
      final oCanon = manual ?? _savedAddressLocation(sec) ?? CanonicalLocation.unresolved(locStr);
      final evType = sec.selectedEventType!.trim();
      final dateStr = sec.selectedDate.toIso8601String();
      final startTimeStr = '${sec.startTime.hour.toString().padLeft(2, '0')}:${sec.startTime.minute.toString().padLeft(2, '0')}';
      final endTimeStr = '${sec.endTime.hour.toString().padLeft(2, '0')}:${sec.endTime.minute.toString().padLeft(2, '0')}';
      final effectiveBandName = _bandName ?? appState.activeBandName ?? 'Freelance Gig';
      final evId = sec.event.id ?? widget.eventId;
      final title = sec.titleController.text.trim();
      final evTitle = title.isNotEmpty
          ? title
          : (sec.event.title.isNotEmpty ? sec.event.title : effectiveBandName);
      final now = DateTime.now();
      final groupId = 'req_group_other_${now.millisecondsSinceEpoch}';
      final pubId = 'pub_other_${now.millisecondsSinceEpoch}';

      final req = SubRequest(
        role: 'Other',
        requestType: 'Other',
        eventType: evType,
        voicePart: _selectedOtherInstrument,
        description: descStr,
        date: dateStr,
        startTime: startTimeStr,
        endTime: endTimeStr,
        location: locStr,
        latitude: oCanon.latitude,
        longitude: oCanon.longitude,
        locationPrecision: oCanon.hasValidCoordinates ? oCanon.precision : null,
        placeId: oCanon.placeId,
        locationStatus: oCanon.status,
        showOnMapView: _showOtherOnMap,
        bandId: effectiveBandId,
        bandName: effectiveBandName,
        eventId: evId,
        eventTitle: evTitle,
        isPaid: _isPaid,
        payAmount: _paymentAmount,
        currency: 'SEK',
        payDetails: _isPaid && _payDetailsController.text.trim().isNotEmpty ? _payDetailsController.text.trim() : null,
        searchSource: _otherSource,
        targetUserIds: _otherSource == 'favorites' ? _selectedOtherFavorites.toList() : null,
        status: 'published',
        requestGroupId: groupId,
        createdAt: now.millisecondsSinceEpoch,
        extraFields: {
          'eventType': evType,
          'PublicationId': pubId,
          if (_showOtherOnMap && manual == null) 'resolveMapLocationOnPublish': true,
          if (sec.venueController.text.trim().isNotEmpty)
            'venue': sec.venueController.text.trim(),
        },
      );

      if (!mounted || !await _canPublish(appState, _showOtherOnMap)) return;
      await appState.firebaseService.publishSubRequestGroupAsync(
        bandId: effectiveBandId,
        requestGroupId: groupId,
        requests: [req],
        bandName: effectiveBandName,
      );
      if (req.showOnMapView == true) {
        appRouteObserver.didPublishEventOrMapRequest();
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Request published successfully!'), backgroundColor: AppTheme.success),
        );
      }
    } catch (e) {
      if (mounted && !_handleMapPublishError(e)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to publish. Please try again.'), backgroundColor: AppTheme.danger),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }
}
