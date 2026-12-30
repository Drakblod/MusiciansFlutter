import '../widgets/user_safety_actions.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../widgets/open_event_address_button.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/band_event.dart';
import '../models/event_room.dart';
import '../models/user_profile.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/animated_tap_detector.dart';
import 'find_sub_screen.dart';
import 'event_room_chat_screen.dart';
import 'create_event_page.dart';
import 'event_results_page.dart';
import '../utils/date_parser.dart';
import '../utils/description_labels.dart';
import '../utils/rsvp_deadline_utils.dart';
import '../utils/band_event_presentation.dart';
import '../widgets/band_event_overview_card.dart';
import '../widgets/compact_recipient_details.dart';

class _EventScheduleItemModel {
  final int sequenceIndex; // 0 for main, 1..N for attached
  final bool isMain;
  final String? scheduleItemId;
  final String type;
  final String title;
  final String description;
  final String dateTime;
  final String location;
  final String venue;
  final String address;
  final String? status;
  final String? comment;

  String? get displayType => bandEventSpecificTypeLabel(type);
  String? get venueAddress => formatBandEventVenueAddress(venue, location);

  _EventScheduleItemModel({
    required this.sequenceIndex,
    required this.isMain,
    this.scheduleItemId,
    required this.type,
    required this.title,
    required this.description,
    required this.dateTime,
    required this.location,
    required this.venue,
    required this.address,
    this.status,
    this.comment,
  });
}

class EventDetailsPage extends StatefulWidget {
  final String bandId;
  final String eventId;
  final BandEvent? initialEvent;
  final String? initialScheduleItemId;
  final bool? isFromNewEvents;
  final DateTime Function()? clock;
  final String? notificationNotice;
  final String? notificationType;

  const EventDetailsPage({
    super.key,
    required this.bandId,
    required this.eventId,
    this.initialEvent,
    this.initialScheduleItemId,
    this.isFromNewEvents,
    this.clock,
    this.notificationNotice,
    this.notificationType,
  });

  @override
  State<EventDetailsPage> createState() => _EventDetailsPageState();
}

class _EventDetailsPageState extends State<EventDetailsPage> with WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  BandEvent? _event;
  Timer? _rsvpCloseTimer;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  bool _rsvpClosed(BandEvent event) =>
      event.hasRsvpTimeline &&
      RsvpDeadlineUtils.hasRsvpDeadlinePassed(event, nowMs: _now.millisecondsSinceEpoch);

  bool get _hasRsvpNotice => widget.notificationNotice != null &&
      (widget.notificationType == 'event_invite' || widget.notificationType == 'event_reminder');

  void _scheduleRsvpRefresh() {
    _rsvpCloseTimer?.cancel();
    final event = _event;
    if (event == null || !event.hasRsvpTimeline || event.isLocked) return;
    final delay = RsvpDeadlineUtils.refreshDelay(event,
      nowMs: _now.millisecondsSinceEpoch, countdown: _hasRsvpNotice);
    if (delay != null) _rsvpCloseTimer = Timer(delay, _refreshRsvp);
  }

  void _refreshRsvp() {
    if (!mounted || _event == null) return;
    _scheduleRsvpRefresh();
    setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshRsvp();
  }

  bool _eventResolved = false;
  StreamSubscription<BandEvent?>? _eventSubscription;
  Stream<bool?>? _roomClosed;
  String? _bandName;
  String? _ownBandMusicalRole;
  Map<String, UserProfile> _cachedProfiles = {};
  bool _canManageEvent = false;
  bool _managerCheckComplete = false;
  bool _showPersonalRsvp = false;
  bool _isActiveEventMember = false;
  AppState? _observedAppState;
  String? _observedUid;
  String? _observedBandId;
  bool _isDescriptionExpanded = false;

  // The null key is the legacy response on an event without a schedule.
  String? _expandedScheduleItemId;
  final Map<String?, String> _draftSelectedStatus = {};
  final Map<String?, TextEditingController> _draftCommentControllers = {};
  final Map<String?, String> _savedComments = {};
  final Set<String?> _savingItems = {};
  bool _hasInitializedExpansion = false;

  List<BandEvent> _linkedSubEvents = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The route argument is only an identity hint. Display data after the
    // exact authorized read model has arrived.
    _event = null;
    final appState = Provider.of<AppState>(context, listen: false);
    if (appState.activeBandId == widget.bandId &&
        appState.activeBandName != null &&
        appState.activeBandName!.trim().isNotEmpty) {
      _bandName = appState.activeBandName!.trim();
    }
    _subscribeToEvent();
    _loadMembersAndProfiles();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appState = Provider.of<AppState>(context, listen: false);
    if (identical(_observedAppState, appState)) {
      return;
    }
    _observedAppState?.removeListener(_onSessionChanged);
    _observedAppState = appState;
    _observedUid = appState.currentUserId;
    _observedBandId = appState.activeBandId;
    appState.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    final appState = _observedAppState;
    if (appState == null ||
        (appState.currentUserId == _observedUid &&
            appState.activeBandId == _observedBandId)) {
      return;
    }
    _eventSubscription?.cancel();
    _rsvpCloseTimer?.cancel();
    if (!mounted) return;
    for (final controller in _draftCommentControllers.values) {
      controller.dispose();
    }
    setState(() {
      _event = null;
      _eventResolved = true;
      _canManageEvent = false;
      _showPersonalRsvp = false;
      _managerCheckComplete = false;
      _isActiveEventMember = false;
      _ownBandMusicalRole = null;
      _cachedProfiles = {};
      _linkedSubEvents = [];
      _draftCommentControllers.clear();
      _draftSelectedStatus.clear();
      _savedComments.clear();
      _savingItems.clear();
      _expandedScheduleItemId = null;
      _hasInitializedExpansion = false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _observedAppState?.removeListener(_onSessionChanged);
    _eventSubscription?.cancel();
    _rsvpCloseTimer?.cancel();
    _scrollController.dispose();
    for (final controller in _draftCommentControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _subscribeToEvent() {
    final appState = Provider.of<AppState>(context, listen: false);
    final uid=appState.currentUserId;
    final selectedBand=appState.activeBandId;
    _eventSubscription = appState.firebaseService
        .subscribeToBandEvent(widget.bandId, widget.eventId)
        .listen((updatedEvent) {
      if (mounted) {
        final firstLoad = _event == null && updatedEvent != null;
        setState(() {
          if(appState.currentUserId!=uid || appState.activeBandId!=selectedBand){
            _event=null;
            _eventResolved=true;
            _canManageEvent=false;
          }else{
            final roomId = updatedEvent?.temporaryRoomId;
            if (roomId != _event?.temporaryRoomId) {
              _roomClosed = roomId == null || roomId.isEmpty ? null
                  : appState.firebaseService.watchEventRoomClosed(widget.bandId, roomId);
            }
            _event=updatedEvent;
            _eventResolved=true;
            if (updatedEvent != null) {
              _syncDraftState(updatedEvent);
            }
          }
        });
        _scheduleRsvpRefresh();
        if (firstLoad) {
          unawaited(_loadMembersAndProfiles());
          unawaited(_loadOwnBandMusicalRole(appState, uid, selectedBand));
        }
      }
    },onError:(_){
      if (mounted) {
        _rsvpCloseTimer?.cancel();
        setState(() {
          _event=null;_eventResolved=true;_canManageEvent=false;
        });
      }
    });
  }

  Future<void> _loadOwnBandMusicalRole(
    AppState appState,
    String? uid,
    String? selectedBand,
  ) async {
    if (uid == null) return;
    try {
      final role =
          await appState.firebaseService.getOwnBandMusicalRoleAsync(widget.bandId);
      if (mounted &&
          _event != null &&
          appState.currentUserId == uid &&
          appState.activeBandId == selectedBand &&
          role != _ownBandMusicalRole) {
        setState(() => _ownBandMusicalRole = role);
      }
    } catch (_) {
      // The RSVP view can still load without the optional musical role.
    }
  }

  void _syncDraftState(BandEvent event) {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;
    if (currentUserId == null) return;

    final items = _buildScheduleItems(event, currentUserId);
    final responseIds = bandEventRsvpScheduleIds(event.rehearsals);
    final targetId = widget.initialScheduleItemId;
    String? initialExpansion;
    for (final item in items) {
      final id = item.scheduleItemId;
      if (!item.isMain && !responseIds.contains(id)) continue;
      if (_draftSelectedStatus[id] == item.status) _draftSelectedStatus.remove(id);
      final savedComment = item.comment ?? '';
      final controller = _draftCommentControllers.putIfAbsent(
        id, () => TextEditingController(text: savedComment),
      );
      if (controller.text == (_savedComments[id] ?? '') &&
          controller.text != savedComment) {
        controller.text = savedComment;
      }
      _savedComments[id] = savedComment;
      // A map pin refers to one performance. Never prompt for another
      // date when that performance was answered or has since been removed.
      if ((targetId == null || targetId == id) &&
          classifyEventResponse(item.status) == EventResponseStatus.noAnswer) {
        initialExpansion ??= id;
      }
    }

    if (!_hasInitializedExpansion) {
      _hasInitializedExpansion = true;
      _expandedScheduleItemId = initialExpansion;
    }
  }

  Future<void> _loadMembersAndProfiles() async {
    if (!mounted) return;

    try {
      final appState = Provider.of<AppState>(context, listen: false);

      // Resolve band name safely
      if (appState.activeBandId == widget.bandId &&
          appState.activeBandName != null &&
          appState.activeBandName!.trim().isNotEmpty) {
        _bandName = appState.activeBandName!.trim();
      }
      try {
        final band = await appState.firebaseService.getPublicBandProfileAsync(widget.bandId);
        if (band?.name != null && band!.name!.trim().isNotEmpty) {
          _bandName = band.name!.trim();
        }
      } catch (e) {
        debugPrint('[EventDetailsPage] Error fetching band info: $e');
      }

      final uid=appState.currentUserId;
      final selectedBand=appState.activeBandId;
      final canManage=await appState.firebaseService.canManageBandEventAsync(widget.bandId);
      if (!mounted || uid != appState.currentUserId || selectedBand != appState.activeBandId) return;
      setState(() {
        _canManageEvent = canManage;
        _managerCheckComplete = true;
      });
      var isActiveMember = false;
      if (!canManage) {
        try {
          isActiveMember = await appState.firebaseService
              .isActiveBandEventMemberAsync(widget.bandId);
        } catch (_) {
          // A membership read failure must not enable the member action.
        }
      }

      if (_event != null) {
        final allEvents = await appState.firebaseService.getBandEventsListAsync(widget.bandId);

        String normalizeTitle(String rawTitle) {
          return rawTitle
              .replaceAll(RegExp(r'\s*[\-\(]?\s*(Part|Date|Day)\s*\d+[\)]?', caseSensitive: false), '')
              .trim()
              .toLowerCase();
        }

        if (_event!.parentEventId != null && _event!.parentEventId!.isNotEmpty) {
          _linkedSubEvents = allEvents.where((e) => e.parentEventId == _event!.parentEventId).toList();
        } else {
          final normTarget = normalizeTitle(_event!.title);
          _linkedSubEvents = allEvents.where((e) => normalizeTitle(e.title) == normTarget).toList();
        }

        _linkedSubEvents.sort((a, b) {
          final seqA = a.subEventSequence ?? 0;
          final seqB = b.subEventSequence ?? 0;
          if (seqA != seqB) return seqA.compareTo(seqB);
          final aTime = DateTime.tryParse(a.startDateTime) ?? DateTime.now();
          final bTime = DateTime.tryParse(b.startDateTime) ?? DateTime.now();
          return aTime.compareTo(bTime);
        });
      }

      final Map<String, UserProfile> profiles = {};
      final lockedBy = _event?.lockedBy;
      if(lockedBy!=null && lockedBy.isNotEmpty){
        final profile=await appState.firebaseService.getPublicUserProfileAsync(lockedBy);
        if(profile!=null)profiles[lockedBy]=profile;
      }

      if (mounted && uid==appState.currentUserId && selectedBand==appState.activeBandId) {
        setState(() {
          _cachedProfiles = profiles;
          _isActiveEventMember = isActiveMember;
          if (_event != null) {
            _syncDraftState(_event!);
          }
        });
      }
    } catch (e) {
      if (mounted && !_managerCheckComplete) {
        setState(() => _managerCheckComplete = true);
      }
      debugPrint("Error loading event member profiles: $e");
    }
  }

  bool get _isAdmin {
    return _canManageEvent;
  }

  Widget _findOwnSubstituteButton({String? scheduleItemId}) {
    return OutlinedButton.icon(
      icon: const Icon(Icons.person_search_outlined),
      label: const Text('Find a Substitute'),
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FindSubScreen.forOwnEvent(
            bandId: widget.bandId,
            eventId: widget.eventId,
            scheduleItemId: scheduleItemId,
          ),
        ),
      ),
    );
  }

  List<_EventScheduleItemModel> _buildScheduleItems(BandEvent event, String? currentUserId) {
    final List<_EventScheduleItemModel> list = [];

    if (event.rehearsals.isNotEmpty) {
      for (final (index, rehearsal) in sortedBandEventSchedule(event.rehearsals).indexed) {
        final dateTime = formatBandEventScheduleItemDateTime(rehearsal);

        String? schedStatus;
        String? schedComment;
        if (currentUserId != null && event.scheduleResponses.containsKey(rehearsal.id)) {
          final userResp = event.scheduleResponses[rehearsal.id]?[currentUserId];
          schedStatus = userResp?.status;
          schedComment = userResp?.uncertainReason ?? userResp?.comment;
        }

        list.add(_EventScheduleItemModel(
          sequenceIndex: index + 1,
          isMain: false,
          scheduleItemId: rehearsal.id,
          type: rehearsal.type.trim(),
          title: rehearsal.title.trim(),
          description: rehearsal.description,
          dateTime: dateTime,
          location: rehearsal.location,
          venue: rehearsal.venue,
          address: rehearsal.locationPrecision?.trim().toLowerCase() == 'city'
              ? '' : rehearsal.location,
          status: schedStatus,
          comment: schedComment,
        ));
      }
      return list;
    }

    String? mainStatus;
    String? mainComment;
    if (currentUserId != null) {
      if (event.responses.containsKey(currentUserId)) {
        mainStatus = event.responses[currentUserId]?.status;
        mainComment = event.responses[currentUserId]?.uncertainReason ?? event.responses[currentUserId]?.comment;
      } else if (event.externalInvitees.containsKey(currentUserId)) {
        mainStatus = event.externalInvitees[currentUserId]?.status;
        mainComment = event.externalInvitees[currentUserId]?.comment;
      }
    }

    list.add(_EventScheduleItemModel(
      sequenceIndex: 0,
      isMain: true,
      scheduleItemId: null,
      type: event.eventType.trim(),
      title: event.title,
      description: event.description,
      dateTime: formatBandEventRsvpDate(event),
      location: event.location,
      venue: event.venue,
      address: event.locationPrecision.trim().toLowerCase() == 'city'
          ? '' : event.location,
      status: mainStatus,
      comment: mainComment,
    ));

    return list;
  }

  String _scheduleCardHeading(_EventScheduleItemModel item) {
    final sequence = 'EVENT ${item.sequenceIndex}';
    if (item.title.isEmpty) return sequence;
    if (item.isMain) return item.title;
    return '$sequence · ${item.title}';
  }

  Future<void> _saveRsvpForItem(_EventScheduleItemModel item) async {
    final appState = Provider.of<AppState>(context, listen: false);
    final userId = appState.currentUserId;
    final selectedBand = appState.activeBandId;
    final event = _event;
    if (userId == null || event == null) return;

    final itemId = item.scheduleItemId;
    if (!item.isMain && !bandEventRsvpScheduleIds(event.rehearsals).contains(itemId)) {
      return;
    }

    final startLocal = DateTime.tryParse(_event!.startDateTime)?.toLocal();
    final endLocal = DateTime.tryParse(_event!.endDateTime)?.toLocal() ?? startLocal;
    final now = _now;
    final isEventPast = endLocal != null ? endLocal.isBefore(now) : (startLocal != null && startLocal.isBefore(now));

    if (event.isLocked || isEventPast || _rsvpClosed(event)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_event!.isLocked
              ? "This event is locked and responses can no longer be changed."
              : _rsvpClosed(event)
                  ? 'Response deadline passed'
                  : 'This event has already passed. Responses can no longer be submitted.'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    final selectedStatus = _draftSelectedStatus[itemId] ?? item.status;
    if (selectedStatus == null) return;

    final statusEnum = classifyEventResponse(selectedStatus);
    final comment = _draftCommentControllers[itemId]?.text ?? '';

    if (statusEnum == EventResponseStatus.uncertain && comment.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Why are you uncertain? (mandatory)"),
          backgroundColor: AppTheme.warning,
        ),
      );
      return;
    }

    if (_savingItems.contains(itemId)) return;

    setState(() {
      _savingItems.add(itemId);
    });

    try {
      final cleanComment = comment.trim().isEmpty ? null : comment.trim();
      final normalizedStatus = statusEnum == EventResponseStatus.yes
          ? 'Yes'
          : (statusEnum == EventResponseStatus.no
              ? 'No'
              : (statusEnum == EventResponseStatus.uncertain ? 'Uncertain' : selectedStatus));

      if (item.isMain) {
        final isExternal = _event!.externalInvitees.containsKey(userId);
        if (isExternal) {
          await appState.firebaseService.updateExternalInviteeResponseAsync(
            widget.bandId,
            widget.eventId,
            userId,
            normalizedStatus,
            comment: cleanComment,
          );
        } else {
          await appState.firebaseService.updateEventResponseAsync(
            widget.bandId,
            widget.eventId,
            userId,
            normalizedStatus,
            comment: cleanComment,
          );
        }

        if (statusEnum == EventResponseStatus.yes &&
            _event?.temporaryRoomId != null &&
            _event!.temporaryRoomId!.isNotEmpty) {
          await appState.firebaseService.addMemberToEventRoomAsync(
            widget.bandId,
            _event!.temporaryRoomId!,
            userId,
            'attending',
          );
        }
      } else {
        await appState.firebaseService.updateScheduleItemResponseAsync(
          widget.bandId,
          widget.eventId,
          itemId!,
          userId,
          normalizedStatus,
          uncertainReason: cleanComment,
        );
      }

      if (!mounted ||
          appState.currentUserId != userId ||
          appState.activeBandId != selectedBand) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("RSVP saved: $normalizedStatus"),
          backgroundColor: AppTheme.success,
          duration: const Duration(seconds: 1),
        ),
      );

      final currentEvent = _event;
      final responseIds = bandEventRsvpScheduleIds(currentEvent?.rehearsals ?? []);
      final nextUnanswered = currentEvent == null
          ? null
          : _buildScheduleItems(currentEvent, userId).where((candidate) =>
              candidate.scheduleItemId != itemId &&
              responseIds.contains(candidate.scheduleItemId) &&
              classifyEventResponse(candidate.status) == EventResponseStatus.noAnswer
          ).firstOrNull?.scheduleItemId;

      setState(() {
        _savingItems.remove(itemId);
        _expandedScheduleItemId = nextUnanswered;
      });
    } catch (e) {
      debugPrint("Error saving RSVP: $e");
      if (mounted && appState.currentUserId == userId &&
          appState.activeBandId == selectedBand) {
        setState(() {
          _savingItems.remove(itemId);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Failed to update RSVP"),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    }
  }

  void _deleteEvent() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF0F0C20),
        title: Text(
          "Delete Event",
          style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: Text(
          "Are you sure you want to permanently delete this event? This cannot be undone.",
          style: GoogleFonts.inter(color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text("Cancel", style: GoogleFonts.inter(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(context, true),
            child: Text("Delete", style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final appState = Provider.of<AppState>(context, listen: false);
      try {
        await appState.firebaseService.deleteBandEventAsync(widget.bandId, widget.eventId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Event deleted"), backgroundColor: AppTheme.success),
          );
          Navigator.pop(context);
        }
      } catch (e) {
        debugPrint("Error deleting event: $e");
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Failed to delete event"), backgroundColor: AppTheme.danger),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_event == null) {
      return GradientScaffold(
        appBar: CustomTopBar(title: 'Event Details', showBack: true),
        body: Center(child: _eventResolved
            ? const Text('Event unavailable')
            : const CircularProgressIndicator(color: AppTheme.primaryAccent)),
      );
    }

    final event = _event!;
    final startLocal = DateTime.tryParse(event.startDateTime)?.toLocal();
    final endLocal = DateTime.tryParse(event.endDateTime)?.toLocal() ?? startLocal;
    final now = _now;
    final isEventPast = (endLocal ?? startLocal)?.isBefore(now) ?? false;
    final rsvpClosed = _rsvpClosed(event);
    final isRsvpDisabled = event.isLocked || isEventPast || rsvpClosed;
    final isNewEvent = widget.isFromNewEvents ?? (!isEventPast && event.requireResponse && !event.isLocked);

    final appState = Provider.of<AppState>(context);
    final currentUserId = appState.currentUserId;
    final ownRole = currentUserId == null ||
            event.excludedMemberIds.contains(currentUserId)
        ? null
        : _ownBandMusicalRole;
    final canRequestOwnSubstitute = !_isAdmin && currentUserId != null &&
        _isActiveEventMember &&
        !event.excludedMemberIds.contains(currentUserId) &&
        !event.isLocked && !isEventPast;

    final scheduleItems = _buildScheduleItems(event, currentUserId);
    final hasSchedule = event.rehearsals.isNotEmpty;
    final responseIds = bandEventRsvpScheduleIds(event.rehearsals);
    final legacyDetails = hasSchedule ? null : scheduleItems.single;
    // A creator may still need to answer a date added after publication.
    final creatorConfirmed = currentUserId == event.createdBy &&
        (!hasSchedule || responseIds.length == scheduleItems.length) &&
        scheduleItems.every((item) =>
            classifyEventResponse(item.status) == EventResponseStatus.yes);
    final showMyRsvp = event.requireResponse && !creatorConfirmed &&
        !event.excludedMemberIds.contains(currentUserId);
    final personalRsvp = _managerCheckComplete &&
        (!_isAdmin || (showMyRsvp && _showPersonalRsvp));
    final editingMySchedule = _isAdmin && hasSchedule && personalRsvp;
    final canReplyToSchedule = personalRsvp && event.requireResponse && !isRsvpDisabled &&
        currentUserId != null && !event.excludedMemberIds.contains(currentUserId);

    final needsScheduleResponse = scheduleItems.any((item) =>
        responseIds.contains(item.scheduleItemId) &&
        classifyEventResponse(item.status) == EventResponseStatus.noAnswer);
    // A notification is a snapshot. Only the current saved responses determine
    // whether its call to action still applies, even while the page is open.
    final showNotice = switch (widget.notificationType) {
      'event_invite' || 'event_reminder' => !isRsvpDisabled && event.requireResponse &&
          currentUserId != null && !event.excludedMemberIds.contains(currentUserId) &&
          (hasSchedule ? needsScheduleResponse :
              classifyEventResponse(legacyDetails?.status) == EventResponseStatus.noAnswer),
      'event_finalized' => event.isLocked,
      'event_ready_to_finalize' => !event.isLocked,
      _ => true,
    };
    // A missing notice is intentional for an older or ineligible route.
    final activeNotice = _hasRsvpNotice && event.hasRsvpTimeline
        ? RsvpDeadlineUtils.liveNotice(event, nowMs: now.millisecondsSinceEpoch)
        : widget.notificationNotice;

    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'Event Details',
        showBack: true,
      ),
      body: SafeArea(
        child: ListView(
          controller: _scrollController,
          padding: const EdgeInsets.all(20),
          children: [
            if (currentUserId != null && currentUserId != event.createdBy)
              Align(
                alignment: Alignment.centerRight,
                child: ReportAction(
                  kind: 'band_event',
                  itemId: widget.eventId,
                  containerId: widget.bandId,
                ),
              ),
            if (activeNotice case final String notice when showNotice)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(notice),
              ),
            if (rsvpClosed && !event.isLocked)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text('Response deadline passed'),
              ),
            // Finalized / Locked Banner
            if (event.isLocked) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 20),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.success.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.success.withOpacity(0.5), width: 1.5),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle_rounded, color: AppTheme.success, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Event Finalized',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            event.lockedAt != null
                                ? 'Finalized by ${_cachedProfiles[event.lockedBy]?.displayName ?? _cachedProfiles[event.lockedBy]?.nickname ?? "Organizer"} on ${DateFormat('MMM d, yyyy HH:mm').format(DateTime.fromMillisecondsSinceEpoch(event.lockedAt!))}'
                                : 'RSVPs locked.',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (isEventPast) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 20),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.textSecondary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.history_rounded, color: AppTheme.textSecondary, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Past Event',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'This event has already ended. RSVPs are closed.',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],

            BandEventOverviewCard(
              event: event,
              bandName: _bandName,
              showSinglePartDetails: !_isAdmin,
              legacyRoleOrInstrument: hasSchedule ? null : ownRole,
              legacyAddressLink: legacyDetails == null || legacyDetails.address.isEmpty
                  ? null
                  : OpenEventAddressButton.forLocation(address: legacyDetails.address),
              legacyDescription: legacyDetails == null || legacyDetails.description.trim().isEmpty
                  ? null
                  : _buildLegacyDescription(legacyDetails.description),
            ),

            if (_isAdmin) ...[
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(editingMySchedule ? 'MY RSVP' : 'RSVP RESULTS', style: GoogleFonts.outfit(
                    fontWeight: FontWeight.bold, color: AppTheme.primaryAccent,
                  )),
                  if (showMyRsvp)
                    TextButton.icon(
                      onPressed: () => setState(() => _showPersonalRsvp = !_showPersonalRsvp),
                      icon: Icon(editingMySchedule ? Icons.arrow_back_rounded :
                          _showPersonalRsvp ? Icons.expand_less : Icons.expand_more),
                      label: Text(editingMySchedule ? 'Back to RSVP Results' : 'My RSVP'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              // Keep the selected group and expanded descriptions when switching
              // between the band's results and the manager's own answers.
              Visibility(
                visible: !editingMySchedule,
                maintainState: true,
                child: EventResultsPage(
                  key: ValueKey((widget.bandId, widget.eventId)),
                  bandId: widget.bandId,
                  eventId: widget.eventId,
                  embedded: true,
                ),
              ),
            ],

            // Members always need the schedule, even for an event without RSVP.
            if ((hasSchedule && !_isAdmin) || (event.requireResponse && personalRsvp)) ...[
              if (!hasSchedule) ...[
                if (rsvpClosed) ...[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _buildSavedStatusBadge(classifyEventResponse(legacyDetails?.status)),
                  ),
                  if (legacyDetails?.comment case final String comment when comment.isNotEmpty)
                    Text(comment),
                ] else
                // Single-Event Direct RSVP Controls
                Builder(builder: (context) {
                  final item = scheduleItems[0];
                  final isSaving = _savingItems.contains(null);
                  final draftStatus = _draftSelectedStatus[null] ?? item.status;
                  final draftEnum = classifyEventResponse(draftStatus);
                  final isDraftYes = draftEnum == EventResponseStatus.yes;
                  final isDraftNo = draftEnum == EventResponseStatus.no;
                  final isDraftUncertain = draftEnum == EventResponseStatus.uncertain;

                  final commentController = _draftCommentControllers[null];

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'YOUR RESPONSE',
                        style: GoogleFonts.outfit(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryAccent,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          // YES
                          Expanded(
                            child: GestureDetector(
                              onTap: isRsvpDisabled
                                  ? null
                                  : () {
                                      setState(() {
                                        _draftSelectedStatus[null] = 'Yes';
                                      });
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: isDraftYes
                                      ? AppTheme.success.withOpacity(0.2)
                                      : AppTheme.cardBackground,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isDraftYes ? AppTheme.success : const Color(0xFF2E2A4E),
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.check_circle_outline_rounded,
                                      size: 17,
                                      color: isDraftYes ? AppTheme.success : AppTheme.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'YES',
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: isDraftYes ? Colors.white : AppTheme.textSecondary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),

                          // NO
                          Expanded(
                            child: GestureDetector(
                              onTap: isRsvpDisabled
                                  ? null
                                  : () {
                                      setState(() {
                                        _draftSelectedStatus[null] = 'No';
                                      });
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: isDraftNo
                                      ? AppTheme.danger.withOpacity(0.2)
                                      : AppTheme.cardBackground,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isDraftNo ? AppTheme.danger : const Color(0xFF2E2A4E),
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.cancel_outlined,
                                      size: 17,
                                      color: isDraftNo ? AppTheme.danger : AppTheme.textSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'NO',
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        color: isDraftNo ? Colors.white : AppTheme.textSecondary,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),

                          // UNCERTAIN
                          Expanded(
                            child: GestureDetector(
                              onTap: isRsvpDisabled
                                  ? null
                                  : () {
                                      setState(() {
                                        _draftSelectedStatus[null] = 'Uncertain';
                                      });
                                    },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                                decoration: BoxDecoration(
                                  color: isDraftUncertain
                                      ? AppTheme.warning.withOpacity(0.2)
                                      : AppTheme.cardBackground,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isDraftUncertain ? AppTheme.warning : const Color(0xFF2E2A4E),
                                    width: 1.5,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.help_outline_rounded,
                                      size: 17,
                                      color: isDraftUncertain ? AppTheme.warning : AppTheme.textSecondary,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        'UNCERTAIN',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          color: isDraftUncertain ? Colors.white : AppTheme.textSecondary,
                                          fontWeight: FontWeight.bold,
                                        ),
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
                      if (isDraftUncertain) ...[
                        const SizedBox(height: 16),
                        Text(
                          'WHY ARE YOU UNCERTAIN? (mandatory)',
                          style: GoogleFonts.outfit(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.warning,
                            letterSpacing: 1.1,
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: commentController,
                          maxLines: 2,
                          style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
                          decoration: const InputDecoration(
                            hintText: 'Why are you uncertain? (mandatory)',
                          ),
                        ),
                      ],
                      if (!isRsvpDisabled) ...[
                        const SizedBox(height: 20),
                        isSaving
                            ? const Center(
                                child: CircularProgressIndicator(color: AppTheme.primaryAccent),
                              )
                            : SizedBox(
                                width: double.infinity,
                                child: ElevatedButton(
                                  onPressed: draftStatus == null
                                      ? null
                                      : () => _saveRsvpForItem(item),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryAccent,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    padding: const EdgeInsets.symmetric(vertical: 14),
                                  ),
                                  child: Text(
                                    'Save RSVP',
                                    style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 14),
                                  ),
                                ),
                              ),
                      ],
                      const SizedBox(height: 20),
                    ],
                  );
                }),
              ] else ...[
                // Warning banner if RSVP response is needed
                if (needsScheduleResponse && canReplyToSchedule) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withOpacity(0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.warning.withOpacity(0.6), width: 1.2),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.notifications_active_rounded, color: AppTheme.warning, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Your RSVP is needed for this event',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Sequential RSVP Cards for Each Event in Schedule
                ...scheduleItems.map((item) {
                  final scheduleItemId = item.scheduleItemId;
                  final canReplyToItem = canReplyToSchedule && responseIds.contains(scheduleItemId);
                  final isExpanded = canReplyToItem && _expandedScheduleItemId == scheduleItemId;
                  final isSaving = _savingItems.contains(scheduleItemId);

                  final savedStatusEnum = classifyEventResponse(item.status);
                  final draftStatus = _draftSelectedStatus[scheduleItemId] ?? item.status;
                  final draftEnum = classifyEventResponse(draftStatus);
                  final isDraftYes = draftEnum == EventResponseStatus.yes;
                  final isDraftNo = draftEnum == EventResponseStatus.no;
                  final isDraftUncertain = draftEnum == EventResponseStatus.uncertain;

                  final commentController = _draftCommentControllers[scheduleItemId];

                  final heading = editingMySchedule
                      ? (item.title.isEmpty ? item.type : item.title)
                      : _scheduleCardHeading(item);
                  final eventType = editingMySchedule
                      ? (item.type == heading ? null : item.type)
                      : item.displayType;
                  final venueAddress = item.venueAddress;
                  final canRequestForItem = canRequestOwnSubstitute &&
                      scheduleItemId != null &&
                      scheduleItemId.isNotEmpty &&
                      scheduleItemId == scheduleItemId.trim() &&
                      !RegExp(r'^\d+$').hasMatch(scheduleItemId) &&
                      responseIds.contains(scheduleItemId);

                  return Container(
                    key: responseIds.contains(scheduleItemId)
                        ? ValueKey<String>(scheduleItemId!)
                        : null,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isExpanded
                            ? AppTheme.primaryAccent
                            : (!personalRsvp || savedStatusEnum != EventResponseStatus.noAnswer
                                ? const Color(0xFF2E2A4E)
                                : Colors.amber.withOpacity(0.6)),
                        width: isExpanded ? 1.5 : 1.0,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Card Header (Always visible, tap to toggle when unlocked)
                        InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: !canReplyToItem
                              ? null
                              : () {
                                  setState(() {
                                    _expandedScheduleItemId = isExpanded ? null : scheduleItemId;
                                  });
                                },
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Semantics(
                                        header: true,
                                        child: Text(
                                          heading,
                                          style: GoogleFonts.inter(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      CompactRecipientDetails(
                                        eventType: eventType,
                                        dateTime: item.dateTime,
                                        venueAddress: event.isLocked ? null : venueAddress,
                                        addressAction: isExpanded && item.address.isNotEmpty
                                            ? OpenEventAddressButton.forLocation(address: item.address)
                                            : null,
                                        description: event.isLocked ? null : item.description,
                                      ),
                                      if (event.isLocked)
                                        FinalizedBandEventFields(
                                          venue: item.venue,
                                          address: item.location,
                                          description: item.description,
                                        ),
                                    ],
                                  ),
                                ),
                                if (event.requireResponse && personalRsvp) ...[
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      if (canReplyToItem && savedStatusEnum == EventResponseStatus.noAnswer)
                                        const Text('RSVP needed')
                                      else
                                        _buildSavedStatusBadge(savedStatusEnum),
                                      if (canReplyToItem) ...[
                                        const SizedBox(height: 6),
                                        Icon(
                                          isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                          size: 18,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),

                        if (canRequestForItem)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                            child: _findOwnSubstituteButton(scheduleItemId: scheduleItemId),
                          ),

                        // Expanded RSVP Controls Area
                        if (isExpanded) ...[
                          const Divider(height: 1, color: Color(0xFF2E2A4E)),
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'YOUR RESPONSE',
                                  style: GoogleFonts.outfit(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.primaryAccent,
                                    letterSpacing: 1.3,
                                  ),
                                ),
                                const SizedBox(height: 10),

                                // Responsive Single Row RSVP Buttons
                                Row(
                                  children: [
                                    // YES
                                    Expanded(
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(() {
                                            _draftSelectedStatus[scheduleItemId] = 'Yes';
                                          });
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                                          decoration: BoxDecoration(
                                            color: isDraftYes
                                                ? AppTheme.success.withOpacity(0.2)
                                                : const Color(0xFF16132D),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: isDraftYes ? AppTheme.success : const Color(0xFF2E2A4E),
                                              width: 1.5,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.check_circle_outline_rounded,
                                                size: 15,
                                                color: isDraftYes ? AppTheme.success : AppTheme.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'YES',
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color: isDraftYes ? Colors.white : AppTheme.textSecondary,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),

                                    // NO
                                    Expanded(
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(() {
                                            _draftSelectedStatus[scheduleItemId] = 'No';
                                          });
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                                          decoration: BoxDecoration(
                                            color: isDraftNo
                                                ? AppTheme.danger.withOpacity(0.2)
                                                : const Color(0xFF16132D),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: isDraftNo ? AppTheme.danger : const Color(0xFF2E2A4E),
                                              width: 1.5,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.cancel_outlined,
                                                size: 15,
                                                color: isDraftNo ? AppTheme.danger : AppTheme.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'NO',
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color: isDraftNo ? Colors.white : AppTheme.textSecondary,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),

                                    // UNCERTAIN
                                    Expanded(
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(() {
                                            _draftSelectedStatus[scheduleItemId] = 'Uncertain';
                                          });
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
                                          decoration: BoxDecoration(
                                            color: isDraftUncertain
                                                ? AppTheme.warning.withOpacity(0.2)
                                                : const Color(0xFF16132D),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(
                                              color: isDraftUncertain ? AppTheme.warning : const Color(0xFF2E2A4E),
                                              width: 1.5,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.help_outline_rounded,
                                                size: 15,
                                                color: isDraftUncertain ? AppTheme.warning : AppTheme.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                              Flexible(
                                                child: Text(
                                                  'UNCERTAIN',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11,
                                                    color: isDraftUncertain ? Colors.white : AppTheme.textSecondary,
                                                    fontWeight: FontWeight.bold,
                                                  ),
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

                                // Mandatory reason input for UNCERTAIN
                                if (isDraftUncertain) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    'WHY ARE YOU UNCERTAIN? (mandatory)',
                                    style: GoogleFonts.outfit(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.warning,
                                      letterSpacing: 1.1,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  TextField(
                                    controller: commentController,
                                    maxLines: 2,
                                    style: GoogleFonts.inter(color: Colors.white, fontSize: 13),
                                    decoration: const InputDecoration(
                                      hintText: 'Why are you uncertain? (mandatory)',
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 14),

                                // Save RSVP Button
                                isSaving
                                    ? const Center(
                                        child: Padding(
                                          padding: EdgeInsets.symmetric(vertical: 8),
                                          child: CircularProgressIndicator(color: AppTheme.primaryAccent),
                                        ),
                                      )
                                    : SizedBox(
                                        width: double.infinity,
                                        child: ElevatedButton(
                                          onPressed: draftStatus == null
                                              ? null
                                              : () => _saveRsvpForItem(item),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppTheme.primaryAccent,
                                            foregroundColor: Colors.white,
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                            padding: const EdgeInsets.symmetric(vertical: 12),
                                          ),
                                          child: Text(
                                            'Save RSVP',
                                            style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 13),
                                          ),
                                        ),
                                      ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],
              const SizedBox(height: 16),
            ],

            // Additional Notes Section (if main event has additional notes)
            if (event.additionalNotes.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(14),
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: AppTheme.cardBackground,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF2E2A4E), width: 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ADDITIONAL NOTES',
                      style: GoogleFonts.outfit(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryAccent,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      event.additionalNotes,
                      style: GoogleFonts.inter(fontSize: 13, color: AppTheme.textSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],

            if (!hasSchedule && canRequestOwnSubstitute)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _findOwnSubstituteButton(),
              ),

            if (_isAdmin && !event.isLocked)
              AnimatedTapDetector(
                onTap: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      backgroundColor: const Color(0xFF0F0C20),
                      title: Text("Finalize Event?", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                      content: Text("Finalizing locks RSVPs for all dates. You can finalize with open positions and keep looking for substitutes in Find Musician.", style: GoogleFonts.inter(color: AppTheme.textSecondary)),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context, false), child: Text("Cancel", style: GoogleFonts.inter(color: AppTheme.textSecondary))),
                        ElevatedButton(
                          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.success),
                          onPressed: () => Navigator.pop(context, true),
                          child: Text("Finalize Event", style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true && mounted) {
                    try {
                      await appState.firebaseService.lockBandEventAsync(widget.bandId, widget.eventId);

                      if (event.temporaryRoomId == null || event.temporaryRoomId!.isEmpty) {
                        if (!mounted) return;
                        final createRoom = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: const Color(0xFF0F0C20),
                            title: Text("Create Event Chat?", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                            content: Text(
                              "The event is finalized! Would you like to create a temporary event chat for attending members & subs?",
                              style: GoogleFonts.inter(color: AppTheme.textSecondary),
                            ),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text("No thanks", style: GoogleFonts.inter(color: AppTheme.textSecondary))),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryAccent),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: Text("Create Chat", style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                        );

                        if (createRoom == true && mounted) {
                          await appState.firebaseService.createTemporaryEventRoomAsync(
                            bandId: widget.bandId,
                            eventId: widget.eventId,
                            roomName: '${event.title} Chat',
                            createdBy: currentUserId ?? '',
                          );
                        }
                      }

                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text("Event finalized. RSVPs are locked."), backgroundColor: AppTheme.success),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text("Failed to finalize event. Please try again."), backgroundColor: AppTheme.danger),
                        );
                      }
                    }
                  }
                },
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: AppTheme.cardBackground,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.success, width: 1.5),
                  ),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.check_circle_outline, color: AppTheme.success, size: 20),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            "Finalize Event",
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(color: AppTheme.success, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_isAdmin && !event.isLocked) const SizedBox(height: 16),

            // Current band manager actions.
            if (_isAdmin) ...[
              Text(
                'BAND MANAGER ACTIONS',
                style: GoogleFonts.outfit(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.primaryAccent,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 10),

              if (!event.isLocked)
                AnimatedTapDetector(
                  onTap: () async {
                    final appState = Provider.of<AppState>(context, listen: false);
                    final uid = appState.currentUserId;
                    final selectedBand = appState.activeBandId;
                    final managerEvent = await appState.firebaseService
                        .getManagerBandEventOnceAsync(widget.bandId, widget.eventId);
                    if (!context.mounted || !mounted || uid == null || appState.currentUserId != uid ||
                        appState.activeBandId != selectedBand || !_canManageEvent ||
                        managerEvent == null || managerEvent.isLocked) {
                      return;
                    }
                    final managerGroup = await appState.firebaseService
                        .getManagerBandEventsListAsync(widget.bandId);
                    if (!context.mounted || !mounted || appState.currentUserId != uid ||
                        appState.activeBandId != selectedBand || !_canManageEvent) {
                      return;
                    }
                    final related = managerGroup.where((item) =>
                        item.id == managerEvent.id ||
                        (managerEvent.parentEventId != null &&
                            item.parentEventId == managerEvent.parentEventId) ||
                        item.parentEventId == managerEvent.id).toList();
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => CreateEventPage(
                          bandId: widget.bandId,
                          existingEvent: managerEvent,
                          existingGroupEvents: related,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    height: 48,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.primaryAccent, width: 1.5),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.edit_calendar_outlined, color: AppTheme.primaryAccent, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            "Edit Event(s)",
                            style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              if (event.isLocked)
                AnimatedTapDetector(
                  onTap: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        backgroundColor: const Color(0xFF0F0C20),
                        title: Text("Re-open RSVPs?", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                        content: Text("Do you want to unlock this event and allow members/subs to modify their RSVP status again?", style: GoogleFonts.inter(color: AppTheme.textSecondary)),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context, false), child: Text("Cancel", style: GoogleFonts.inter(color: AppTheme.textSecondary))),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryAccent),
                            onPressed: () => Navigator.pop(context, true),
                            child: Text("Re-open RSVPs", style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true && mounted) {
                      try {
                        await appState.firebaseService.unlockBandEventAsync(widget.bandId, widget.eventId);
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text("Event unlocked. RSVPs re-opened."), backgroundColor: AppTheme.success),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text("Failed to unlock event. Please try again."), backgroundColor: AppTheme.danger),
                          );
                        }
                      }
                    }
                  },
                  child: Container(
                    height: 48,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.primaryAccent.withOpacity(0.6), width: 1.5),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.lock_open_rounded, color: AppTheme.primaryAccent, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            "Re-open RSVPs / Unlock",
                            style: GoogleFonts.inter(color: AppTheme.primaryAccent, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              if (!event.isLocked)
                AnimatedTapDetector(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => FindSubScreen(
                          eventId: widget.eventId,
                          bandId: widget.bandId,
                        ),
                      ),
                    );
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.primaryAccent, width: 1.5),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.person_search_outlined, color: AppTheme.primaryAccent, size: 20),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              "Find Substitute(s)",
                              textAlign: TextAlign.center,
                              style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],

            // Open Event Chat (Single Button Near Bottom - Hidden for Past Events)
            if (!isEventPast && event.temporaryRoomId != null && event.temporaryRoomId!.isNotEmpty) ...[
              StreamBuilder<bool?>(
                key: ValueKey(event.temporaryRoomId),
                stream: _roomClosed,
                builder: (context, snapshot) {
                  if (!snapshot.hasData) return const SizedBox.shrink();
                  final closed = snapshot.data!;
                  if (closed && (!_canManageEvent || currentUserId != event.createdBy)) {
                    return const Text('Event chat closed', style: TextStyle(color: AppTheme.textSecondary));
                  }
                  return AnimatedTapDetector(
                    onTap: () {
                      final eventRoom = EventRoom(
                        roomId: event.temporaryRoomId!,
                        eventId: widget.eventId,
                        bandId: widget.bandId,
                        name: '${event.title} Chat',
                        createdAt: event.createdAt,
                        createdBy: event.createdBy,
                      );
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => EventRoomChatScreen(
                            bandId: widget.bandId,
                            eventRoom: eventRoom,
                            canManage: _canManageEvent,
                          ),
                        ),
                      );
                    },
                    child: Container(
                      height: 48,
                      margin: const EdgeInsets.only(bottom: 20),
                      decoration: BoxDecoration(
                        color: AppTheme.cardBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.primaryAccent, width: 1.5),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.forum_outlined, color: AppTheme.primaryAccent, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            closed ? 'Event Chat Closed' : 'Open Event Chat',
                            style: GoogleFonts.inter(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryAccent,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'CHAT',
                              style: GoogleFonts.inter(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],

            // Delete Event Button for Admins
            if (_isAdmin)
              Center(
                child: AnimatedTapDetector(
                  onTap: _deleteEvent,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                    decoration: BoxDecoration(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.danger.withOpacity(0.8), width: 1.5),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.delete_outline, color: AppTheme.danger, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          "Delete Event",
                          style: GoogleFonts.inter(
                            color: AppTheme.danger,
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _buildLegacyDescription(String description) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Divider(height: 1, color: Color(0xFF2E2A4E)),
        const SizedBox(height: 12),
        Text(
          eventDescriptionLabel,
          style: GoogleFonts.outfit(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: AppTheme.primaryAccent,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 8),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            setState(() {
              _isDescriptionExpanded = !_isDescriptionExpanded;
            });
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                description,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: Colors.white.withOpacity(0.85),
                  height: 1.45,
                ),
                maxLines: _isDescriptionExpanded ? null : 2,
                overflow: _isDescriptionExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
              if (description.length > 80) ...[
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _isDescriptionExpanded ? 'Show less' : 'Show more...',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryAccent,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _isDescriptionExpanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: AppTheme.primaryAccent,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSavedStatusBadge(EventResponseStatus status) {
    String text;
    Color color;
    IconData icon;

    switch (status) {
      case EventResponseStatus.yes:
        text = 'YES';
        color = AppTheme.success;
        icon = Icons.check_circle_rounded;
        break;
      case EventResponseStatus.no:
        text = 'NO';
        color = AppTheme.danger;
        icon = Icons.cancel_rounded;
        break;
      case EventResponseStatus.uncertain:
        text = 'UNCERTAIN';
        color = AppTheme.warning;
        icon = Icons.help_rounded;
        break;
      case EventResponseStatus.noAnswer:
      default:
        text = 'Unanswered';
        color = AppTheme.textSecondary;
        icon = Icons.radio_button_unchecked_rounded;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            text,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
