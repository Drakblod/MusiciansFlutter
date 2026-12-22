import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../providers/app_state.dart';
import '../services/firebase_service.dart';
import '../theme/app_theme.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/custom_top_bar.dart';
import '../models/agreement.dart';
import '../models/band.dart';
import '../models/user_profile.dart';
import '../utils/band_event_presentation.dart';
import '../utils/conversation_thread_metadata.dart';
import '../utils/sub_request_card_helper.dart';
import '../utils/date_parser.dart';
import '../widgets/create_messages_group_sheet.dart';
import '../widgets/band_musical_role_picker.dart';

enum _InboxTab { messages, agreements, groups }

class InboxScreen extends StatefulWidget {
  final String? groupBandId;

  final DateTime Function()? clock;

  const InboxScreen({super.key, this.clock}) : groupBandId = null;

  const InboxScreen.bandGroups({super.key, required String bandId})
    : groupBandId = bandId, clock = null;

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> with WidgetsBindingObserver {
  bool _showPast = false;
  final _pastAgreements = <Agreement>{};
  Timer? _agreementTimer;

  // Reclassify the verified snapshots locally, without reading the conversations again.
  void _updateAgreementPeriods() {
    _agreementTimer?.cancel();
    _pastAgreements.clear();
    if (_activeTab != _InboxTab.agreements) return;
    final now = widget.clock?.call() ?? DateTime.now();
    DateTime? next;
    for (final thread in _threads) {
      final agreement = thread['agreement'];
      if (agreement is! Agreement) continue;
      if (agreement.assignmentRevoked) {
        _pastAgreements.add(agreement);
        continue;
      }
      final end = agreementExpirationBoundary(agreement);
      if (end == null) continue;
      if (!now.isBefore(end)) {
        _pastAgreements.add(agreement);
      } else if (next == null || end.isBefore(next)) {
        next = end;
      }
    }
    if (next != null) {
      // Browser timers have a maximum delay. Recheck distant dates daily.
      final delay = next.difference(now);
      const day = Duration(days: 1);
      _agreementTimer = Timer(delay > day ? day : delay, () {
        if (mounted) setState(_updateAgreementPeriods);
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _activeTab == _InboxTab.agreements) {
      setState(_updateAgreementPeriods);
    }
  }

  List<Map<String, dynamic>> _threads = [];
  bool _isLoading = true;
  AppState? _observedState;
  String? _observedUid;
  String? _observedBandId;
  String? _scopeUid;
  int _generation = 0;
  final _bandAccess = <StreamSubscription<bool>>[];
  final _readableGroupBands = <String>{};
  void _cancelBandAccess() {
    for (final subscription in _bandAccess) { unawaited(subscription.cancel()); }
    _bandAccess.clear();
    _readableGroupBands.clear();
  }
  String? _accessError;
  bool _scopeAvailable(AppState state) => widget.groupBandId == null ||
      (_scopeUid != null && state.currentUserId == _scopeUid &&
          state.activeBandId == widget.groupBandId);

  void _identityChanged() {
    final state = _observedState!;
    final uid = state.currentUserId;
    final bandId = widget.groupBandId == null ? null : state.activeBandId;
    if (uid == _observedUid && bandId == _observedBandId) return;
    _observedUid = uid;
    _observedBandId = bandId;
    _generation++;
    _cancelBandAccess();
    if (!mounted) return;
    _showPast = false;
    _loadThreads();
  }
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _agreementTimer?.cancel();
    _cancelBandAccess();
    _generation++;
    _observedState?.removeListener(_identityChanged);
    super.dispose();
  }
  _InboxTab _activeTab = _InboxTab.messages;
  bool _openingGroup = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _observedState = Provider.of<AppState>(context, listen: false);
    _observedUid = _observedState!.currentUserId;
    if (widget.groupBandId != null) {
      _activeTab = _InboxTab.groups;
      _observedBandId = _observedState!.activeBandId;
      _scopeUid = _observedUid;
    }
    _observedState!.addListener(_identityChanged);
    _loadThreads();
  }

  Future<void> _loadThreads() async {
    final generation = ++_generation;
    _cancelBandAccess();
    setState(() {
      _isLoading = true;
      _threads = [];
      _accessError = null;
      _updateAgreementPeriods();
    });
    final appState = Provider.of<AppState>(context, listen: false);
    final uid = appState.currentUserId;
    bool current() => mounted && generation == _generation && appState.currentUserId == uid;
    try {
      if (uid == null || !_scopeAvailable(appState)) return;
      final bandId = widget.groupBandId;
      final service = appState.firebaseService;
      final list = bandId == null
          ? await service.getActiveConversationsAsync()
          : (await service.getBandGroupThreadsAsync(bandId)).where((thread) =>
              thread['bandId'] == bandId && isBandGroupThread(thread)).toList();
      if (!current() || !_scopeAvailable(appState)) return;
      setState(() {
        _threads = list;
        _updateAgreementPeriods();
      });
      for (final bandId in list.where((thread) =>
          isBandGroupThread(thread) || thread['otherBandMember'] is BandMember)
          .map((thread) => thread['bandId']).whereType<String>().toSet()) {
        void clear() {
          if (!current()) return;
          setState(() {
            _readableGroupBands.remove(bandId);
            _threads = [
              for (final thread in _threads)
                if (thread['bandId'] != bandId) thread
                else if (!isBandGroupThread(thread)) {...thread, 'otherBandMember': null},
            ];
          });
        }
        _bandAccess.add(appState.firebaseService.subscribeToBandProfileAccess(bandId).listen(
          (allowed) {
            if (!current()) return;
            if (!allowed) {
              clear();
            } else if (!_readableGroupBands.contains(bandId)) {
              setState(() => _readableGroupBands.add(bandId));
            }
          }, onError: (Object error) => clear(),
        ));
      }
    } catch (e) {
      if (current()) {
        setState(() {
        _threads = [];
        _accessError = 'Conversations are currently unavailable. Please try again.';
        });
      }
    } finally {
      if (current()) setState(() => _isLoading = false);
    }
  }

  Future<void> _openGroup(Map<String, dynamic> thread, AppState state) async {
    if (_openingGroup || !_scopeAvailable(state)) return;
    final uid = state.currentUserId;
    final id = conversationText(thread['conversationId']);
    final bandId = conversationText(thread['bandId']);
    final privateGroup = isMessagesGroupThread(thread);
    if (uid == null || id == null ||
        (privateGroup ? widget.groupBandId != null : bandId == null)) {
      return;
    }

    _openingGroup = true;
    try {
      final metadata = await state.firebaseService
          .subscribeToBandSectionMetadata(id).first;
      if (!mounted || state.currentUserId != uid || !_scopeAvailable(state)) return;
      final allowed = privateGroup
          ? canOpenMessagesGroup(metadata, uid)
          : canOpenBandGroup(metadata, bandId!, uid);
      if (!allowed || !_threads.contains(thread)) {
        throw const FormatException('Group unavailable');
      }
      // The group screen marks the caller's own thread read.
      await Navigator.pushNamed(
        context,
        privateGroup ? '/messages-group-chat' : '/band-section-chat',
        arguments: {
          'conversationId': id,
          if (!privateGroup) 'bandId': bandId,
          if (!privateGroup) 'groupName': metadata!['groupName'] ?? 'Group chat',
        },
      );
      if (mounted && state.currentUserId == uid) await _loadThreads();
    } catch (_) {
      if (!mounted || state.currentUserId != uid || !_scopeAvailable(state)) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This group is currently unavailable.')),
      );
    } finally {
      _openingGroup = false;
    }
  }

  Future<void> _createMessagesGroup(AppState state) async {
    final uid = state.currentUserId;
    if (uid == null) return;
    final id = await CreateMessagesGroupSheet.show(context);
    if (!mounted || id == null || state.currentUserId != uid) return;
    await Navigator.pushNamed(
      context,
      '/messages-group-chat',
      arguments: {'conversationId': id},
    );
    if (mounted && state.currentUserId == uid) {
      setState(() => _activeTab = _InboxTab.groups);
      await _loadThreads();
    }
  }

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final dateToCheck = DateTime(dt.year, dt.month, dt.day);

    if (dateToCheck == today) {
      return DateFormat('HH:mm').format(dt);
    } else if (dateToCheck == yesterday) {
      return 'Yesterday';
    } else {
      return DateFormat('MMM dd').format(dt);
    }
  }

  Future<void> _openConversation({
    required String conversationId,
    required String otherUserId,
    required String otherUserName,
    required AppState appState,
    bool expectAgreement = false,
  }) async {
    try {
      await appState.firebaseService.markConversationAsRead(conversationId);
    } catch (error) {
      if (!expectAgreement || !isPrivateDataAccessDenied(error)) rethrow;
      // The detail view checks access independently and displays the result.
    }
    appState.refreshProfile();

    if (!mounted) return;
    await Navigator.pushNamed(
      context,
      '/chat-detail',
      arguments: {
        'conversationId': conversationId,
        'receiverId': otherUserId,
        'receiverName': otherUserName,
        if (expectAgreement) 'expectAgreement': true,
      },
    );
    if (!mounted) return;
    _loadThreads();
  }

  Widget _buildCompactAgreementCard({
    required BuildContext context,
    required AppState appState,
    required Agreement agreement,
    required String conversationId,
    required String otherUserName,
    required bool hasUnread,
    required DateTime? timestamp,
  }) {
    final counterpart = agreementCounterpart(agreement, appState.currentUserId);
    if (counterpart == null) return const SizedBox.shrink();
    final resolvedCounterpartName = counterpart.name ?? otherUserName;

    final dateTimeText = formatAgreementDateTime(agreement);
    final payment = formatAgreementPayment(agreement);
    final paymentText = payment == null ? null : 'Payment: $payment';
    final isScheduledSubstitute = agreement.scheduleItemId != null;
    final performanceName = isScheduledSubstitute ? agreement.eventTitle : null;
    final locationText = isScheduledSubstitute
        ? formatBandEventVenueAddress(agreement.venue ?? '', agreement.location ?? '')
        : [agreement.venue, agreement.location]
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .join(' · ');

    final bandTitle = agreementBandName(agreement);

    final requestTypeAndRole = formatAgreementRequestAndRole(agreement);

    // Row 4: Event Type · Payment summary
    final evType = agreement.eventType?.trim();
    String? eventTypeAndPayment;
    if (evType != null && evType.isNotEmpty && paymentText != null && paymentText.isNotEmpty) {
      eventTypeAndPayment = '$evType · $paymentText';
    } else if (evType != null && evType.isNotEmpty) {
      eventTypeAndPayment = evType;
    } else if (paymentText != null && paymentText.isNotEmpty) {
      eventTypeAndPayment = paymentText;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1C12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hasUnread
              ? AppTheme.primaryAccent.withOpacity(0.5)
              : const Color(0xFF0F4D25).withOpacity(0.6),
          width: hasUnread ? 1.5 : 1.0,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openConversation(
            conversationId: conversationId,
            otherUserId: counterpart.id,
            otherUserName: resolvedCounterpartName,
            appState: appState,
            expectAgreement: true,
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Counterpart / participant header row with Agreement badge
                Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: const Color(0xFF0D3A20).withOpacity(0.5),
                      child: Text(
                        resolvedCounterpartName.isNotEmpty
                            ? resolvedCounterpartName.substring(0, 1).toUpperCase()
                            : 'U',
                        style: GoogleFonts.inter(
                          color: Colors.greenAccent,
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              resolvedCounterpartName,
                              style: GoogleFonts.outfit(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: agreement.assignmentRevoked
                                  ? Colors.amber.withOpacity(0.12)
                                  : const Color(0xFF0F4D25),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: (agreement.assignmentRevoked
                                        ? Colors.amber
                                        : Colors.greenAccent)
                                    .withOpacity(0.3),
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              agreement.assignmentRevoked ? 'Revoked' : 'Agreement',
                              style: GoogleFonts.inter(
                                color: agreement.assignmentRevoked
                                    ? Colors.amber
                                    : Colors.greenAccent,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (timestamp != null)
                      Text(
                        _formatTimestamp(timestamp),
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: hasUnread
                              ? AppTheme.primaryAccent
                              : AppTheme.textMuted,
                          fontWeight: hasUnread
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),

                // 2. Band / Project (only if a reliable name exists)
                if (bandTitle != null && bandTitle.isNotEmpty) ...[
                  Text(
                    bandTitle,
                    style: GoogleFonts.outfit(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                ],

                if (performanceName != null) ...[
                  Text(
                    performanceName,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                ],

                // 3. Request Type · Role / Instrument
                if (requestTypeAndRole != null) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.person_search_rounded,
                        size: 14,
                        color: AppTheme.secondaryAccent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          requestTypeAndRole,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.secondaryAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],

                // 4. Event Type · Payment summary
                if (eventTypeAndPayment != null && eventTypeAndPayment.isNotEmpty) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.event_note_rounded,
                        size: 14,
                        color: Colors.greenAccent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          eventTypeAndPayment,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Colors.greenAccent,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],

                // 5. Date & Time
                if (dateTimeText != null && dateTimeText.isNotEmpty) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.access_time_rounded,
                        size: 14,
                        color: AppTheme.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          dateTimeText,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],

                // 6. Location / Venue
                if (locationText != null && locationText.isNotEmpty) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on_outlined,
                        size: 14,
                        color: AppTheme.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          isScheduledSubstitute
                              ? '$bandEventVenueAddressLabel: $locationText'
                              : locationText,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],

                const SizedBox(height: 8),

                // 7. Compact Action Row: View Agreement
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ElevatedButton(
                      key: Key('inbox_agreement_open_$conversationId'),
                      onPressed: () => _openConversation(
                        conversationId: conversationId,
                        otherUserId: counterpart.id,
                        otherUserName: resolvedCounterpartName,
                        appState: appState,
                        expectAgreement: true,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF143E24),
                        foregroundColor: Colors.greenAccent,
                        side: BorderSide(
                          color: Colors.greenAccent.withOpacity(0.4),
                          width: 1,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'View Agreement',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.greenAccent,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.arrow_forward_rounded,
                            size: 14,
                            color: Colors.greenAccent,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = Provider.of<AppState>(context);
    final scoped = widget.groupBandId != null;
    if (!_scopeAvailable(appState)) {
      return const GradientScaffold(
        appBar: CustomTopBar(title: 'Groups', showBack: true),
        body: Center(child: Text('Groups are unavailable for your current band.')),
      );
    }
    if (_accessError != null) {
      return GradientScaffold(
        appBar: CustomTopBar(title: scoped ? 'Groups' : 'Messages', showBack: true),
        body: Center(child: Text(_accessError!)),
      );
    }
    return GradientScaffold(
      appBar: CustomTopBar(title: scoped ? 'Groups' : '', showBack: true),
      body: SafeArea(
        top: false,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!scoped) Padding(
            padding: const EdgeInsets.only(left: 20.0, top: 20.0, bottom: 8.0),
            child: Text(
              'MESSAGES / AGREEMENTS',
              style: GoogleFonts.outfit(
                fontSize: 26,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                letterSpacing: 1.5,
              ),
            ),
          ),

          // Custom Tab Switcher
          if (!scoped) Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFF130E26).withOpacity(0.6),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFF2E2452), width: 1.2),
            ),
            child: Row(
              children: [
                for (final tab in [_InboxTab.messages, _InboxTab.agreements])
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _activeTab = tab;
                        _updateAgreementPeriods();
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: _activeTab != tab
                              ? Colors.transparent
                              : tab == _InboxTab.agreements
                                  ? const Color(0xFF0F4D25)
                                  : AppTheme.primaryAccent,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Center(
                          child: Text(
                            switch (tab) {
                              _InboxTab.messages => 'Messages',
                              _InboxTab.agreements => 'Agreements',
                              _InboxTab.groups => 'Groups',
                            },
                            style: GoogleFonts.outfit(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: _activeTab == tab
                                  ? Colors.white
                                  : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),

          if (_activeTab == _InboxTab.agreements)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<bool>(
                expandedInsets: EdgeInsets.zero,
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  backgroundColor: AppTheme.cardBackground,
                  foregroundColor: AppTheme.textSecondary,
                  selectedBackgroundColor: const Color(0xFF0F4D25),
                  selectedForegroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                  textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                segments: const [
                  ButtonSegment(value: false, label: Text('Active Agreements', textAlign: TextAlign.center)),
                  ButtonSegment(value: true, label: Text('Past Agreements', textAlign: TextAlign.center)),
                ],
                selected: {_showPast},
                onSelectionChanged: (selection) => setState(() => _showPast = selection.single),
              ),
            ),
          if (!scoped && _activeTab != _InboxTab.agreements)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('messages-groups'),
                      onPressed: () {
                        if (_activeTab == _InboxTab.groups) return;
                        setState(() => _activeTab = _InboxTab.groups);
                        unawaited(_loadThreads());
                      },
                      icon: Icon(_activeTab == _InboxTab.groups
                          ? Icons.groups_rounded : Icons.groups_outlined),
                      label: const Text('Groups'),
                    ),
                    TextButton.icon(
                      key: const ValueKey('messages-new-group'),
                      onPressed: () => _createMessagesGroup(appState),
                      icon: const Icon(Icons.group_add_outlined),
                      label: const Text('New Group'),
                    ),
                  ],
                ),
              ),
            ),

          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadThreads,
              color: AppTheme.primaryAccent,
              backgroundColor: AppTheme.cardBackground,
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: AppTheme.primaryAccent,
                      ),
                    )
                  : () {
                      final filteredThreads = _threads.where((t) {
                        return switch (_activeTab) {
                          _InboxTab.messages => !isAgreementThread(t) && !isGroupThread(t),
                          _InboxTab.agreements => isAgreementThread(t) &&
                              (t['agreementLoadFailed'] == true ||
                                  _pastAgreements.contains(t['agreement']) == _showPast),
                          _InboxTab.groups => isMessagesGroupThread(t)
                              ? !scoped
                              : isBandGroupThread(t) && _readableGroupBands.contains(t['bandId']),
                        };
                      }).toList();

                      if (filteredThreads.isEmpty) {
                        return ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            SizedBox(
                              height: MediaQuery.of(context).size.height * 0.2,
                            ),
                            Center(
                              child: Column(
                                children: [
                                  Icon(
                                    switch (_activeTab) {
                                      _InboxTab.messages => Icons.chat_bubble_outline_rounded,
                                      _InboxTab.agreements => Icons.handshake_outlined,
                                      _InboxTab.groups => Icons.groups_outlined,
                                    },
                                    size: 64,
                                    color: _activeTab != _InboxTab.agreements
                                        ? AppTheme.textSecondary.withOpacity(
                                            0.5,
                                          )
                                        : Colors.greenAccent.withOpacity(0.5),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    switch (_activeTab) {
                                      _InboxTab.messages => 'No messages yet.',
                                      _InboxTab.agreements => _showPast
                                          ? 'No past agreements.'
                                          : 'No active gig agreements.',
                                      _InboxTab.groups => 'No group chats yet.',
                                    },
                                    style: GoogleFonts.outfit(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 40,
                                    ),
                                    child: Text(
                                      switch (_activeTab) {
                                        _InboxTab.messages => 'Start a chat by tapping Message on a profile.',
                                        _InboxTab.agreements => _showPast
                                            ? 'Agreements appear here after the gig ends.'
                                            : 'Agreements are started when a sub request is accepted.',
                                        _InboxTab.groups => scoped
                                            ? 'Groups you belong to in this band appear here.'
                                            : 'Use New Group to start a group chat.',
                                      },
                                      style: GoogleFonts.inter(
                                        fontSize: 14,
                                        color: AppTheme.textSecondary,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }

                      return ListView.builder(
                        key: ValueKey((_activeTab, _showPast)),
                        padding: const EdgeInsets.all(16),
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: filteredThreads.length,
                        itemBuilder: (context, index) {
                          final thread = filteredThreads[index];
                          final isGroup = isGroupThread(thread);
                          final hasUnread = thread['hasUnread'] == true;
                          final timestamp = parseDateTime(
                            thread['timestamp'] ??
                                thread['lastMessageTimestamp'],
                          );
                          final otherUserId = (thread['otherUserId'] as String?) ?? '';
                          final otherUserName = (thread['otherUserName'] as String?) ?? (isGroup ? 'Group chat' : 'Unknown participant');
                          final lastMessage = (thread['lastMessageText'] as String?) ?? '';
                          final conversationId = (thread['conversationId'] as String?) ?? '';
                          final agreement = thread['agreement'] as Agreement?;

                          if (thread['agreementLoadFailed'] == true) {
                            return ListTile(
                              title: const Text('Agreement temporarily unavailable.'),
                              textColor: AppTheme.textSecondary,
                              trailing: TextButton(
                                onPressed: _loadThreads,
                                child: const Text('Retry'),
                              ),
                            );
                          }

                          if (agreement != null) {
                            return _buildCompactAgreementCard(
                              context: context,
                              appState: appState,
                              agreement: agreement,
                              conversationId: conversationId,
                              otherUserName: otherUserName,
                              hasUnread: hasUnread,
                              timestamp: timestamp,
                            );
                          }

                          final isAgreement = isAgreementThread(thread);
                          final member = thread['otherBandMember'] as BandMember?;
                          final musicalRole = member == null ? '' :
                              BandMusicalRolePicker.memberLabel(
                                member, thread['otherUserProfile'] as UserProfile?,
                              );
                          final cardBorderColor = hasUnread
                              ? AppTheme.primaryAccent.withOpacity(0.5)
                              : isAgreement
                              ? const Color(0xFF0F4D25).withOpacity(0.6)
                              : isGroup
                              ? const Color(0xFF3B336B).withOpacity(0.6)
                              : const Color(0xFF231F45);
                          final cardBgColor = isAgreement
                              ? const Color(
                                  0xFF0A1C12,
                                ) // Low-opacity forest green background
                              : AppTheme.cardBackground;

                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: cardBgColor,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: cardBorderColor,
                                width: hasUnread ? 1.5 : 1.0,
                              ),
                            ),
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16),
                                onTap: isGroup
                                    ? () => _openGroup(thread, appState)
                                    : otherUserId.isEmpty || conversationId.isEmpty
                                        ? null
                                        : () => _openConversation(
                                            conversationId: conversationId,
                                            otherUserId: otherUserId,
                                            otherUserName: otherUserName,
                                            appState: appState,
                                          ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      // Avatar
                                      CircleAvatar(
                                        radius: 24,
                                        backgroundColor: isAgreement
                                            ? const Color(
                                                0xFF0D3A20,
                                              ).withOpacity(0.3)
                                            : isGroup
                                            ? AppTheme.primaryAccent.withOpacity(0.2)
                                            : AppTheme.primaryAccent
                                                  .withOpacity(0.15),
                                        child: isGroup
                                            ? const Icon(
                                                Icons.groups_rounded,
                                                color: AppTheme.primaryAccent,
                                                size: 24,
                                              )
                                            : Text(
                                                otherUserName.isNotEmpty
                                                    ? otherUserName
                                                          .substring(0, 1)
                                                          .toUpperCase()
                                                    : 'U',
                                                style: GoogleFonts.inter(
                                                  color: isAgreement
                                                      ? Colors.greenAccent
                                                      : Colors.white,
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                      ),
                                      const SizedBox(width: 14),

                                      // Details
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          otherUserName,
                                                          style:
                                                              GoogleFonts.outfit(
                                                                fontSize: 16,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                color: Colors
                                                                    .white,
                                                              ),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                        ),
                                                      ),
                                                      if (isAgreement) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 6,
                                                                vertical: 2,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: const Color(
                                                              0xFF0F4D25,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  6,
                                                                ),
                                                            border: Border.all(
                                                              color: Colors
                                                                  .greenAccent
                                                                  .withOpacity(
                                                                    0.3,
                                                                  ),
                                                              width: 0.8,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            'Agreement',
                                                            style: GoogleFonts.inter(
                                                              color: Colors
                                                                  .greenAccent,
                                                              fontSize: 9,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                      if (isGroup) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 2,
                                                          ),
                                                          decoration: BoxDecoration(
                                                            color: AppTheme.primaryAccent.withOpacity(0.2),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                              6,
                                                            ),
                                                            border: Border.all(
                                                              color: AppTheme.primaryAccent.withOpacity(0.4),
                                                              width: 0.8,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            'Group',
                                                            style: GoogleFonts.inter(
                                                              color: AppTheme.primaryAccent,
                                                              fontSize: 9,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                Text(
                                                  _formatTimestamp(timestamp),
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11,
                                                    color: hasUnread
                                                        ? AppTheme.primaryAccent
                                                        : AppTheme.textMuted,
                                                    fontWeight: hasUnread
                                                        ? FontWeight.bold
                                                        : FontWeight.normal,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),

                                            if (musicalRole.isNotEmpty) ...[
                                              Text(
                                                musicalRole,
                                                style: GoogleFonts.inter(
                                                  color: AppTheme.textSecondary,
                                                  fontSize: 12,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                            ],
                                            if (isGroup) ...[
                                              Row(
                                                children: [
                                                  const Icon(
                                                    Icons.groups_outlined,
                                                    size: 13,
                                                    color: AppTheme.primaryAccent,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Expanded(
                                                    child: Text(
                                                      isMessagesGroupThread(thread)
                                                          ? '${thread['participantCount'] ?? 0} members'
                                                          : '${thread['bandName'] ?? "Band"} • ${thread['participantCount'] ?? 0} members',
                                                      style: GoogleFonts.inter(
                                                        color: AppTheme.textSecondary,
                                                        fontSize: 12,
                                                        fontWeight: FontWeight.w500,
                                                      ),
                                                      maxLines: 1,
                                                      overflow: TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                            ],

                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    lastMessage,
                                                    style: GoogleFonts.inter(
                                                      fontSize: 13,
                                                      color: hasUnread
                                                          ? Colors.white
                                                          : AppTheme
                                                                .textSecondary,
                                                      fontWeight: hasUnread
                                                          ? FontWeight.bold
                                                          : FontWeight.normal,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (hasUnread)
                                                  Container(
                                                    width: 8,
                                                    height: 8,
                                                    margin:
                                                        const EdgeInsets.only(
                                                          left: 8,
                                                        ),
                                                    decoration:
                                                        const BoxDecoration(
                                                          color:
                                                              Colors.redAccent,
                                                          shape:
                                                              BoxShape.circle,
                                                        ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    }(),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
