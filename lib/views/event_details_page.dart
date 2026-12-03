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
import '../utils/event_address_map.dart';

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

  String get displayType => type.toLowerCase() == 'gig' ? 'Event' : type;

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
  final BandEvent initialEvent;
  final bool? isFromNewEvents;

  const EventDetailsPage({
    super.key,
    required this.bandId,
    required this.eventId,
    required this.initialEvent,
    this.isFromNewEvents,
  });

  @override
  State<EventDetailsPage> createState() => _EventDetailsPageState();
}

class _EventDetailsPageState extends State<EventDetailsPage> {
  final ScrollController _scrollController = ScrollController();
  BandEvent? _event;
  bool _eventResolved = false;
  StreamSubscription<BandEvent?>? _eventSubscription;
  String? _bandName;
  Map<String, UserProfile> _cachedProfiles = {};
  bool _canManageEvent = false;
  AppState? _observedAppState;
  String? _observedUid;
  String? _observedBandId;
  bool _isDescriptionExpanded = false;

  // Sequential RSVP state
  int? _expandedEventIndex;
  final Map<int, String?> _draftSelectedStatus = {};
  final Map<int, TextEditingController> _draftCommentControllers = {};
  final Set<int> _savingIndices = {};
  bool _hasInitializedExpansion = false;

  List<BandEvent> _linkedSubEvents = [];

  @override
  void initState() {
    super.initState();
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
    if (!mounted) return;
    for (final controller in _draftCommentControllers.values) {
      controller.dispose();
    }
    setState(() {
      _event = null;
      _eventResolved = true;
      _canManageEvent = false;
      _cachedProfiles = {};
      _linkedSubEvents = [];
      _draftCommentControllers.clear();
      _draftSelectedStatus.clear();
      _savingIndices.clear();
      _hasInitializedExpansion = false;
    });
  }

  @override
  void dispose() {
    _observedAppState?.removeListener(_onSessionChanged);
    _eventSubscription?.cancel();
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
            _event=updatedEvent;
            _eventResolved=true;
            if (updatedEvent != null) {
              _syncDraftState(updatedEvent);
            }
          }
        });
        if (firstLoad) unawaited(_loadMembersAndProfiles());
      }
    },onError:(_){
      if (mounted) {
        setState(() {
          _event=null;_eventResolved=true;_canManageEvent=false;
        });
      }
    });
  }

  void _syncDraftState(BandEvent event) {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;
    if (currentUserId == null) return;

    final items = _buildScheduleItems(event, currentUserId);

    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      if (!_draftSelectedStatus.containsKey(i) || _draftSelectedStatus[i] == null) {
        if (item.status != null) {
          _draftSelectedStatus[i] = item.status;
        }
      }
      if (!_draftCommentControllers.containsKey(i)) {
        _draftCommentControllers[i] = TextEditingController(text: item.comment ?? '');
      } else if (_draftCommentControllers[i]!.text.isEmpty && item.comment != null) {
        _draftCommentControllers[i]!.text = item.comment!;
      }
    }

    if (!_hasInitializedExpansion) {
      _hasInitializedExpansion = true;
      int? firstUnanswered;
      for (int i = 0; i < items.length; i++) {
        if (classifyEventResponse(items[i].status) == EventResponseStatus.noAnswer) {
          firstUnanswered = i;
          break;
        }
      }
      _expandedEventIndex = firstUnanswered;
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
          _canManageEvent = canManage;
          if (_event != null) {
            _syncDraftState(_event!);
          }
        });
      }
    } catch (e) {
      debugPrint("Error loading event member profiles: $e");
    }
  }

  bool get _isAdmin {
    return _canManageEvent;
  }

  List<_EventScheduleItemModel> _buildScheduleItems(BandEvent event, String? currentUserId) {
    final List<_EventScheduleItemModel> list = [];

    if (event.rehearsals.isNotEmpty) {
      for (int i = 0; i < event.rehearsals.length; i++) {
        final rehearsal = event.rehearsals[i];
        final parsedDate = DateTime.tryParse(rehearsal.date);
        final dateFormatted = parsedDate != null
            ? DateFormat('EEEE, MMMM d, yyyy').format(parsedDate)
            : rehearsal.date;
        final start = rehearsal.startTime.trim();
        final end = rehearsal.endTime.trim();
        final times = [start, end].where((value) => value.isNotEmpty).join(' - ');
        final dateTime = [dateFormatted.trim(), times]
            .where((value) => value.isNotEmpty)
            .join(' • ');
        final titleFormatted = rehearsal.title.isNotEmpty ? rehearsal.title : event.title;

        String? schedStatus;
        String? schedComment;
        if (currentUserId != null && event.scheduleResponses.containsKey(rehearsal.id)) {
          final userResp = event.scheduleResponses[rehearsal.id]?[currentUserId];
          schedStatus = userResp?.status;
          schedComment = userResp?.uncertainReason ?? userResp?.comment;
        }

        list.add(_EventScheduleItemModel(
          sequenceIndex: i + 1,
          isMain: false,
          scheduleItemId: rehearsal.id,
          type: rehearsal.type.trim(),
          title: titleFormatted,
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

  String _locationLine(_EventScheduleItemModel item) {
    final location = item.location.trim();
    // Older events without a schedule can have a free-form place name.
    final hasAddress = item.address.trim().isNotEmpty &&
        (!item.isMain ||
            item.venue.trim().isNotEmpty ||
            eventLocationMapUri(item.address) != null);
    return hasAddress ? 'Address: $location' : location;
  }

  Future<void> _saveRsvpForIndex(int itemIndex, _EventScheduleItemModel item) async {
    final appState = Provider.of<AppState>(context, listen: false);
    final userId = appState.currentUserId;
    if (userId == null || _event == null) return;

    final startLocal = DateTime.tryParse(_event!.startDateTime)?.toLocal();
    final endLocal = DateTime.tryParse(_event!.endDateTime)?.toLocal() ?? startLocal;
    final now = DateTime.now();
    final isEventPast = endLocal != null ? endLocal.isBefore(now) : (startLocal != null && startLocal.isBefore(now));

    if (_event!.isLocked || isEventPast) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_event!.isLocked
              ? "This event is locked and responses can no longer be changed."
              : "This event has already passed. Responses can no longer be submitted."),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    final selectedStatus = _draftSelectedStatus[itemIndex];
    if (selectedStatus == null) return;

    final statusEnum = classifyEventResponse(selectedStatus);
    final comment = _draftCommentControllers[itemIndex]?.text ?? '';

    if (statusEnum == EventResponseStatus.uncertain && comment.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Why are you uncertain? (mandatory)"),
          backgroundColor: AppTheme.warning,
        ),
      );
      return;
    }

    if (_savingIndices.contains(itemIndex)) return; // Prevent duplicate saves

    setState(() {
      _savingIndices.add(itemIndex);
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
          item.scheduleItemId!,
          userId,
          normalizedStatus,
          uncertainReason: cleanComment,
        );
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text("RSVP saved: $normalizedStatus"),
          backgroundColor: AppTheme.success,
          duration: const Duration(seconds: 1),
        ),
      );

      // Determine next unanswered item after itemIndex
      final items = _buildScheduleItems(_event!, userId);
      int? nextUnanswered;
      for (int i = 0; i < items.length; i++) {
        if (i != itemIndex) {
          final isAnswered = i < itemIndex
              ? classifyEventResponse(items[i].status) != EventResponseStatus.noAnswer
              : (classifyEventResponse(items[i].status) != EventResponseStatus.noAnswer);
          if (!isAnswered) {
            nextUnanswered = i;
            break;
          }
        }
      }

      setState(() {
        _savingIndices.remove(itemIndex);
        _expandedEventIndex = nextUnanswered;
      });
    } catch (e) {
      debugPrint("Error saving RSVP: $e");
      if (mounted) {
        setState(() {
          _savingIndices.remove(itemIndex);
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
    final isEventPast = endLocal != null ? endLocal.isBefore(DateTime.now()) : (startLocal != null && startLocal.isBefore(DateTime.now()));
    final isRsvpDisabled = event.isLocked || isEventPast;
    final isNewEvent = widget.isFromNewEvents ?? (!isEventPast && event.requireResponse && !event.isLocked);

    final appState = Provider.of<AppState>(context);
    final currentUserId = appState.currentUserId;

    final scheduleItems = _buildScheduleItems(event, currentUserId);
    final hasSchedule = event.rehearsals.isNotEmpty;
    final legacyDetails = hasSchedule ? null : scheduleItems.single;
    final overviewDate = legacyDetails?.dateTime ?? formatBandEventRsvpDate(event);
    final canReplyToSchedule = event.requireResponse && !isRsvpDisabled;

    final allEventsAnswered = scheduleItems.every(
      (item) => classifyEventResponse(item.status) != EventResponseStatus.noAnswer,
    );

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
                            'Event Finalized & Confirmed',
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
                                : 'All subs and members confirmed. RSVPs locked.',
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

            // Main Header Overview Box
            Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF2E2A4E), width: 1.5),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (_bandName != null && _bandName!.isNotEmpty) ? _bandName! : 'Band',
                    style: GoogleFonts.outfit(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '”${event.title}”',
                    style: GoogleFonts.outfit(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.white70,
                    ),
                  ),
                  if (legacyDetails != null &&
                      legacyDetails.type.isNotEmpty &&
                      legacyDetails.type.toLowerCase() != 'event') ...[
                    const SizedBox(height: 12),
                    Text('Event Type: ${legacyDetails.displayType}',
                        style: GoogleFonts.inter(fontSize: 13, color: Colors.white)),
                  ],
                  if (overviewDate.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.calendar_today_outlined, size: 14, color: AppTheme.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            hasSchedule ? overviewDate : 'Date & Time: $overviewDate',
                            style: GoogleFonts.inter(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (legacyDetails != null && legacyDetails.venue.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text('Venue: ${legacyDetails.venue}',
                        style: GoogleFonts.inter(fontSize: 13, color: Colors.white)),
                  ],
                  if (legacyDetails != null && legacyDetails.location.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined, size: 14, color: AppTheme.textSecondary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _locationLine(legacyDetails),
                            style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    if (legacyDetails.address.isNotEmpty)
                      OpenEventAddressButton.forLocation(address: legacyDetails.address),
                  ],
                  if (legacyDetails != null && legacyDetails.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Divider(height: 1, color: Color(0xFF2E2A4E)),
                    const SizedBox(height: 12),
                    Text(
                      'Description / Details',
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
                            legacyDetails.description,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: Colors.white.withOpacity(0.85),
                              height: 1.45,
                            ),
                            maxLines: _isDescriptionExpanded ? null : 2,
                            overflow: _isDescriptionExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
                          ),
                          if (legacyDetails.description.length > 80) ...[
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
                ],
              ),
            ),

            // Schedule and RSVP
            if (hasSchedule || event.requireResponse) ...[
              if (!hasSchedule) ...[
                // Single-Event Direct RSVP Controls
                Builder(builder: (context) {
                  final item = scheduleItems[0];
                  final isSaving = _savingIndices.contains(0);
                  final draftStatus = _draftSelectedStatus[0] ?? item.status;
                  final draftEnum = classifyEventResponse(draftStatus);
                  final isDraftYes = draftEnum == EventResponseStatus.yes;
                  final isDraftNo = draftEnum == EventResponseStatus.no;
                  final isDraftUncertain = draftEnum == EventResponseStatus.uncertain;

                  final commentController = _draftCommentControllers[0] ?? TextEditingController();
                  _draftCommentControllers[0] = commentController;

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
                                        _draftSelectedStatus[0] = 'Yes';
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
                                        _draftSelectedStatus[0] = 'No';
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
                                        _draftSelectedStatus[0] = 'Uncertain';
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
                                      : () => _saveRsvpForIndex(0, item),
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
                if (!allEventsAnswered && canReplyToSchedule) ...[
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
                ...List.generate(scheduleItems.length, (index) {
                  final item = scheduleItems[index];
                  final isExpanded = event.requireResponse && _expandedEventIndex == index;
                  final isSaving = _savingIndices.contains(index);

                  final savedStatusEnum = classifyEventResponse(item.status);
                  final draftStatus = _draftSelectedStatus[index] ?? item.status;
                  final draftEnum = classifyEventResponse(draftStatus);
                  final isDraftYes = draftEnum == EventResponseStatus.yes;
                  final isDraftNo = draftEnum == EventResponseStatus.no;
                  final isDraftUncertain = draftEnum == EventResponseStatus.uncertain;

                  final commentController = _draftCommentControllers[index] ?? TextEditingController();
                  _draftCommentControllers[index] = commentController;

                  final eventHeaderPrefix = 'EVENT ${index + 1}';

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isExpanded
                            ? AppTheme.primaryAccent
                            : (savedStatusEnum != EventResponseStatus.noAnswer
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
                          onTap: !canReplyToSchedule
                              ? null
                              : () {
                                  setState(() {
                                    _expandedEventIndex = isExpanded ? null : index;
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
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            margin: const EdgeInsets.only(right: 6),
                                            decoration: BoxDecoration(
                                              color: AppTheme.primaryAccent.withOpacity(0.2),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              eventHeaderPrefix,
                                              style: GoogleFonts.outfit(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primaryAccent,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        item.title,
                                        style: GoogleFonts.inter(
                                          fontSize: 15,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                      if (item.type.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          'Event Type: ${item.displayType}',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                      if (item.dateTime.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          'Date & Time: ${item.dateTime}',
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                      if (item.venue.trim().isNotEmpty)
                                        Text('Venue: ${item.venue}', style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppTheme.textSecondary,
                                        )),
                                      if (item.location.trim().isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          _locationLine(item),
                                          style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                      if (isExpanded && item.address.isNotEmpty)
                                        OpenEventAddressButton.forLocation(address: item.address),
                                      if (item.description.trim().isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          'Description / Details',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                        Text(
                                          item.description,
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: Colors.white70,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (event.requireResponse) ...[
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      _buildSavedStatusBadge(savedStatusEnum),
                                      if (canReplyToSchedule) ...[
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

                        // Expanded RSVP Controls Area
                        if (isExpanded && canReplyToSchedule) ...[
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
                                            _draftSelectedStatus[index] = 'Yes';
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
                                            _draftSelectedStatus[index] = 'No';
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
                                            _draftSelectedStatus[index] = 'Uncertain';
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
                                              : () => _saveRsvpForIndex(index, item),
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

              // View RSVP Results
              AnimatedTapDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => EventResultsPage(
                        bandId: widget.bandId,
                        eventId: widget.eventId,
                        initialEvent: _event,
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
                        const Icon(Icons.poll_outlined, color: AppTheme.primaryAccent, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          "View RSVP Results",
                          style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Edit Event
              AnimatedTapDetector(
                onTap: () async {
                  final appState = Provider.of<AppState>(context, listen: false);
                  final uid = appState.currentUserId;
                  final selectedBand = appState.activeBandId;
                  final managerEvent = await appState.firebaseService
                      .getManagerBandEventOnceAsync(widget.bandId, widget.eventId);
                  if (!context.mounted || !mounted || uid == null || appState.currentUserId != uid ||
                      appState.activeBandId != selectedBand || !_canManageEvent ||
                      managerEvent == null) {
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
                          _linkedSubEvents.length > 1 ? "Edit Event Series" : "Edit Event",
                          style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Finalize or Unlock
              if (!event.isLocked)
                AnimatedTapDetector(
                  onTap: () async {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        backgroundColor: const Color(0xFF0F0C20),
                        title: Text("Finalize Event?", style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                        content: Text("Are you sure all subs and members are confirmed and everything is a go? Finalizing locks RSVPs for all schedule items and sets the event status to Finalized.", style: GoogleFonts.inter(color: AppTheme.textSecondary)),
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
                            const SnackBar(content: Text("Event finalized successfully! All subs/members confirmed."), backgroundColor: AppTheme.success),
                          );
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text("Failed to finalize event: $e"), backgroundColor: AppTheme.danger),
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
                      border: Border.all(color: AppTheme.success, width: 1.5),
                    ),
                    child: Center(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.check_circle_outline, color: AppTheme.success, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            "Finalize Event & Lock RSVPs",
                            style: GoogleFonts.inter(color: AppTheme.success, fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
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
                            SnackBar(content: Text("Failed to unlock event: $e"), backgroundColor: AppTheme.danger),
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

              // Find Substitute(s)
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
                        const Icon(Icons.person_search_outlined, color: AppTheme.primaryAccent, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          "Find Substitute(s)",
                          style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],

            // Open Event Chat (Single Button Near Bottom - Hidden for Past Events)
            if (!isEventPast && event.temporaryRoomId != null && event.temporaryRoomId!.isNotEmpty) ...[
              AnimatedTapDetector(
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
                        "Open Event Chat",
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
