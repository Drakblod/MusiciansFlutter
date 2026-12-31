import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/band_event.dart';
import '../models/sub_request.dart';
import '../utils/sub_request_card_helper.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';
import 'event_details_page.dart';
import 'event_results_page.dart';
import 'create_event_page.dart';
import '../utils/date_parser.dart';
import '../utils/rsvp_deadline_utils.dart';
import '../utils/band_event_presentation.dart';
import '../controllers/global_create_event_launcher.dart';

enum EventTabType { newEvents, upcoming, past }

class ManageEventsScreen extends StatefulWidget {
  final String? initialBandId;
  final bool embedded;
  final DateTime Function()? clock;

  const ManageEventsScreen({
    super.key,
    this.initialBandId,
    this.embedded = false,
    this.clock,
  });

  @override
  State<ManageEventsScreen> createState() => _ManageEventsScreenState();
}

class _ManageEventsScreenState extends State<ManageEventsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();

  Map<String, String> _userBands = {};
  Map<String, String> _userRoles = {}; // bandId -> role
  bool _isLoading = true;
  String _searchQuery = '';

  // All loaded events: bandId -> List<BandEvent>
  final Map<String, List<BandEvent>> _bandEventsMap = {};
  final List<StreamSubscription<List<BandEvent>>> _subscriptions = [];
  StreamSubscription<List<SubRequest>>? _ownSubscription;
  List<SubRequest> _ownPositions = const [];
  AppState? _observedAppState;
  String? _observedUid;
  String? _observedBandId;
  int _sessionEpoch = 0;
  Timer? _rsvpRefresh;
  DateTime get _now => (widget.clock ?? DateTime.now)();

  // A deadline can pass while Events stays open without a new Firebase snapshot.
  void _scheduleRsvpRefresh() {
    _rsvpRefresh?.cancel();
    final now = _now.millisecondsSinceEpoch;
    int? next;
    for (final request in _ownPositions) {
      final end = subRequestExpirationBoundary(request)?.millisecondsSinceEpoch;
      if (end != null && end > now && (next == null || end < next)) next = end;
    }
    if (widget.embedded) {
      for (final event in _bandEventsMap.values.expand((events) => events)) {
        if (!event.requireResponse || event.isLocked) continue;
        final deadline = RsvpDeadlineUtils.calculateEffectiveRsvpDeadlineMs(event);
        if (deadline != null && deadline > now && (next == null || deadline < next)) {
          next = deadline;
        }
      }
    }
    if (next != null) {
      final delay = Duration(milliseconds: (next - now).clamp(1, Duration.millisecondsPerDay));
      _rsvpRefresh = Timer(delay, () {
        setState(() {});
        _scheduleRsvpRefresh();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadBandsAndEvents();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appState = Provider.of<AppState>(context, listen: false);
    if (identical(_observedAppState, appState)) {
      return;
    }
    final replacedState = _observedAppState != null;
    _observedAppState?.removeListener(_onSessionChanged);
    _observedAppState = appState;
    _observedUid = appState.currentUserId;
    _observedBandId = appState.activeBandId;
    appState.addListener(_onSessionChanged);
    if (replacedState) _onSessionChanged(force: true);
  }

  void _onSessionChanged({bool force = false}) {
    final appState = _observedAppState;
    if (appState == null ||
        (!force && appState.currentUserId == _observedUid &&
            appState.activeBandId == _observedBandId)) {
      return;
    }
    _observedUid = appState.currentUserId;
    _observedBandId = appState.activeBandId;
    _sessionEpoch++;
    unawaited(_ownSubscription?.cancel());
    _ownPositions = const [];
    _rsvpRefresh?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    if (!mounted) return;
    setState(() {
      _userBands = {};
      _userRoles = {};
      _bandEventsMap.clear();
      _isLoading = false;
    });
    if (_observedUid != null) {
      unawaited(_loadBandsAndEvents());
    }
  }

  @override
  void dispose() {
    _observedAppState?.removeListener(_onSessionChanged);
    _rsvpRefresh?.cancel();
    unawaited(_ownSubscription?.cancel());
    _tabController.dispose();
    _searchController.dispose();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    super.dispose();
  }

  Future<void> _loadBandsAndEvents() async {
    final epoch = _sessionEpoch;
    setState(() => _isLoading = true);
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();

    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final userId = appState.currentUserId;
      if (userId == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final bands = await appState.firebaseService.getUserBandsAsync(userId);
      if (!mounted || epoch != _sessionEpoch || appState.currentUserId != userId) return;
      final Map<String, String> roles = {};

      for (final bandId in bands.keys) {
        try {
          final role = await appState.firebaseService.getUserBandRoleAsync(bandId, userId);
          roles[bandId] = (role ?? '').trim().toLowerCase();
        } catch (_) {
          roles[bandId] = 'member';
        }
        if (!mounted || epoch != _sessionEpoch || appState.currentUserId != userId) return;
      }

      if (mounted) {
        setState(() {
          _userBands = bands;
          _userRoles = roles;
        });
      }

      if (bands.keys.any(_isLeaderOrAdmin)) {
        _watchOwnPositions(appState, userId, epoch);
      }

      // Subscribe to events for each band
      for (final bandId in bands.keys) {
        final sub = appState.firebaseService.subscribeToBandEvents(bandId).listen((events) {
          if (mounted && epoch == _sessionEpoch && appState.currentUserId == userId) {
            setState(() {
              _bandEventsMap[bandId] = events;
              _isLoading = false;
            });
            _scheduleRsvpRefresh();
          }
        });
        _subscriptions.add(sub);
      }

      if (bands.isEmpty && mounted) {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      debugPrint("Error loading manage events data: $e");
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // Standalone positions have no band event or RSVP. Never synthesize one
  // or include requests from the public/candidate feed in a manager's list.
  void _watchOwnPositions(AppState state, String uid, int epoch) {
    unawaited(_ownSubscription?.cancel());
    void update(List<SubRequest> requests) {
      if (!mounted || epoch != _sessionEpoch || state.currentUserId != uid) return;
      setState(() {
        _ownPositions = requests.where((request) {
          final band = request.bandId ?? '';
          final event = request.eventId?.trim() ?? '';
          return _isLeaderOrAdmin(band) &&
              isCreatorOfSubRequest(request, uid) &&
              (event.isEmpty || event == 'freelance_event') &&
              (request.requestType ?? request.role)?.trim().toLowerCase() == 'substitute';
        }).toList();
      });
      _scheduleRsvpRefresh();
    }

    try {
      _ownSubscription = state.firebaseService.watchOwnRequests().listen(
        update,
        onError: (Object _) => update(const []),
      );
    } catch (error) {
      debugPrint('Could not subscribe to published positions: $error');
      update(const []);
    }
  }

  List<SubRequest> _visiblePositions() {
    final query = _searchQuery.toLowerCase();
    final selected = widget.initialBandId;
    final positions = filterActiveManageRequests(_ownPositions, now: _now)
        .where((r) => (selected == null || selected == r.bandId) &&
            (query.isEmpty || [r.eventTitle, r.voicePart, r.location, r.bandName,
              r.eventType, r.description].any((v) => v?.toLowerCase().contains(query) ?? false)))
        .toList();
    positions.sort((a, b) => (a.date ?? '').compareTo(b.date ?? ''));
    return positions;
  }

  Widget _positionCard(SubRequest request) {
    final date = formatSubRequestDateTime(
      date: request.date, startTime: request.startTime, endTime: request.endTime,
    );
    final details = [request.bandName, request.voicePart, date, request.location]
        .whereType<String>().where((s) => s.trim().isNotEmpty).join(' · ');
    return Card(
      color: const Color(0xFF141029),
      child: ListTile(
        title: Text((request.eventTitle?.trim().isNotEmpty ?? false)
            ? request.eventTitle! : 'Substitute Request',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        subtitle: Text(details, style: const TextStyle(color: AppTheme.textSecondary)),
        trailing: const Icon(Icons.chevron_right, color: AppTheme.primaryAccent),
        onTap: () => Navigator.pushNamed(context, '/sub-request-response-details',
            arguments: {'subRequest': request}),
      ),
    );
  }

  IconData _getEventTypeIcon(String type) {
    if (type == 'Soundcheck') return Icons.tune_rounded;
    if (type == 'Club gig') return Icons.nightlife_rounded;
    if (type == 'Concert') return Icons.stadium_rounded;
    if (type == 'Show') return Icons.theater_comedy_rounded;
    if (type == 'Private Event') return Icons.celebration_rounded;
    if (type == 'Load-in / Setup') return Icons.local_shipping_outlined;
    if (type == 'Meeting') return Icons.groups_outlined;
    if (type == 'Other') return Icons.more_horiz_rounded;
    return Icons.music_note_rounded;
  }

  bool _isLeaderOrAdmin(String bandId) {
    final role = _userRoles[bandId] ?? '';
    return role == 'leader' || role == 'admin' || role == 'mod';
  }

  List<MapEntry<String, BandEvent>> _getFilteredEvents({required EventTabType tabType}) {
    final now = _now;
    final List<MapEntry<String, BandEvent>> result = [];

    for (final bandId in _userBands.keys) {
      final events = _bandEventsMap[bandId] ?? [];
      for (final event in events) {
        final start = DateTime.tryParse(event.startDateTime)?.toLocal();
        final end = DateTime.tryParse(event.endDateTime)?.toLocal() ?? start;
        if (start == null) continue;

        final isEventUpcoming = end != null ? end.isAfter(now) : start.isAfter(now);

        bool matchesTab = false;
        switch (tabType) {
          case EventTabType.newEvents:
            matchesTab = isEventUpcoming && event.requireResponse && !event.isLocked;
            break;
          case EventTabType.upcoming:
            matchesTab = isEventUpcoming && (!event.requireResponse || event.isLocked);
            break;
          case EventTabType.past:
            matchesTab = !isEventUpcoming;
            break;
        }

        if (matchesTab) {
          if (_searchQuery.isNotEmpty) {
            final q = _searchQuery.toLowerCase();
            final titleMatch = event.title.toLowerCase().contains(q);
            final descMatch = event.description.toLowerCase().contains(q);
            final locMatch = event.location.toLowerCase().contains(q);
            final typeMatch = event.eventType.toLowerCase().contains(q);
            final bandName = (_userBands[bandId] ?? '').toLowerCase();
            final bandMatch = bandName.contains(q);

            if (!titleMatch && !descMatch && !locMatch && !typeMatch && !bandMatch) {
              continue;
            }
          }
          result.add(MapEntry(bandId, event));
        }
      }
    }

    // Sort: newEvents & upcoming ascending (closest first), past descending (most recent past first)
    result.sort((a, b) {
      final aDate = a.value.parsedStartDateTime;
      final bDate = b.value.parsedStartDateTime;
      return tabType == EventTabType.past ? bDate.compareTo(aDate) : aDate.compareTo(bDate);
    });

    return result;
  }

  Future<void> _confirmDeleteEvent(String bandId, BandEvent event) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141029),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2E2A4E)),
        ),
        title: Text(
          'Delete Event',
          style: GoogleFonts.outfit(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          'Are you sure you want to delete "${event.title}"? This action cannot be undone and will remove all RSVPs.',
          style: GoogleFonts.inter(
            color: Colors.white70,
            fontSize: 14,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(color: AppTheme.textSecondary),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.danger,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Delete',
              style: GoogleFonts.inter(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        final appState = Provider.of<AppState>(context, listen: false);
        if (event.id != null) {
          await appState.firebaseService.deleteBandEventAsync(bandId, event.id!);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Event deleted successfully.'),
                backgroundColor: AppTheme.success,
              ),
            );
          }
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Failed to delete event. Please try again.'),
              backgroundColor: AppTheme.danger,
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.embedded) ...[
          // Page Header Title
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              children: [
                const Icon(Icons.event_note_rounded, color: AppTheme.primaryAccent, size: 22),
                const SizedBox(width: 8),
                Text(
                  'EVENTS',
                  style: GoogleFonts.outfit(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],

            // Search & Filter Header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              decoration: const BoxDecoration(
                color: Color(0xFF0F0C20),
                border: Border(
                  bottom: BorderSide(color: Color(0xFF231F45), width: 1),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Search Bar
                  TextField(
                    controller: _searchController,
                    style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Search events by name, location, or type...',
                      hintStyle: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 13),
                      prefixIcon: const Icon(Icons.search, color: AppTheme.primaryAccent, size: 20),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, color: AppTheme.textSecondary, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      filled: true,
                      fillColor: const Color(0xFF141029),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF2E2A4E)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: AppTheme.primaryAccent),
                      ),
                    ),
                    onChanged: (val) {
                      setState(() => _searchQuery = val.trim());
                    },
                  ),
                  const SizedBox(height: 10),

                  // Tabs: New Events, Upcoming & Past
                  TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    indicatorColor: AppTheme.primaryAccent,
                    indicatorWeight: 3,
                    labelColor: Colors.white,
                    unselectedLabelColor: AppTheme.textSecondary,
                    labelStyle: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold),
                    tabs: [
                      Tab(text: widget.embedded ? 'NEW EVENTS' : 'NEW EVENTS (Needs RSVP)'),
                      const Tab(text: 'UPCOMING (Finalized)'),
                      const Tab(text: 'PAST EVENTS'),
                    ],
                  ),
                ],
              ),
            ),

            // Tab Views
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
                  : _userBands.isEmpty
                      ? _buildNoBandsView(context, appState)
                      : TabBarView(
                          controller: _tabController,
                          children: [
                            _buildEventListView(tabType: EventTabType.newEvents),
                            _buildEventListView(tabType: EventTabType.upcoming),
                            _buildEventListView(tabType: EventTabType.past),
                          ],
                        ),
            ),
          ],
        );

    if (widget.embedded) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: content,
        floatingActionButton: FloatingActionButton.extended(
          backgroundColor: AppTheme.primaryAccent,
          icon: const Icon(Icons.add_rounded, color: Colors.white),
          label: Text(
            'Create Event',
            style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white),
          ),
          onPressed: () => GlobalCreateEventLauncher.handleCreateBandEvent(context, appState),
        ),
      );
    }

    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'Events',
        showBack: true,
      ),
      body: SafeArea(
        child: content,
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.primaryAccent,
        icon: const Icon(Icons.add_rounded, color: Colors.white),
        label: Text(
          'Create Event',
          style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white),
        ),
        onPressed: () => GlobalCreateEventLauncher.handleCreateBandEvent(context, appState),
      ),
    );
  }

  Widget _buildNoBandsView(BuildContext context, AppState appState) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.primaryAccent.withOpacity(0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.groups_outlined,
                size: 56,
                color: AppTheme.primaryAccent,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No Bands Found',
              style: GoogleFonts.outfit(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'You need to be part of a band to create and manage band events.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 14,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryAccent,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(Icons.add, color: Colors.white),
              label: Text(
                'Create a Band',
                style: GoogleFonts.inter(fontWeight: FontWeight.bold, color: Colors.white),
              ),
              onPressed: () => Navigator.pushNamed(context, '/create-band'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEventListView({required EventTabType tabType}) {
    final eventEntries = _getFilteredEvents(tabType: tabType);

    final positions = tabType == EventTabType.newEvents ? _visiblePositions() : const <SubRequest>[];

    if (eventEntries.isEmpty && positions.isEmpty) {
      IconData emptyIcon;
      String emptyTitle;
      String emptyMessage;

      switch (tabType) {
        case EventTabType.newEvents:
          emptyIcon = Icons.mark_email_unread_outlined;
          emptyTitle = 'No New Events';
          emptyMessage = 'You have no events waiting for RSVP.';
          break;
        case EventTabType.upcoming:
          emptyIcon = Icons.event_available_outlined;
          emptyTitle = 'No Upcoming Events';
          emptyMessage = 'You have no finalized upcoming events scheduled for the selected band(s).';
          break;
        case EventTabType.past:
          emptyIcon = Icons.history_rounded;
          emptyTitle = 'No Past Events';
          emptyMessage = 'No past event history found.';
          break;
      }

      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                emptyIcon,
                size: 56,
                color: AppTheme.textSecondary.withOpacity(0.6),
              ),
              const SizedBox(height: 14),
              Text(
                emptyTitle,
                style: GoogleFonts.outfit(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _searchQuery.isNotEmpty
                    ? 'No events match "$_searchQuery".'
                    : emptyMessage,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
      itemCount: eventEntries.length + (positions.isEmpty ? 0 : positions.length + 1),
      itemBuilder: (context, index) {
        if (index == eventEntries.length) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
            child: Text('My Substitute Requests', style: GoogleFonts.outfit(
              color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17,
            )),
          );
        }
        if (index > eventEntries.length) {
          return _positionCard(positions[index - eventEntries.length - 1]);
        }
        final entry = eventEntries[index];
        final bandId = entry.key;
        final event = entry.value;
        final bandName = _userBands[bandId] ?? 'Band';
        final isAuthorized = _isLeaderOrAdmin(bandId);

        return _buildEventCard(
          context: context,
          bandId: bandId,
          bandName: bandName,
          event: event,
          isAuthorized: isAuthorized,
          tabType: tabType,
        );
      },
    );
  }

  Widget _personalRsvp(BandEvent event, String uid) {
    if (event.excludedMemberIds.contains(uid) || event.id?.isNotEmpty != true) {
      return const SizedBox.shrink();
    }

    final schedule = sortedBandEventSchedule(event.rehearsals);
    final validIds = bandEventRsvpScheduleIds(schedule);
    final pending = [
      for (final (index, item) in schedule.indexed)
        if (validIds.contains(item.id) &&
            classifyEventResponse(event.scheduleResponses[item.id]?[uid]?.status) ==
                EventResponseStatus.noAnswer)
          (index, item),
    ];
    final needsReply = schedule.isEmpty
        ? classifyEventResponse(event.responses[uid]?.status ??
                event.externalInvitees[uid]?.status) ==
            EventResponseStatus.noAnswer
        : pending.isNotEmpty;

    // Never claim completion for a schedule with missing or ambiguous IDs.
    if (!needsReply && validIds.length != schedule.length) {
      return const SizedBox.shrink();
    }
    if (needsReply &&
        RsvpDeadlineUtils.hasRsvpDeadlinePassed(
          event,
          nowMs: _now.millisecondsSinceEpoch,
        )) {
      return const SizedBox.shrink();
    }

    final color = needsReply ? AppTheme.warning : AppTheme.success;
    late final dates = DateFormat('EEE, MMM d, yyyy');
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            needsReply ? Icons.pending_actions : Icons.check_circle_outline,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  needsReply ? 'Your RSVP is needed' : 'RSVP submitted',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                // The card already shows the exact date for a single event.
                if (schedule.length > 1)
                  for (final (index, item) in pending)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        switch (DateTime.tryParse(item.date.trim())) {
                          final DateTime day => 'Event ${index + 1} · ${dates.format(day)}',
                          null => 'Event ${index + 1}',
                        },
                        style: GoogleFonts.inter(fontSize: 13, color: Colors.white),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEventCard({
    required BuildContext context,
    required String bandId,
    required String bandName,
    required BandEvent event,
    required bool isAuthorized,
    required EventTabType tabType,
  }) {
    final isRecipientRsvpOverview =
        !isAuthorized && tabType == EventTabType.newEvents;
    final showScheduledDate = widget.embedded &&
        tabType == EventTabType.newEvents && event.rehearsals.isNotEmpty;
    final timeOrDateStr = isRecipientRsvpOverview || showScheduledDate
        ? formatBandEventRsvpDate(event)
        : formatBandEventDateRange(event);
    final showEventMetadata = event.rehearsals.length <= 1;

    final sessionType = event.eventType.isNotEmpty ? event.eventType : 'Event';
    final visibleType = sessionType.toLowerCase() == 'event'
        ? null
        : isRecipientRsvpOverview
            ? bandEventSpecificTypeLabel(sessionType)
            : sessionType;
    final location = isRecipientRsvpOverview
        ? bandEventOverviewVenueAddress(event)
        : (event.location.isEmpty ? null : event.location);
    final iconData = showEventMetadata
        ? _getEventTypeIcon(sessionType)
        : Icons.event;

    final appState = Provider.of<AppState>(context, listen: false);
    final canEdit = isAuthorized && !event.isLocked;
    final canDelete = isAuthorized;

    void openEvent() {
      if (event.id != null) {
        if (isAuthorized && (event.isLocked || tabType == EventTabType.past)) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EventResultsPage(
                bandId: bandId,
                eventId: event.id!,
                initialEvent: event,
              ),
            ),
          );
        } else {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EventDetailsPage(
                bandId: bandId,
                eventId: event.id!,
                initialEvent: event,
                isFromNewEvents: tabType == EventTabType.newEvents,
              ),
            ),
          );
        }
      }
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF2E2A4E), width: 1.2),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: openEvent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row with Type, Band Name & Options
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryAccent.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(iconData, color: AppTheme.primaryAccent, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bandName,
                            style: GoogleFonts.outfit(
                              fontSize: 19,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '”${event.title}”',
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primaryAccent,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (showEventMetadata && visibleType != null) ...[
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryAccent.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                visibleType,
                                style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  color: AppTheme.primaryAccent,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (canEdit || canDelete)
                      PopupMenuButton<String>(
                        icon: const Icon(Icons.more_vert, color: AppTheme.textSecondary),
                        color: const Color(0xFF1A1635),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        onSelected: (action) async {
                          if (action == 'edit') {
                            final uid = appState.currentUserId;
                            if (uid == null || event.id == null) return;
                            final managerEvent = await appState.firebaseService
                                .getManagerBandEventOnceAsync(bandId, event.id!);
                            if (!context.mounted || appState.currentUserId != uid ||
                                managerEvent == null || managerEvent.isLocked) {
                              return;
                            }
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => CreateEventPage(
                                  bandId: bandId,
                                  existingEvent: managerEvent,
                                ),
                              ),
                            );
                          } else if (action == 'delete') {
                            _confirmDeleteEvent(bandId, event);
                          }
                        },
                        itemBuilder: (ctx) => [
                          if (canEdit)
                            PopupMenuItem(
                              value: 'edit',
                              child: Row(
                                children: [
                                  const Icon(Icons.edit_outlined, color: AppTheme.primaryAccent, size: 18),
                                  const SizedBox(width: 10),
                                  Text('Edit Event(s)', style: GoogleFonts.inter(color: Colors.white)),
                                ],
                              ),
                            ),
                          if (canDelete)
                            PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  const Icon(Icons.delete_outline, color: AppTheme.danger, size: 18),
                                  const SizedBox(width: 10),
                                  Text('Delete Event', style: GoogleFonts.inter(color: AppTheme.danger)),
                                ],
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),

              // Date & Location Info
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.calendar_today_outlined, color: AppTheme.textSecondary, size: 15),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            timeOrDateStr,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: Colors.white70,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (location != null) ...[
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(Icons.location_on_outlined, color: AppTheme.textSecondary, size: 15),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              location,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                              overflow: isRecipientRsvpOverview
                                  ? null
                                  : TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (!isRecipientRsvpOverview && event.description.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.notes_rounded, color: AppTheme.textSecondary, size: 15),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              event.description,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: Colors.white70,
                                height: 1.3,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (widget.embedded && tabType == EventTabType.newEvents)
                      if (appState.currentUserId case final String uid)
                        _personalRsvp(event, uid),
                  ],
                ),
              ),

              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFF231F45)),

              // New events use the results entry in Event Details.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (isAuthorized && tabType != EventTabType.newEvents) TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.primaryAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.analytics_outlined, size: 15),
                      label: Text(
                        'RSVPs',
                        style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      onPressed: () {
                        if (event.id != null) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => EventResultsPage(
                                bandId: bandId,
                                eventId: event.id!,
                                initialEvent: event,
                              ),
                            ),
                          );
                        }
                      },
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryAccent,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () {
                        if (event.id != null) {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => EventDetailsPage(
                                bandId: bandId,
                                eventId: event.id!,
                                initialEvent: event,
                                isFromNewEvents: tabType == EventTabType.newEvents,
                              ),
                            ),
                          );
                        }
                      },
                      child: Text(
                        'Event Details',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
