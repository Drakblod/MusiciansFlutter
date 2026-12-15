import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/sub_request.dart';
import '../models/request_management_access.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/gradient_scaffold.dart';
import '../utils/sub_request_card_helper.dart';
import '../utils/active_manage_requests.dart';
import '../utils/band_membership_policy.dart';
import '../widgets/request_management_gate.dart';
import '../services/firebase_service.dart' show PrivateDataAccessException;

class SubRequestResponsesScreen extends StatelessWidget {
  const SubRequestResponsesScreen({super.key,required this.bandId,this.clock});
  final String bandId;
  final DateTime Function()? clock;
  @override
  Widget build(BuildContext context) => RequestManagementGate(
    bandId:bandId,
    builder:(access) => _AuthorizedSubRequestResponsesScreen(bandId:bandId,clock:clock,access:access),
  );
}

class _AuthorizedSubRequestResponsesScreen extends StatefulWidget {
  final String bandId;
  final DateTime Function()? clock;

  final RequestManagementAccess access;

  const _AuthorizedSubRequestResponsesScreen({
    required this.access,
    required this.bandId,
    this.clock,
  });

  @override
  State<_AuthorizedSubRequestResponsesScreen> createState() =>
      __AuthorizedSubRequestResponsesScreenState();
}

class __AuthorizedSubRequestResponsesScreenState extends State<_AuthorizedSubRequestResponsesScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabController;
  bool get _current => mounted && widget.access.isValid;
  List<SubRequest> _substituteRequests = [];
  List<SubRequest> _memberRequests = [];
  Map<String, int> _responseCounts = {};
  Map<String, int> _viewedResponseCounts = {};
  bool _isBandAdmin = false;
  bool _isLoading = true;
  String? _loadError;
  Timer? _expirationTimer;
  final _accessSubscriptions = <StreamSubscription<dynamic>>[];
  void _cancelAccessSubscriptions() {
    for (final subscription in _accessSubscriptions) { unawaited(subscription.cancel()); }
    _accessSubscriptions.clear();
  }

  void _accessLost(
    int generation, {
    String message = 'Requests are unavailable for your current access. Please try again.',
  }) {
    if (!mounted || !_current || generation != _loadGeneration) return;
    _loadGeneration++;
    _cancelAccessSubscriptions();
    _expirationTimer?.cancel();
    setState(() {
      _substituteRequests = [];
      _memberRequests = [];
      _responseCounts = {};
      _viewedResponseCounts = {};
      _isBandAdmin = false;
      _isLoading = false;
      _loadError = message;
    });
  }

  int _loadGeneration = 0;
  AppState? _observedState;
  String? _observedUid;
  String? _observedBand;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = Provider.of<AppState>(context, listen: false);
    if (identical(state, _observedState)) return;
    _observedState?.removeListener(_sessionChanged);
    _cancelAccessSubscriptions();
    _observedState = state;
    _observedUid = state.currentUserId;
    _observedBand = state.activeBandId;
    state.addListener(_sessionChanged);
  }

  void _sessionChanged() {
    final state = _observedState;
    if (state == null || (state.currentUserId == _observedUid && state.activeBandId == _observedBand)) return;
    _observedUid = state.currentUserId;
    _observedBand = state.activeBandId;
    _loadGeneration++;
    _expirationTimer?.cancel();
    _cancelAccessSubscriptions();
    if (!mounted || !_current) return;
    setState(() {
      _substituteRequests = [];
      _memberRequests = [];
      _responseCounts = {};
      _viewedResponseCounts = {};
      _isBandAdmin = false;
    });
    unawaited(_loadRequests());
  }
  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _expireVisibleRequests();
  }

  void _scheduleExpiration() {
    _expirationTimer?.cancel();
    final now = _now;
    final boundaries =
        [..._substituteRequests, ..._memberRequests]
            .map(subRequestExpirationBoundary)
            .whereType<DateTime>()
            .where((boundary) => boundary.isAfter(now))
            .toList()
          ..sort();
    if (boundaries.isEmpty) return;
    final delay = boundaries.first.difference(now);
    // Long timers are limited on web; recheck locally at least once per day.
    _expirationTimer = Timer(
      delay > const Duration(days: 1) ? const Duration(days: 1) : delay,
      _expireVisibleRequests,
    );
  }

  void _expireVisibleRequests() {
    if (!mounted || !_current) return;
    final now = _now;
    setState(() {
      _substituteRequests = filterActiveManageRequests(
        _substituteRequests,
        now: now,
      );
      _memberRequests = filterActiveManageRequests(_memberRequests, now: now);
      final ids = [
        ..._substituteRequests,
        ..._memberRequests,
      ].map((r) => r.subRequestId ?? r.id).toSet();
      _responseCounts.removeWhere((id, _) => !ids.contains(id));
      _viewedResponseCounts.removeWhere((id, _) => !ids.contains(id));
    });
    _scheduleExpiration();
  }

  @override
  void initState() {
    _tabController = TabController(length: 2, vsync: this);
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadRequests();
  }

  @override
  void dispose() {
    _observedState?.removeListener(_sessionChanged);
    _cancelAccessSubscriptions();
    _expirationTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _loadGeneration++;
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadRequests() async {
    if (!mounted || !_current) return;
    final generation = ++_loadGeneration;
    _cancelAccessSubscriptions();
    setState(() {
      _isLoading = true;
      _loadError = null;
      _isBandAdmin = false;
      _substituteRequests = [];
      _memberRequests = [];
      _responseCounts = {};
      _viewedResponseCounts = {};
    });
    _expirationTimer?.cancel();
    final appState = Provider.of<AppState>(context, listen: false);
    final userId = appState.currentUserId;
    bool current() =>
        _current &&
        generation == _loadGeneration &&
        userId == appState.currentUserId &&
        userId == widget.access.userId;
    try {
      if (!current()) return;

      final requests = await loadActiveManageRequests(
        service: appState.firebaseService,
        scope: widget.access,
        now: () => _now,
        isCurrent: current,
        onAuthorized: (access) {
          _accessSubscriptions.add(appState.firebaseService.watchRequestManagementAccess(access).listen(
            (allowed) { if (!allowed) _accessLost(generation); },
            onError: (Object _) => _accessLost(generation),
          ));
        },
      );
      if (!current()) return;
      final bandRequests = [for (final access in requests) access.request!];
      // 3. Concurrently fetch responses count for each active request
      final Map<String, int> counts = {};
      await Future.wait(
        bandRequests.map((req) async {
          final reqId = req.subRequestId ?? req.id;
          if (reqId != null) {
            try {
              counts[reqId] = await appState.firebaseService
                  .getSubRequestResponseCountAsync(reqId);
            } on PrivateDataAccessException {
              rethrow;
            } catch (_) {
              // An unavailable response count does not hide an authorized card.
            }
          }
        }),
      );

      // 4. Categorize requests
      final List<SubRequest> subs = [];
      final List<SubRequest> members = [];
      for (final req in filterActiveManageRequests(bandRequests, now: _now)) {
        (isManageMemberRecruitment(req) ? members : subs).add(req);
      }

      final prefs = await SharedPreferences.getInstance();
      final Map<String, int> viewedMap = {};
      for (final req in bandRequests) {
        final reqId = req.subRequestId ?? req.id;
        if (reqId != null) {
          viewedMap[reqId] = prefs.getInt('viewed_resp_$reqId') ?? 0;
        }
      }

      if (!current()) return;
      setState(() {
        _isBandAdmin = BandMembershipPolicy.isRealId(widget.access.bandId);
        _substituteRequests = subs;
        _memberRequests = members;
        _responseCounts = counts;
        _viewedResponseCounts = viewedMap;
      });
      for (final request in [...subs, ...members]) {
        final id = request.subRequestId ?? request.id;
        if (id == null) continue;
        _accessSubscriptions.add(appState.firebaseService.subscribeToSubRequestResponseCount(id).listen((count) {
          if (current()) setState(() => _responseCounts[id] = count);
        }, onError: (Object _) => _accessLost(generation)));
      }
      // Re-evaluate after asynchronous counts/preferences, then arm the timer.
      _expireVisibleRequests();
    } catch (_) {
      if (current()) {
        _accessLost(generation, message: 'Could not load active requests. Retry');
      }
    } finally {
      if (_current && generation == _loadGeneration) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _deleteRequest(SubRequest request) async {
    final generation = _loadGeneration;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.cardBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFF2E2A4E), width: 1),
        ),
        title: Text(
          'Confirm Delete',
          style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Are you sure you want to delete this request?',
          style: GoogleFonts.inter(color: AppTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('No', style: GoogleFonts.inter(color: Colors.white70)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.danger,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text('Yes', style: GoogleFonts.inter(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    if (!mounted || !_current || generation != _loadGeneration) return;

    setState(() => _isLoading = true);
    try {
      final appState = Provider.of<AppState>(context, listen: false);
      final userId = appState.currentUserId;
      final requestId = request.subRequestId ?? request.id;
      
      if (userId != null && requestId != null) {
        await appState.firebaseService.authorizeRequestManagement(
          bandId: widget.bandId, requestId: requestId,
          expectedCreatorId: request.creatorUserId ?? request.userId,
          isCurrent: () => _current && generation == _loadGeneration,
        );
        if (!mounted || !_current || generation != _loadGeneration) return;
        final success = await appState.firebaseService.deleteSubRequestAsync(userId, requestId);
        if (success) {
          if (mounted && _current) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Request deleted successfully.'),
                backgroundColor: AppTheme.success,
              ),
            );
          }
          await _loadRequests();
        } else {
          throw Exception("Delete operation returned false");
        }
      }
    } catch (e) {
      if (mounted && _current) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Request management is unavailable for your current access.'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
      if (mounted && _current) setState(() => _isLoading = false);
    }
  }



  bool _requestHasActivity(SubRequest req) {
    final reqId = req.subRequestId ?? req.id ?? '';
    final count = _responseCounts[reqId] ?? 0;
    final viewed = _viewedResponseCounts[reqId] ?? 0;
    return count > 0 && count > viewed;
  }

  bool get _hasSubstituteActivity =>
      _substituteRequests.any(_requestHasActivity);
  bool get _hasMemberActivity => _memberRequests.any(_requestHasActivity);

  Future<void> _openRequestDetails(SubRequest req) async {
    if (!isActiveManageRequest(req, now: _now)) {
      _expireVisibleRequests();
      return;
    }
    final reqId = req.subRequestId ?? req.id;
    final appState = Provider.of<AppState>(context, listen: false);
    try {
      final access = await appState.firebaseService.authorizeRequestManagement(
        requestId: reqId ?? '', bandId: widget.bandId,
        expectedCreatorId: req.creatorUserId ?? req.userId,
        isCurrent: () => _current,
      );
      if (!mounted || !_current) return;
      req = access.request!;
    } catch (_) {
      if (mounted && _current) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Request management is unavailable for your current access.'),
        ));
      }
      return;
    }
    if (reqId != null) {
      final currentCount = _responseCounts[reqId] ?? 0;
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || !_current) return;
      await prefs.setInt('viewed_resp_$reqId', currentCount);
      if (mounted && _current) {
        setState(() {
          _viewedResponseCounts[reqId] = currentCount;
        });
      }

      // Mark matching unread response notifications as read
      if (!mounted || !_current) return;
      try {
        final appState = Provider.of<AppState>(context, listen: false);
        for (final notif in appState.userNotifications) {
          if (!notif.isRead &&
              (notif.type == 'sub_request_response' ||
                  notif.type == 'sub_response') &&
              notif.data['subRequestId'] == reqId) {
            appState.firebaseService.markNotificationReadAsync(notif.id);
          }
        }
      } catch (_) {}
    }

    if (!mounted || !_current) return;
    await Navigator.pushNamed(
      context,
      '/sub-request-response-details',
      arguments: {'subRequest': req},
    );
    await _loadRequests();
  }

  @override
  Widget build(BuildContext context) {
    final showRequestCounts = !_isLoading && _loadError == null;
    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'Active Requests',
        showBack: true,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Manage Requests',
                        style: GoogleFonts.outfit(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                      onPressed: _loadRequests,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Review applications, select substitutes and contact potential band members.',
                  style: GoogleFonts.inter(
                    color: AppTheme.textSecondary,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
              TabBar(
                controller: _tabController,
                indicatorColor: AppTheme.primaryAccent,
                labelColor: Colors.white,
                unselectedLabelColor: AppTheme.textSecondary,
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                labelStyle: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 13),
                tabs: [
                  Tab(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(showRequestCounts ? 'Subs (${_substituteRequests.length})' : 'Subs'),
                          if (_hasSubstituteActivity) ...[
                            const SizedBox(width: 6),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE11D48),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  Tab(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(showRequestCounts ? 'Member (${_memberRequests.length})' : 'Member'),
                          if (_hasMemberActivity) ...[
                            const SizedBox(width: 6),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Color(0xFFE11D48),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
                    : _loadError != null
                        ? Center(
                            child: TextButton(
                              onPressed: _loadRequests,
                              child: Text(_loadError!),
                            ),
                          )
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildRequestsList(_substituteRequests),
                          _buildRequestsList(_memberRequests),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRequestsList(List<SubRequest> list) {
    if (list.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadRequests,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text(
                  'No active requests found.',
                  style: GoogleFonts.inter(color: AppTheme.textSecondary),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: AppTheme.primaryAccent,
      onRefresh: _loadRequests,
      child: ListView.builder(
        itemCount: list.length,
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        itemBuilder: (context, index) {
          final req = list[index];
          final reqId = req.subRequestId ?? req.id ?? '';
          final responseCount = _responseCounts[reqId];
          final appState = Provider.of<AppState>(context, listen: false);
          final currentUserId = appState.currentUserId;
          final presentation = SubRequestCardPresentation.fromSubRequest(
            req,
            currentUserId: currentUserId,
            isBandAdmin: _isBandAdmin,
            forManagement: true,
          );
          final locationLine = manageRecruitmentCity(req) ?? presentation.locationVenue;
          final description = presentation.description;
          final posted = formatManageRecruitmentPostedDate(req);

          return Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.cardBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF231F45), width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Band / Project
                Text(
                  presentation.bandName,
                  style: GoogleFonts.outfit(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),

                // 2. Request Type + Role / Instrument
                Text(
                  '${presentation.requestType} · ${presentation.roleInstrument}',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: presentation.requestType == 'New Band Member'
                        ? AppTheme.primaryAccent
                        : const Color(0xFF90CAF9),
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),

                // 3. Event Type + Paid status/payment amount
                if (presentation.eventTypeAndPaymentLine != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    presentation.eventTypeAndPaymentLine!,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: presentation.isPaid ? AppTheme.primaryAccent : Colors.white70,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],

                if (posted != null) ...[
                  const SizedBox(height: 4),
                  Text(posted, style: GoogleFonts.inter(
                    fontSize: 12, color: AppTheme.textSecondary,
                  )),
                ],

                // 4. Weekday, date and time
                if (presentation.formattedDateTime != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    presentation.formattedDateTime!,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],

                if (locationLine != null) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined, color: AppTheme.textSecondary, size: 14),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          locationLine,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],

                if (description != null) ...[
                  const SizedBox(height: 4),
                  InkWell(
                    key: ValueKey('request_description_$reqId'),
                    onTap: () => _openRequestDetails(req),
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right, size: 16, color: AppTheme.textSecondary),
                        ],
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 14),

                // 5. Contextual action: View Responses + Secondary Delete action
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: ValueKey('view_responses_$reqId'),
                        onTap: () => _openRequestDetails(req),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          decoration: BoxDecoration(
                            gradient: AppTheme.primaryGradient,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Flexible(
                                  child: Text(
                                    responseCount == null
                                        ? 'View Responses'
                                        : 'View Responses ($responseCount)',
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                if (_requestHasActivity(req)) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFE11D48),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      key: ValueKey('delete_request_$reqId'),
                      icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.danger, size: 20),
                      tooltip: 'Delete request',
                      onPressed: () => _deleteRequest(req),
                      style: IconButton.styleFrom(
                        backgroundColor: AppTheme.danger.withValues(alpha: 0.1),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: AppTheme.danger.withValues(alpha: 0.3)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
