import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/band_event.dart';
import '../models/band.dart';
import '../models/user_profile.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';
import '../utils/band_event_presentation.dart';
import '../utils/band_member_role_label.dart';
import '../widgets/band_event_overview_card.dart';
import '../widgets/user_safety_actions.dart';

class MemberResultItem {
  final String userId;
  final String displayName;
  final String? primarySkill;
  final String? reason;
  final bool isGuest;
  final EventResponseStatus responseStatus;

  MemberResultItem({
    required this.userId,
    required this.displayName,
    this.primarySkill,
    this.reason,
    this.isGuest = false,
    required this.responseStatus,
  });
}

class SubstituteResultItem {
  final String slotId;
  final String? scheduleItemId;
  final String assignedUserId;
  final String substituteName;
  final String? primarySkill;
  final String? replacedMemberName;
  final bool isFromLegacyExternalInvitee;

  SubstituteResultItem({
    required this.slotId,
    this.scheduleItemId,
    required this.assignedUserId,
    required this.substituteName,
    this.primarySkill,
    this.replacedMemberName,
    this.isFromLegacyExternalInvitee = false,
  });
}

class _EventResultScheduleItem {
  final int index;
  final bool isMain;
  final String? scheduleItemId;
  final String type;
  final String? title;
  final String date;
  final String dateTime;
  final String venue;
  final String location;
  final String description;
  final List<MemberResultItem> yesMembers;
  final List<MemberResultItem> noMembers;
  final List<MemberResultItem> uncertainMembers;
  final List<MemberResultItem> noAnswerMembers;
  final List<SubstituteResultItem> substitutes;

  _EventResultScheduleItem({
    required this.index,
    required this.isMain,
    this.scheduleItemId,
    required this.type,
    required this.title,
    this.date = '',
    this.dateTime = '',
    this.venue = '',
    this.location = '',
    this.description = '',
    required this.yesMembers,
    required this.noMembers,
    required this.uncertainMembers,
    required this.noAnswerMembers,
    required this.substitutes,
  });
}

class _RsvpSummary extends StatelessWidget {
  const _RsvpSummary({super.key, required this.items, required this.onSelect});

  final void Function(String partId, String? group) onSelect;

  final List<_EventResultScheduleItem> items;

  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('d MMM');
    final columns = [
      ('Yes', 'YES', AppTheme.success, (_EventResultScheduleItem i) => i.yesMembers.length),
      ('No', 'NO', AppTheme.danger, (_EventResultScheduleItem i) => i.noMembers.length),
      ('Uncertain', 'UNCERTAIN', AppTheme.warning, (_EventResultScheduleItem i) => i.uncertainMembers.length),
      ('No answer', 'NO_ANSWER', AppTheme.textSecondary, (_EventResultScheduleItem i) => i.noAnswerMembers.length),
    ];

    String partLabel(_EventResultScheduleItem item) {
      final date = DateTime.tryParse(item.date);
      return date == null ? '${item.index}' : '${item.index} · ${dateFormat.format(date)}';
    }

    Widget cell(String text, {bool first = false, bool bold = false, Color color = Colors.white}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
        child: Text(
          text,
          textAlign: first ? TextAlign.left : TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: color,
          ),
        ),
      );
    }

    Widget link(_EventResultScheduleItem item, String text, {
      String? group,
      String? label,
      Color color = Colors.white,
    }) {
      final id = item.scheduleItemId!;
      return Semantics(
        button: true,
        label: 'Event ${partLabel(item)}${label == null ? '' : ', $label, $text'}',
        excludeSemantics: true,
        onTap: () => onSelect(id, group),
        child: InkWell(
          onTap: () => onSelect(id, group),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
            child: Center(child: cell(text, bold: true, color: color)),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF2E2A4E)),
      ),
      child: ExpansionTile(
        initiallyExpanded: true,
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        title: Text('RSVP Summary', style: GoogleFonts.outfit(
          color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16,
        )),
        children: [
          LayoutBuilder(builder: (context, constraints) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: Table(
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  border: const TableBorder(horizontalInside: BorderSide(color: Color(0xFF35314D))),
                  children: [
                    TableRow(children: [
                      cell('Event', first: true, bold: true),
                      for (final (label, _, color, _) in columns)
                        cell(label, color: color, bold: true),
                    ]),
                    for (final item in items)
                      TableRow(children: [
                        link(item, partLabel(item)),
                        for (final (label, group, color, count) in columns)
                          link(item, '${count(item)}', group: group, label: label, color: color),
                      ]),
                    TableRow(
                      decoration: BoxDecoration(color: AppTheme.primaryAccent.withValues(alpha: 0.12)),
                      children: [
                        cell('Total', first: true, bold: true),
                        for (final (_, _, _, count) in columns)
                          cell('${items.fold<int>(0, (sum, item) => sum + count(item))}', bold: true),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
          const SizedBox(height: 8),
          Text('Tap a date to view that part or a count to see the people in that group.',
              style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary)),
          Text('Each person is counted once per event part.',
              style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }
}

class EventResultsPage extends StatefulWidget {
  final String bandId;
  final String eventId;
  final BandEvent? initialEvent;
  final bool embedded;

  const EventResultsPage({
    super.key,
    required this.bandId,
    required this.eventId,
    this.initialEvent,
    this.embedded = false,
  });

  @override
  State<EventResultsPage> createState() => _EventResultsPageState();
}

class _EventResultsPageState extends State<EventResultsPage> {
  BandEvent? _event;
  StreamSubscription<BandEvent?>? _eventSubscription;
  AppState? _observedAppState;
  String? _observedUid;
  String? _observedBandId;
  String? _bandName;
  List<BandMember> _members = [];
  Map<String, UserProfile> _cachedProfiles = {};
  List<BandEvent> _linkedSubEvents = [];
  bool _isLoading = true;
  String? _errorMessage;

  (Object?, String)? _activeGroupKey;
  final _partAnchors = <String, GlobalKey>{};

  void _selectSummaryEntry(String partId, String? group) {
    setState(() {
      _activeGroupKey = group == null ? null : (partId, group);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _partAnchors[partId]?.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    _loadData();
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
    setState(() {
      _event = null;
      _members = [];
      _cachedProfiles = {};
      _linkedSubEvents = [];
      _isLoading = false;
      _errorMessage = 'Event results are no longer available.';
    });
  }

  @override
  void dispose() {
    _observedAppState?.removeListener(_onSessionChanged);
    _eventSubscription?.cancel();
    super.dispose();
  }

  void _subscribeToEvent() {
    _eventSubscription?.cancel();
    final targetId = _event?.id ?? widget.eventId;
    final appState = Provider.of<AppState>(context, listen: false);
    final uid=appState.currentUserId;
    final selectedBand=appState.activeBandId;
    _eventSubscription = appState.firebaseService
        .subscribeToManagerBandEvent(widget.bandId, targetId)
        .listen((updatedEvent) {
      if (mounted) {
        setState(() {
          if(appState.currentUserId!=uid || appState.activeBandId!=selectedBand){
            _event=null;_errorMessage='Event results are no longer available.';
          }else{
            _event=updatedEvent;
            if (updatedEvent == null) {
              _errorMessage='Event results are no longer available.';
            }
          }
        });
      }
    },onError:(_){
      if (mounted) {
        setState(() {
          _event=null;_errorMessage='Event results are no longer available.';
        });
      }
    });
  }

  Future<void> _loadData() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _event = null;
      _members=[];
      _cachedProfiles={};
    });

    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final uid=appState.currentUserId;
      final selectedBand=appState.activeBandId;
      if(uid==null || !await appState.firebaseService.canManageBandEventAsync(widget.bandId) ||
          !mounted || appState.currentUserId!=uid || appState.activeBandId!=selectedBand){
        if (mounted) {
          setState(() {
            _isLoading=false;
            _errorMessage='Only current Bandleaders and admins can view event results.';
          });
        }
        return;
      }
      _event=await appState.firebaseService.getManagerBandEventOnceAsync(widget.bandId,widget.eventId);
      if(!mounted || appState.currentUserId!=uid || appState.activeBandId!=selectedBand){
        if (mounted) {
          setState(() {_event=null;_isLoading=false;
            _errorMessage='Event results are no longer available.';});
        }
        return;
      }
      if(_event==null){setState((){_isLoading=false;
        _errorMessage='Event results are no longer available.';});return;}
      _subscribeToEvent();

      if (!widget.embedded) {
        // Resolve band name safely
        if (appState.activeBandId == widget.bandId &&
            appState.activeBandName != null &&
            appState.activeBandName!.trim().isNotEmpty) {
          _bandName = appState.activeBandName!.trim();
        }
        try {
          final band = await appState.firebaseService.getBandInfoAsync(widget.bandId);
          if (band?.name != null && band!.name!.trim().isNotEmpty) {
            _bandName = band.name!.trim();
          }
        } catch (e) {
          debugPrint('[EventResultsPage] Error fetching band info: $e');
        }
      }

      // Load band members (current roster)
      final members = await appState.firebaseService.getBandMembersAsync(widget.bandId);
      _members = members;

      // An inline result must always describe the event being finalized.
      if (!widget.embedded) {
        // Load band events for occurrence switcher & event fallback
        final allEvents = await appState.firebaseService.getManagerBandEventsListAsync(widget.bandId);
        if (_event == null) {
          final found = allEvents.where((e) => e.id == widget.eventId);
          if (found.isNotEmpty) {
            _event = found.first;
          }
        }

        // Check linked occurrences
        final current = _event;
        if (current != null) {
          final parentId = current.parentEventId;
          if (parentId != null && parentId.isNotEmpty) {
            final linked = allEvents.where((e) => e.parentEventId == parentId && e.id != parentId).toList();
            linked.sort((a, b) => (a.subEventSequence ?? 0).compareTo(b.subEventSequence ?? 0));
            _linkedSubEvents = linked;
          } else {
            final children = allEvents.where((e) => e.parentEventId == current.id).toList();
            if (children.isNotEmpty) {
              final linked = children;
              linked.sort((a, b) => (a.subEventSequence ?? 0).compareTo(b.subEventSequence ?? 0));
              _linkedSubEvents = linked;
            } else {
              _linkedSubEvents = [];
            }
          }
        }
      }

      // Collect user IDs for profile caching
      final Set<String> userIdsToFetch = {};
      for (final m in _members) {
        if (m.userId != null && m.userId!.isNotEmpty) {
          userIdsToFetch.add(m.userId!);
        }
      }

      if (_event != null) {
        for (final k in _event!.responses.keys) {
          if (k.isNotEmpty) userIdsToFetch.add(k);
        }
        for (final k in _event!.externalInvitees.keys) {
          if (k.isNotEmpty) userIdsToFetch.add(k);
        }
        for (final sub in _event!.substituteAssignments.values) {
          if (sub.assignedUserId.isNotEmpty) userIdsToFetch.add(sub.assignedUserId);
          if (sub.replacedMemberId != null && sub.replacedMemberId!.isNotEmpty) {
            userIdsToFetch.add(sub.replacedMemberId!);
          }
        }
        for (final userMap in _event!.scheduleResponses.values) {
          for (final uid in userMap.keys) {
            if (uid.isNotEmpty) userIdsToFetch.add(uid);
          }
        }
      }

      final Map<String, UserProfile> profiles = {};
      await Future.wait(userIdsToFetch.map((userId) async {
        try {
          final profile = await appState.firebaseService.getUserProfileAsync(userId);
          if (profile != null) {
            profiles[userId] = profile;
          }
        } catch (_) {}
      }));

      if (mounted && appState.currentUserId==uid && appState.activeBandId==selectedBand) {
        setState(() {
          _cachedProfiles = profiles;
          _isLoading = false;
        });
      } else if(mounted) {
        setState((){_event=null;_isLoading=false;
          _errorMessage='Event results are no longer available.';});
      }
    } catch (e) {
      debugPrint('[EventResultsPage] Error loading data: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Failed to load event results. Please try again.';
        });
      }
    }
  }

  String? _getPrimarySkill(String userId) {
    final profile = _cachedProfiles[userId];
    if (profile != null) {
      if (profile.mainInstrument != null && profile.mainInstrument!.trim().isNotEmpty) {
        return profile.mainInstrument!.trim();
      }
    }
    return null;
  }

  String? _memberResultLabel(BandMember member, String uid, BandEvent event) {
    if (uid == event.createdBy) {
      final role = bandMemberRoleLabel(member.role);
      return role == 'Bandleader' ? role : 'Event Creator';
    }
    return _getPrimarySkill(uid);
  }

  List<_EventResultScheduleItem> _buildResultScheduleItems(BandEvent event) {
    final List<_EventResultScheduleItem> items = [];

    // Confirmed substitutes for the event
    final confirmedSubs = <SubstituteResultItem>[];
    final scheduleIdCounts = <String, int>{};
    for (final item in event.rehearsals) {
      scheduleIdCounts.update(item.id, (count) => count + 1, ifAbsent: () => 1);
    }
    final Set<String> claimedSlotOrRequestIds = {};
    final Set<String> revokedOrCancelledIds = {};

    for (final entry in event.substituteAssignments.entries) {
      final slotId = entry.key;
      final sub = entry.value;

      if (sub.status == 'revoked' || sub.status == 'cancelled') {
        if (sub.assignedUserId.trim().isNotEmpty) revokedOrCancelledIds.add(sub.assignedUserId.trim());
        if (sub.subRequestId != null && sub.subRequestId!.trim().isNotEmpty) {
          revokedOrCancelledIds.add(sub.subRequestId!.trim());
        }
        revokedOrCancelledIds.add(slotId);
        continue;
      }

      if (!sub.isConfirmedAssignment) continue;

      final profile = _cachedProfiles[sub.assignedUserId];
      final name = (sub.assignedUserName != null && sub.assignedUserName!.trim().isNotEmpty)
          ? sub.assignedUserName!.trim()
          : (profile?.displayName ?? profile?.nickname ?? 'Substitute');
      final primarySkill = (sub.instrument != null && sub.instrument!.trim().isNotEmpty)
          ? sub.instrument!.trim()
          : _getPrimarySkill(sub.assignedUserId);

      String? replacedName = sub.replacedMemberName;
      if ((replacedName == null || replacedName.trim().isEmpty) && sub.replacedMemberId != null) {
        final repProfile = _cachedProfiles[sub.replacedMemberId];
        replacedName = repProfile?.displayName ?? repProfile?.nickname;
      }

      claimedSlotOrRequestIds.add(slotId);
      if (sub.subRequestId != null && sub.subRequestId!.trim().isNotEmpty) {
        claimedSlotOrRequestIds.add(sub.subRequestId!.trim());
      }
      claimedSlotOrRequestIds.add('${sub.assignedUserId.trim()}|$slotId');

      confirmedSubs.add(
        SubstituteResultItem(
          slotId: slotId,
          scheduleItemId: sub.scheduleItemId,
          assignedUserId: sub.assignedUserId.trim(),
          substituteName: name,
          primarySkill: primarySkill,
          replacedMemberName: replacedName,
          isFromLegacyExternalInvitee: false,
        ),
      );
    }

    for (final entry in event.externalInvitees.entries) {
      final userId = entry.key.trim();
      final invitee = entry.value;
      final isSubSource = invitee.source == 'subRequest' ||
          (invitee.subRequestId != null && invitee.subRequestId!.trim().isNotEmpty);
      final isAttending = classifyEventResponse(invitee.status) == EventResponseStatus.yes;

      if (isSubSource && isAttending) {
        final isRevoked = revokedOrCancelledIds.contains(userId) ||
            (invitee.subRequestId != null && revokedOrCancelledIds.contains(invitee.subRequestId!.trim()));
        if (isRevoked) continue;

        final isAlreadyClaimed = claimedSlotOrRequestIds.contains(userId) ||
            (invitee.subRequestId != null && claimedSlotOrRequestIds.contains(invitee.subRequestId!.trim())) ||
            claimedSlotOrRequestIds.contains('$userId|${invitee.subRequestId ?? ''}');

        if (!isAlreadyClaimed) {
          final profile = _cachedProfiles[userId];
          final name = invitee.displayName ?? profile?.displayName ?? profile?.nickname ?? 'Substitute';
          final primarySkill = (invitee.instrument != null && invitee.instrument!.trim().isNotEmpty)
              ? invitee.instrument!.trim()
              : _getPrimarySkill(userId);

          confirmedSubs.add(
            SubstituteResultItem(
              slotId: invitee.subRequestId ?? userId,
              assignedUserId: userId,
              substituteName: name,
              primarySkill: primarySkill,
              isFromLegacyExternalInvitee: true,
            ),
          );
        }
      }
    }

    if (event.rehearsals.isEmpty) {
      // 1. Process Single Event (No attached schedule items)
      final mainYes = <MemberResultItem>[];
      final mainNo = <MemberResultItem>[];
      final mainUncertain = <MemberResultItem>[];
      final mainNoAnswer = <MemberResultItem>[];

      final Set<String> processedUserIds = {};

      for (final member in _members) {
        final uid = member.userId;
        if (uid == null || uid.isEmpty) continue;
        if (event.excludedMemberIds.contains(uid)) continue;
        processedUserIds.add(uid);

        final profile = _cachedProfiles[uid];
        final name = profile?.displayName ??
            profile?.nickname ??
            ((member.nickname != null && member.nickname!.trim().toLowerCase() != 'leader') ? member.nickname : null) ??
            'Unknown Member';
        final primarySkill = _memberResultLabel(member, uid, event);

        final resp = event.responses[uid];
        final status = classifyEventResponse(resp?.status);
        final reason = status == EventResponseStatus.uncertain ? (resp?.uncertainReason ?? resp?.comment) : resp?.comment;

        final item = MemberResultItem(
          userId: uid,
          displayName: name,
          primarySkill: primarySkill,
          reason: reason,
          responseStatus: status,
        );

        if (status == EventResponseStatus.yes) {
          mainYes.add(item);
        } else if (status == EventResponseStatus.no) {
          mainNo.add(item);
        } else if (status == EventResponseStatus.uncertain) {
          mainUncertain.add(item);
        } else {
          mainNoAnswer.add(item);
        }
      }

      // External invitees who are not substitutes
      for (final entry in event.externalInvitees.entries) {
        final uid = entry.key;
        if (processedUserIds.contains(uid)) continue;
        final invitee = entry.value;
        final isSub = invitee.source == 'subRequest' || (invitee.subRequestId != null && invitee.subRequestId!.isNotEmpty);
        if (isSub) continue;

        final profile = _cachedProfiles[uid];
        final name = invitee.displayName ?? profile?.displayName ?? profile?.nickname ?? 'Guest';
        final primarySkill = (invitee.instrument != null && invitee.instrument!.isNotEmpty)
            ? invitee.instrument!
            : _getPrimarySkill(uid);
        final status = classifyEventResponse(invitee.status);
        final reason = invitee.comment;

        final item = MemberResultItem(
          userId: uid,
          displayName: name,
          primarySkill: primarySkill,
          reason: status == EventResponseStatus.uncertain ? reason : null,
          isGuest: true,
          responseStatus: status,
        );

        if (status == EventResponseStatus.yes) {
          mainYes.add(item);
        } else if (status == EventResponseStatus.no) {
          mainNo.add(item);
        } else if (status == EventResponseStatus.uncertain) {
          mainUncertain.add(item);
        } else {
          mainNoAnswer.add(item);
        }
      }

      items.add(
        _EventResultScheduleItem(
          index: 0,
          isMain: true,
          scheduleItemId: null,
          type: event.eventType.isNotEmpty && event.eventType.toLowerCase() != 'event' ? event.eventType : 'Main Event',
          title: null,
          yesMembers: mainYes,
          noMembers: mainNo,
          uncertainMembers: mainUncertain,
          noAnswerMembers: mainNoAnswer,
          substitutes: confirmedSubs.where((sub) => sub.scheduleItemId == null).toList(),
        ),
      );
    } else {
      // 2. Process Attached Schedule Items (1..N) — parent container is NOT Event 1
      for (final (index, rehearsal) in sortedBandEventSchedule(event.rehearsals).indexed) {
        final schedYes = <MemberResultItem>[];
        final schedNo = <MemberResultItem>[];
        final schedUncertain = <MemberResultItem>[];
        final schedNoAnswer = <MemberResultItem>[];

        final scheduleResponses = event.scheduleResponses[rehearsal.id] ?? {};

        for (final member in _members) {
          final uid = member.userId;
          if (uid == null || uid.isEmpty) continue;
          if (event.excludedMemberIds.contains(uid)) continue;

          final profile = _cachedProfiles[uid];
          final name = profile?.displayName ??
              profile?.nickname ??
              ((member.nickname != null && member.nickname!.trim().toLowerCase() != 'leader') ? member.nickname : null) ??
              'Unknown Member';
          final primarySkill = _memberResultLabel(member, uid, event);

          final resp = scheduleResponses[uid];
          final status = classifyEventResponse(resp?.status);
          final reason = resp?.uncertainReason ?? resp?.comment;

          final item = MemberResultItem(
            userId: uid,
            displayName: name,
            primarySkill: primarySkill,
            reason: status == EventResponseStatus.uncertain ? reason : null,
            responseStatus: status,
          );

          if (status == EventResponseStatus.yes) {
            schedYes.add(item);
          } else if (status == EventResponseStatus.no) {
            schedNo.add(item);
          } else if (status == EventResponseStatus.uncertain) {
            schedUncertain.add(item);
          } else {
            schedNoAnswer.add(item);
          }
        }

        items.add(
          _EventResultScheduleItem(
            index: index + 1,
            isMain: false,
            scheduleItemId: rehearsal.id,
            type: rehearsal.type,
            title: bandEventScheduleItemTitle(rehearsal, event.title),
            date: rehearsal.date,
            dateTime: formatBandEventScheduleItemDateTime(rehearsal),
            venue: rehearsal.venue,
            location: rehearsal.location,
            description: rehearsal.description,
            yesMembers: schedYes,
            noMembers: schedNo,
            uncertainMembers: schedUncertain,
            noAnswerMembers: schedNoAnswer,
            substitutes: confirmedSubs.where((sub) => sub.scheduleItemId == null ||
                (sub.scheduleItemId == rehearsal.id &&
                    scheduleIdCounts[rehearsal.id] == 1)).toList(),
          ),
        );
      }
    }

    return items;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'RSVP RESULTS',
        showBack: true,
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading && (widget.embedded || _event == null)) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primaryAccent),
      );
    }

    if (_errorMessage != null && _event == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: AppTheme.danger, size: 48),
              const SizedBox(height: 16),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryAccent),
                onPressed: _loadData,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text('Retry', style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
      );
    }

    final event = _event;
    if (event == null) {
      return Center(
        child: Text(
          'Event not found.',
          style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 14),
        ),
      );
    }

    final scheduleItems = _buildResultScheduleItems(event);
    final hasSchedule = event.rehearsals.isNotEmpty;
    final responseIds = bandEventRsvpScheduleIds(event.rehearsals);
    final showOverviewMetadata = event.rehearsals.length <= 1;
    _partAnchors.removeWhere((id, _) => !responseIds.contains(id));
    final content = <Widget>[
          // Linked Occurrences Switcher if multiple parts exist
          if (!widget.embedded && _linkedSubEvents.length > 1)
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'SWITCH EVENT OCCURRENCE (${_linkedSubEvents.length} PARTS)',
                    style: GoogleFonts.outfit(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryAccent,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _linkedSubEvents.map((subEvent) {
                      final isSelected = subEvent.id == _event?.id;
                      final seq = subEvent.subEventSequence ?? (_linkedSubEvents.indexOf(subEvent) + 1);
                      return ChoiceChip(
                        label: Text('Part $seq (${subEvent.title})'),
                        selected: isSelected,
                        selectedColor: AppTheme.primaryAccent.withOpacity(0.3),
                        backgroundColor: const Color(0xFF16132D),
                        labelStyle: GoogleFonts.inter(
                          fontSize: 12,
                          color: isSelected ? Colors.white : AppTheme.textSecondary,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
                        onSelected: (selected) {
                          if (selected && mounted) {
                            setState(() {
                              _event = subEvent;
                              _activeGroupKey = null;
                            });
                            _subscribeToEvent();
                          }
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),

          if (!widget.embedded && event.isLocked && !showOverviewMetadata)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: _buildFinalizedBadge(),
              ),
            ),

          if (!widget.embedded)
            BandEventOverviewCard(
              event: event,
              bandName: _bandName,
              trailing: event.isLocked && showOverviewMetadata ? _buildFinalizedBadge() : null,
              legacyDescription: hasSchedule || event.description.trim().isEmpty
                  ? null
                  : EventDescriptionTile(event.description),
            ),

          // Render Results for Schedule Items (Single Event or Multi-Schedule)
          ...scheduleItems.map((item) {
            final specificType = bandEventSpecificTypeLabel(item.type);
            final itemType = specificType == null
                ? ''
                : ' · ${specificType.toUpperCase()}';
            final venueAddress = formatBandEventVenueAddress(item.venue, item.location);
            final itemTitle = item.title;
            final titleSuffix = itemTitle == null ? '' : ' · "$itemTitle"';
            final itemHeader = hasSchedule
                ? 'EVENT ${item.index}$itemType$titleSuffix'
                : 'ATTENDANCE RESPONSES';

            final Object? responseKey = responseIds.contains(item.scheduleItemId)
                ? item.scheduleItemId
                : item.index;
            final yesKey = (responseKey, 'YES');
            final noKey = (responseKey, 'NO');
            final uncertainKey = (responseKey, 'UNCERTAIN');
            final noAnswerKey = (responseKey, 'NO_ANSWER');
            final subsKey = (responseKey, 'SUBSTITUTES');

            final isYesActive = _activeGroupKey == yesKey;
            final isNoActive = _activeGroupKey == noKey;
            final isUncertainActive = _activeGroupKey == uncertainKey;
            final isNoAnswerActive = _activeGroupKey == noAnswerKey;
            final isSubsActive = _activeGroupKey == subsKey;

            return Container(
              key: widget.embedded
                  ? ValueKey(('result', responseKey))
                  : responseKey is String
                      ? ValueKey<String>(responseKey)
                      : ValueKey<int>(item.index),
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.cardBackground,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF2E2A4E), width: 1),
              ),
              child: Column(
                key: responseKey is String
                    ? _partAnchors.putIfAbsent(responseKey, GlobalKey.new)
                    : null,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!widget.embedded || scheduleItems.length > 1)
                    Text(
                      itemHeader,
                      style: GoogleFonts.outfit(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 0.5,
                      ),
                    ),
                  if (!widget.embedded && hasSchedule && item.dateTime.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      item.dateTime,
                      style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ],
                  if (!widget.embedded && event.isLocked && hasSchedule)
                    FinalizedBandEventFields(
                      venue: item.venue,
                      address: item.location,
                      description: item.description,
                    ),
                  if (!widget.embedded && !event.isLocked && venueAddress != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      venueAddress,
                      style: GoogleFonts.inter(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ],
                  if (hasSchedule && (widget.embedded || !event.isLocked) && item.description.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    EventDescriptionTile(
                      item.description,
                      key: ValueKey((event.id, responseKey, 'description')),
                      initiallyExpanded: !widget.embedded,
                    ),
                  ],
                  const SizedBox(height: 10),

                  // Compact Single Row of Clickable Filter Pills (Scrollable for narrow screens)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _buildResultFilterPill(
                          icon: Icons.check_circle_outline_rounded,
                          label: 'YES (${item.yesMembers.length})',
                          color: AppTheme.success,
                          isSelected: isYesActive,
                          onTap: () {
                            setState(() {
                              _activeGroupKey = isYesActive ? null : yesKey;
                            });
                          },
                        ),
                        const SizedBox(width: 6),
                        _buildResultFilterPill(
                          icon: Icons.cancel_outlined,
                          label: 'NO (${item.noMembers.length})',
                          color: AppTheme.danger,
                          isSelected: isNoActive,
                          onTap: () {
                            setState(() {
                              _activeGroupKey = isNoActive ? null : noKey;
                            });
                          },
                        ),
                        const SizedBox(width: 6),
                        _buildResultFilterPill(
                          icon: Icons.help_outline_rounded,
                          label: 'UNCERTAIN (${item.uncertainMembers.length})',
                          color: AppTheme.warning,
                          isSelected: isUncertainActive,
                          onTap: () {
                            setState(() {
                              _activeGroupKey = isUncertainActive ? null : uncertainKey;
                            });
                          },
                        ),
                        const SizedBox(width: 6),
                        _buildResultFilterPill(
                          icon: Icons.radio_button_unchecked_rounded,
                          label: 'NO ANSWER (${item.noAnswerMembers.length})',
                          color: AppTheme.textSecondary,
                          isSelected: isNoAnswerActive,
                          onTap: () {
                            setState(() {
                              _activeGroupKey = isNoAnswerActive ? null : noAnswerKey;
                            });
                          },
                        ),
                        const SizedBox(width: 6),
                        _buildResultFilterPill(
                          icon: Icons.person_search_outlined,
                          label: 'SUBSTITUTES (${item.substitutes.length})',
                          color: Colors.purpleAccent,
                          isSelected: isSubsActive,
                          onTap: () {
                            setState(() {
                              _activeGroupKey = isSubsActive ? null : subsKey;
                            });
                          },
                        ),
                      ],
                    ),
                  ),

                  // Expanded Member / Substitute List
                  if (isYesActive)
                    _buildMemberListContainer('YES Respondents (${item.yesMembers.length})', item.yesMembers, AppTheme.success, event.id, item.scheduleItemId),
                  if (isNoActive)
                    _buildMemberListContainer('NO Respondents (${item.noMembers.length})', item.noMembers, AppTheme.danger, event.id, item.scheduleItemId),
                  if (isUncertainActive)
                    _buildMemberListContainer('UNCERTAIN Respondents (${item.uncertainMembers.length})', item.uncertainMembers, AppTheme.warning, event.id, item.scheduleItemId),
                  if (isNoAnswerActive)
                    _buildMemberListContainer('NO ANSWER (${item.noAnswerMembers.length})', item.noAnswerMembers, AppTheme.textSecondary, event.id, item.scheduleItemId),
                  if (isSubsActive)
                    _buildSubstituteListContainer('Confirmed Substitutes (${item.substitutes.length})', item.substitutes, Colors.purpleAccent),
                ],
              ),
            );
          }),
          if (event.requireResponse && scheduleItems.length > 1)
            if (responseIds.length == scheduleItems.length)
              _RsvpSummary(
                key: ValueKey(('summary', event.id)),
                items: scheduleItems,
                onSelect: _selectSummaryEntry,
              )
            else
              const Text('RSVP summary unavailable. Some event parts lack a unique ID.'),
    ];
    if (widget.embedded) return Column(children: content);
    // Keep all six possible parts mounted so even the first one can be
    // reached from the summary after it has scrolled out of view.
    return SafeArea(child: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: content),
    ));
  }

  Widget _buildFinalizedBadge() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.success.withOpacity(0.2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.success.withOpacity(0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.lock_outline_rounded,
            size: 12,
            color: AppTheme.success,
          ),
          const SizedBox(width: 4),
          Text(
            'Finalized',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: AppTheme.success,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultFilterPill({
    required IconData icon,
    required String label,
    required Color color,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected ? color.withOpacity(0.25) : const Color(0xFF16132D),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? color : const Color(0xFF2E2A4E),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: isSelected ? color : color.withOpacity(0.8)),
            const SizedBox(width: 4),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                color: isSelected ? Colors.white : color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMemberListContainer(
    String title,
    List<MemberResultItem> list,
    Color color,
    String? eventId,
    String? scheduleItemId,
  ) {
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text('No members in this category.', style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary)),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF16132D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.bold, color: color),
          ),
          const SizedBox(height: 8),
          ...list.map((m) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 11,
                    backgroundColor: color.withOpacity(0.2),
                    child: Text(
                      m.displayName.isNotEmpty ? m.displayName[0].toUpperCase() : 'M',
                      style: GoogleFonts.inter(color: color, fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                m.displayName,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (m.primarySkill != null && m.primarySkill!.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryAccent.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  m.primarySkill!,
                                  style: GoogleFonts.inter(
                                    fontSize: 10,
                                    color: AppTheme.primaryAccent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (m.reason != null && m.reason!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            '"${m.reason!}"',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (eventId != null &&
                      m.userId != _observedUid &&
                      m.reason?.trim().isNotEmpty == true &&
                      m.reason != 'Content removed by moderation.')
                    ReportAction(
                      kind: m.isGuest
                          ? 'guest_rsvp_note'
                          : scheduleItemId == null
                              ? 'event_rsvp_note'
                              : 'schedule_rsvp_note',
                      itemId: m.userId,
                      containerId: widget.bandId,
                      eventId: eventId,
                      scheduleItemId: scheduleItemId,
                      tooltip: 'Report RSVP note',
                      compact: true,
                    ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildSubstituteListContainer(String title, List<SubstituteResultItem> list, Color color) {
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text('No substitutes assigned.', style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary)),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF16132D),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.bold, color: color),
          ),
          const SizedBox(height: 8),
          ...list.map((sub) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 11,
                    backgroundColor: color.withOpacity(0.2),
                    child: Text(
                      sub.substituteName.isNotEmpty ? sub.substituteName[0].toUpperCase() : 'S',
                      style: GoogleFonts.inter(color: color, fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                sub.substituteName,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (sub.primarySkill != null && sub.primarySkill!.isNotEmpty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: Colors.purpleAccent.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  sub.primarySkill!,
                                  style: GoogleFonts.inter(
                                    fontSize: 10,
                                    color: Colors.purpleAccent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (sub.replacedMemberName != null && sub.replacedMemberName!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            'Replacing ${sub.replacedMemberName!}',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
