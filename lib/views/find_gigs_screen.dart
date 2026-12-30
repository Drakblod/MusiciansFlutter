import 'dart:math' as math;
import '../widgets/request_management_gate.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import '../models/sub_request.dart';
import '../models/canonical_location.dart';
import '../widgets/open_event_address_button.dart';
import '../widgets/custom_top_bar.dart';
import '../widgets/gradient_scaffold.dart';
import '../widgets/compact_recipient_details.dart';
import '../widgets/show_sub_request_on_map_button.dart';
import '../config/feature_toggles.dart';
import '../utils/description_labels.dart';
import '../utils/event_address_map.dart';
import '../utils/sub_request_card_helper.dart';
import 'sub_request_response_details_screen.dart';

class GigGroup {
  final String groupId;
  final String title;
  final String? bandName;
  final String? location;
  final String? description;
  final String? payDetails;
  final bool? _isMultiple;
  final List<SubRequest> requests;
  final DateTime earliestDate;

  GigGroup({
    required this.groupId,
    required this.title,
    this.bandName,
    this.location,
    this.description,
    this.payDetails,
    bool? isMultiple,
    required this.requests,
    required this.earliestDate,
  }) : _isMultiple = isMultiple;

  int get totalPositions => requests.length;
  int get filledPositions => requests.where((r) => r.status == 'assigned' || (r.assignedUserId != null && r.assignedUserId!.trim().isNotEmpty)).length;
  int get eventCount {
    final eventIds = requests.map((r) => r.eventId ?? r.date ?? '').where((s) => s.isNotEmpty).toSet();
    return eventIds.isEmpty ? 1 : eventIds.length;
  }

  bool get isMultiple => _isMultiple ?? (requests.length > 1 || eventCount > 1);

  bool get isPaid => requests.any((r) => r.isPaid);

  String get formattedPayment {
    final paidReq = requests.firstWhere((r) => r.isPaid, orElse: () => requests.first);
    return paidReq.formattedPayAmount;
  }

  bool get isNewMember => requests.any((r) => r.isNewMember);

  bool get isOther => requests.any((r) {
    final type = r.requestType?.trim().toLowerCase();
    if (type != null && type.isNotEmpty) {
      return type == 'other';
    }
    return r.role?.trim().toLowerCase() == 'other';
  });

  String get requestTypeLabel {
    if (isNewMember) return 'New Member Request';
    if (isOther) return 'Other Request';
    return 'Substitute Request';
  }

  List<String> get distinctRoles {
    final roles = <String>{};
    for (final r in requests) {
      if (r.voicePart != null && r.voicePart!.trim().isNotEmpty) {
        roles.add(r.voicePart!.trim());
      } else {
        final roleLower = r.role?.trim().toLowerCase();
        if (roleLower != null &&
            roleLower.isNotEmpty &&
            roleLower != 'substitute' &&
            roleLower != 'new member' &&
            roleLower != 'other') {
          roles.add(r.role!.trim());
        } else {
          roles.add('Musician');
        }
      }
    }
    return roles.toList();
  }

  String get roleInstrumentDisplay => distinctRoles.join(', ');
}

enum BandAdminStatus { unknown, authorized, unauthorized, failed }

class FindGigsScreen extends StatefulWidget {
  const FindGigsScreen({super.key});

  @override
  State<FindGigsScreen> createState() => _FindGigsScreenState();
}

class _FindGigsScreenState extends State<FindGigsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final Set<String> _savedGigIds = {};
  final Set<String> _appliedGigIds = {};
  final Map<String, BandAdminStatus> _adminStatusCache = {}; // key: '$userId/$bandId'
  final Map<String, int> _inFlightLookups = {}; // key: '$userId/$bandId', value: generation
  int _authGeneration = 0;
  int _feedLoadGeneration = 0;
  String? _activeUserId;
  List<SubRequest> _rawFeedRequests = [];
  List<GigGroup> _substituteGigGroups = [];
  List<GigGroup> _newMemberGigGroups = [];
  List<GigGroup> _appliedGigGroups = [];
  bool _isLoading = true;

  @override
  void initState() {
    _tabController = TabController(length: 4, vsync: this);
    super.initState();
    _loadSubRequests();
  }

  void _resetAuth({required String? newUserId}) {
    _authGeneration++;
    _feedLoadGeneration++;
    _adminStatusCache.clear();
    _inFlightLookups.clear();
    _appliedGigIds.clear();
    _appliedGigGroups = [];
    _substituteGigGroups = [];
    _newMemberGigGroups = [];
    _rawFeedRequests = [];
    _activeUserId = newUserId;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final appState = Provider.of<AppState>(context);
    if (appState.currentUserId != _activeUserId) {
      _resetAuth(newUserId: appState.currentUserId);
      _loadSubRequests();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _adminStatusCache.clear();
    _inFlightLookups.clear();
    super.dispose();
  }

  BandAdminStatus _getBandAdminStatus(String? bandId, String? currentUserId) {
    if (currentUserId == null || currentUserId.isEmpty) return BandAdminStatus.unauthorized;
    if (bandId == null ||
        bandId.isEmpty ||
        bandId == 'freelance' ||
        bandId == 'standalone' ||
        bandId == 'all') {
      return BandAdminStatus.unauthorized;
    }
    final key = '$currentUserId/$bandId';
    return _adminStatusCache[key] ?? BandAdminStatus.unknown;
  }

  String? _requestLocation(SubRequest request) {
    final location = request.location?.trim() ?? '';
    final city = request.city?.trim() ?? '';
    if (request.isNewMember ||
        (request.locationPrecision == LocationPrecision.city && !request.hasApproximateMapAddress)) {
      if (city.isNotEmpty) return city;
      // Older city-only feed rows can use Location instead of City.
      final hasStreet = location.split(',').any(
        (part) => eventLocationMapUri(part) != null,
      );
      return location.isEmpty || hasStreet ? null : location;
    }

    final address = [
      request.extraFields['Address'],
      request.extraFields['address'],
    ].whereType<String>().map((value) => value.trim()).firstWhere(
      (value) => value.isNotEmpty,
      orElse: () => '',
    );
    final street = eventLocationMapUri(location) != null ? location : address;
    if (street.isNotEmpty) {
      return eventAddressMapUri(street, city: city)?.queryParameters['query'];
    }
    if (location.isNotEmpty) return location;
    return city.isEmpty ? null : city;
  }

  List<GigGroup> _groupSubRequests(List<SubRequest> rawList) {
    final Map<String, List<SubRequest>> groupsMap = {};
    for (final req in rawList) {
      final key = (req.requestGroupId != null && req.requestGroupId!.isNotEmpty)
          ? req.requestGroupId!
          : (req.subRequestId ?? req.id ?? 'single_${rawList.indexOf(req)}');
      final loc = (req.location != null && req.location!.trim().isNotEmpty)
          ? req.location!.trim().toLowerCase()
          : '';
      final compositeKey = '${key}_$loc';
      groupsMap.putIfAbsent(compositeKey, () => []).add(req);
    }

    final List<GigGroup> groups = [];
    for (final entry in groupsMap.entries) {
      final reqs = entry.value;
      reqs.sort((a, b) {
        final seqA = a.eventSequence ?? 0;
        final seqB = b.eventSequence ?? 0;
        if (seqA != seqB) return seqA.compareTo(seqB);
        final dateA = DateTime.tryParse(a.date ?? '') ?? DateTime(3000);
        final dateB = DateTime.tryParse(b.date ?? '') ?? DateTime(3000);
        return dateA.compareTo(dateB);
      });

      final first = reqs.first;
      final defaultFallback = first.isNewMember
          ? 'New Member Request'
          : (first.requestType == 'Other' ? 'Other Request' : 'Substitute Request');

      final titleCandidate = first.eventTitle?.trim();
      final hasMeaningfulEventTitle = titleCandidate != null &&
          titleCandidate.isNotEmpty &&
          titleCandidate.toLowerCase() != 'event' &&
          titleCandidate.toLowerCase() != 'name of event';

      final groupTitle = (first.bandName != null && first.bandName!.trim().isNotEmpty)
          ? first.bandName!.trim()
          : (hasMeaningfulEventTitle
              ? titleCandidate
              : (first.role != null &&
                      first.role!.trim().isNotEmpty &&
                      first.role!.trim().toLowerCase() != 'substitute' &&
                      first.role!.trim().toLowerCase() != 'new member' &&
                      first.role!.trim().toLowerCase() != 'other'
                  ? first.role!.trim()
                  : (first.voicePart != null && first.voicePart!.trim().isNotEmpty
                      ? '${first.voicePart!.trim()} Needed'
                      : defaultFallback)));

      DateTime earliest = DateTime(3000);
      for (final r in reqs) {
        if (r.date != null) {
          final d = DateTime.tryParse(r.date!);
          if (d != null && d.isBefore(earliest)) earliest = d;
        }
      }
      if (earliest == DateTime(3000)) earliest = DateTime.now();

      final firstWithPayDetails = reqs.firstWhere(
        (r) => r.payDetails != null && r.payDetails!.trim().isNotEmpty,
        orElse: () => first,
      );

      groups.add(
        GigGroup(
          groupId: entry.key,
          title: groupTitle,
          bandName: first.bandName,
          location: _requestLocation(first),
          description: first.description,
          payDetails: firstWithPayDetails.payDetails,
          requests: reqs,
          earliestDate: earliest,
        ),
      );
    }

    groups.sort((a, b) => a.earliestDate.compareTo(b.earliestDate));
    return groups;
  }

  DateTime? _parseGigDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final str = raw.trim();
    final parsed = DateTime.tryParse(str);
    if (parsed != null) return parsed.toLocal();
    try {
      if (str.contains('/')) {
        final parts = str.split('/');
        if (parts.length == 3) {
          if (parts[0].length == 4) {
            return DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
          } else if (parts[2].length == 4) {
            final p0 = int.parse(parts[0]);
            final p1 = int.parse(parts[1]);
            final p2 = int.parse(parts[2]);
            if (p0 > 12) {
              return DateTime(p2, p1, p0);
            } else {
              return DateTime(p2, p0, p1);
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  bool _isInstrumentMatch(String? requestedInstrument, List<String> userSkills) {
    final nonGenericSkills = userSkills.where((s) {
      final l = s.trim().toLowerCase();
      return l.isNotEmpty &&
          l != 'musician' &&
          l != 'browse musicians' &&
          l != 'browse profiles' &&
          l != 'browse_musicians' &&
          l != 'artist' &&
          l != 'band member';
    }).toList();

    if (nonGenericSkills.isEmpty) return true;
    if (requestedInstrument == null || requestedInstrument.trim().isEmpty) return true;

    final reqClean = requestedInstrument.trim().toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
    final reqLower = requestedInstrument.trim().toLowerCase();

    for (final skill in nonGenericSkills) {
      final skillLower = skill.trim().toLowerCase();
      final skillClean = skillLower.replaceAll(RegExp(r'[\s\-_]'), '');
      if (skillLower.isEmpty) continue;

      if (skillLower == reqLower || skillClean == reqClean) return true;
      if (skillLower.contains(reqLower) || reqLower.contains(skillLower)) return true;
      if (skillClean.contains(reqClean) || reqClean.contains(skillClean)) return true;

      // Stem / instrument family matching
      if ((reqLower.contains('guitar') || reqLower.contains('gitarr')) &&
          (skillLower.contains('guitar') || skillLower.contains('gitarr'))) {
        return true;
      }
      if ((reqLower.contains('bass') || reqLower.contains('bas')) &&
          (skillLower.contains('bass') || skillLower.contains('bas'))) {
        return true;
      }
      if ((reqLower.contains('drum') || reqLower.contains('slagverk') || reqLower.contains('percussion') || reqLower.contains('trumm')) &&
          (skillLower.contains('drum') || skillLower.contains('slagverk') || skillLower.contains('percussion') || skillLower.contains('trumm'))) {
        return true;
      }
      if ((reqLower.contains('vocal') || reqLower.contains('sing') || reqLower.contains('sång') || reqLower.contains('sang') || reqLower.contains('voice') || reqLower.contains('kör')) &&
          (skillLower.contains('vocal') || skillLower.contains('sing') || skillLower.contains('sång') || skillLower.contains('sang') || skillLower.contains('voice') || skillLower.contains('kör'))) {
        return true;
      }
      if ((reqLower.contains('key') || reqLower.contains('piano') || reqLower.contains('synth') || reqLower.contains('klaviatur') || reqLower.contains('orgel')) &&
          (skillLower.contains('key') || skillLower.contains('piano') || skillLower.contains('synth') || skillLower.contains('klaviatur') || skillLower.contains('orgel'))) {
        return true;
      }
      if ((reqLower.contains('sax') || reqLower.contains('horn') || reqLower.contains('brass') || reqLower.contains('trumpet') || reqLower.contains('trombone') || reqLower.contains('blås')) &&
          (skillLower.contains('sax') || skillLower.contains('horn') || skillLower.contains('brass') || skillLower.contains('trumpet') || skillLower.contains('trombone') || skillLower.contains('blås'))) {
        return true;
      }
    }
    return false;
  }


  void _rebuildAppliedGroups() {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;
    if (currentUserId == null) {
      setState(() => _appliedGigGroups = []);
      return;
    }
    final now = DateTime.now();
    final List<SubRequest> appliedList = [];
    final Set<String> seenIds = {};
    for (final gig in _rawFeedRequests) {
      final reqId = gig.subRequestId ?? gig.id ?? '';
      if (isActiveAppliedRequest(
        gig,
        currentUserId: currentUserId,
        now: now,
        appliedIds: _appliedGigIds,
      )) {
        if (reqId.isNotEmpty && seenIds.add(reqId)) {
          appliedList.add(gig);
        }
      }
    }
    setState(() {
      _appliedGigGroups = _groupSubRequests(appliedList);
    });
  }

  Future<void> _loadSubRequests() async {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;
    if (currentUserId != _activeUserId) {
      _resetAuth(newUserId: currentUserId);
    }
    final currentGeneration = ++_feedLoadGeneration;
    final capturedUserId = currentUserId;

    setState(() => _isLoading = true);
    try {
      final list = await appState.firebaseService.getUserSubRequestFeedAsync();
      if (!mounted || _feedLoadGeneration != currentGeneration || _activeUserId != capturedUserId) {
        return;
      }
      _rawFeedRequests = list;

      _appliedGigIds.addAll(appState.sessionAppliedSubRequestIds);
      if (currentUserId != null) {
        try {
          final applied = await appState.firebaseService.getUserAppliedSubRequestIdsAsync(currentUserId);
          if (!mounted || _feedLoadGeneration != currentGeneration || _activeUserId != capturedUserId) {
            return;
          }
          _appliedGigIds.addAll(applied);
          appState.markSubRequestsApplied(applied, notify: false);
        } catch (e) {
          debugPrint("Error fetching applied gig IDs: $e");
        }
      }

      final userProfile = appState.currentUserProfile;
      final List<String> userInstruments = [];
      if (userProfile != null) {
        userInstruments.addAll(userProfile.instruments);
        if (userProfile.mainInstrument != null && userProfile.mainInstrument!.trim().isNotEmpty) {
          userInstruments.addAll(userProfile.mainInstrument!.split(',').map((s) => s.trim()));
        }
        if (userProfile.userType != null && userProfile.userType!.trim().isNotEmpty) {
          userInstruments.add(userProfile.userType!.trim());
        }
      }

      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      final List<SubRequest> upcomingSubstituteRequests = [];
      final List<SubRequest> upcomingNewMemberRequests = [];
      final List<SubRequest> appliedRequests = [];
      final Set<String> seenAppliedIds = {};

      for (final gig in list) {
        final st = normalizeSubRequestStatus(gig.status);
        if (st == 'cancelled' || st == 'deleted') continue;

        // Defensive exclusion for ordinary Map View pins
        if (gig.isMapOnlyPin) continue;

        final reqId = gig.subRequestId ?? gig.id ?? '';

        // Deterministic active applied filtering
        if (currentUserId != null &&
            isActiveAppliedRequest(
              gig,
              currentUserId: currentUserId,
              now: now,
              appliedIds: _appliedGigIds,
            )) {
          if (reqId.isNotEmpty && seenAppliedIds.add(reqId)) {
            appliedRequests.add(gig);
          }
        }

        // Filter individual positions before grouping, without changing Applied.
        if (isCreatorOfSubRequest(gig, currentUserId)) continue;

        // For upcoming feeds, skip closed/assigned/filled/archived
        if (st == 'closed' || st == 'assigned' || st == 'filled' || st == 'archived') continue;

        if (gig.date != null && gig.date!.trim().isNotEmpty) {
          final gigDate = _parseGigDate(gig.date);
          if (gigDate != null) {
            final gigDay = DateTime(gigDate.year, gigDate.month, gigDate.day);
            if (gigDay.isBefore(today)) continue;
          }
        }

        final isNewMember = gig.isNewMember;
        if (isNewMember && !gig.isLive) continue;

        final roleLower = gig.role?.trim().toLowerCase();
        final instToCheck = (gig.voicePart != null && gig.voicePart!.trim().isNotEmpty)
            ? gig.voicePart
            : ((gig.role != null &&
                    gig.role!.trim().isNotEmpty &&
                    roleLower != 'substitute' &&
                    roleLower != 'new member' &&
                    roleLower != 'other')
                ? gig.role
                : gig.extraFields['instrument']?.toString());

        if (instToCheck != null && instToCheck.trim().isNotEmpty) {
          if (!_isInstrumentMatch(instToCheck, userInstruments)) continue;
        }

        if (isNewMember) {
          upcomingNewMemberRequests.add(gig);
        } else {
          // Substitute and Other belong under Substitute Requests tab
          upcomingSubstituteRequests.add(gig);
        }
      }

      setState(() {
        _substituteGigGroups = _groupSubRequests(upcomingSubstituteRequests);
        _newMemberGigGroups = _groupSubRequests(upcomingNewMemberRequests);
        _appliedGigGroups = _groupSubRequests(appliedRequests);
        _isLoading = false;
      });

      _fetchAdminBands(list, currentUserId);
    } catch (e) {
      debugPrint("Error fetching sub requests: $e");
    } finally {
      if (mounted && _isLoading && _feedLoadGeneration == currentGeneration) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _fetchAdminBands(List<SubRequest> list, String? currentUserId, {bool forceRetry = false}) async {
    if (currentUserId == null) return;
    final capturedUserId = currentUserId;
    final capturedGeneration = _authGeneration;
    final uniqueBandIds = list
        .map((g) => g.bandId?.trim())
        .where((b) => b != null && b.isNotEmpty && b != 'freelance' && b != 'standalone' && b != 'all')
        .cast<String>()
        .toSet();
    if (uniqueBandIds.isEmpty) return;

    final appState = Provider.of<AppState>(context, listen: false);
    for (final bId in uniqueBandIds) {
      final key = '$capturedUserId/$bId';
      if (_inFlightLookups[key] == capturedGeneration) continue;
      if (!forceRetry) {
        final cached = _adminStatusCache[key];
        if (cached != null && cached != BandAdminStatus.unknown && cached != BandAdminStatus.failed) {
          continue;
        }
      }
      _inFlightLookups[key] = capturedGeneration;
      if (forceRetry && _adminStatusCache[key] == BandAdminStatus.failed) {
        if (mounted && _activeUserId == capturedUserId && _authGeneration == capturedGeneration) {
          setState(() {
            _adminStatusCache[key] = BandAdminStatus.unknown;
          });
        }
      }
      try {
        final isAdmin = await appState.firebaseService.isBandLeaderOrAdminAsync(bId, capturedUserId);
        if (_inFlightLookups[key] == capturedGeneration) {
          _inFlightLookups.remove(key);
        }
        if (!mounted || _activeUserId != capturedUserId || _authGeneration != capturedGeneration) return;
        setState(() {
          _adminStatusCache[key] = isAdmin ? BandAdminStatus.authorized : BandAdminStatus.unauthorized;
        });
      } catch (_) {
        if (_inFlightLookups[key] == capturedGeneration) {
          _inFlightLookups.remove(key);
        }
        if (!mounted || _activeUserId != capturedUserId || _authGeneration != capturedGeneration) return;
        setState(() {
          _adminStatusCache[key] = BandAdminStatus.failed;
        });
      }
    }
  }

  void _retryBandAdminLookup(String? bandId) {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;
    if (currentUserId == null || bandId == null) return;
    final allRequests = [..._substituteGigGroups, ..._newMemberGigGroups, ..._appliedGigGroups]
        .expand((g) => g.requests)
        .where((r) => r.bandId == bandId)
        .toList();
    if (allRequests.isNotEmpty) {
      _fetchAdminBands(allRequests, currentUserId, forceRetry: true);
    }
  }

  void _toggleSaveGig(String id) {
    setState(() {
      if (_savedGigIds.contains(id)) {
        _savedGigIds.remove(id);
      } else {
        _savedGigIds.add(id);
      }
    });
  }

  Future<void> _openManageRequest(SubRequest req) async {
    final state=Provider.of<AppState>(context,listen:false);
    final uid=state.currentUserId, band=state.activeBandId;
    final generation=_authGeneration;
    try {
      final access=await state.firebaseService.authorizeRequestManagement(
        requestId:req.subRequestId ?? req.id ?? '',bandId:req.bandId,
        expectedCreatorId:req.creatorUserId ?? req.userId,
        isCurrent:()=>mounted && generation==_authGeneration && uid==state.currentUserId && band==state.activeBandId);
      if (!mounted || state.currentUserId != uid || state.activeBandId != band) return;
      req=access.request!;
    } catch (_) {
      if (mounted) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content:Text('Request management is unavailable for your current access.')));
              }
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SubRequestResponseDetailsScreen(subRequest: req),
        settings: const RouteSettings(name: '/sub-request-response-details'),
      ),
    );
  }

  void _openManageRequestGroup(GigGroup group, VoidCallback openDetails) {
    if (group.requests.length == 1) {
      _openManageRequest(group.requests.first);
    } else {
      openDetails();
    }
  }

  Future<void> _applyToSingleSubRequest(SubRequest req) async {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;
    if (currentUserId == null) return;
    final reqId = req.subRequestId ?? req.id ?? '';
    try {
      await appState.firebaseService.addResponseToSubRequestAsync(
        reqId,
        currentUserId,
      );
      setState(() {
        _appliedGigIds.add(reqId);
        req.responses[currentUserId] = true;
      });
      appState.markSubRequestApplied(reqId);
      _rebuildAppliedGroups();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Applied for position!'), backgroundColor: AppTheme.success),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to apply. Please try again.'), backgroundColor: AppTheme.danger),
        );
      }
    }
  }

  void _showGigDetailsBottomSheet(
    GigGroup group, {
    required bool showSavedEventDetails,
  }) {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.backgroundEnd,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final presentation = SubRequestCardPresentation.fromRequests(
              group.requests,
              bandNameOverride: group.bandName,
              descriptionOverride: group.description,
              payDetailsOverride: group.payDetails,
              currentUserId: currentUserId,
              isBandAdmin: group.requests.any((r) => r.bandId != null && _getBandAdminStatus(r.bandId, currentUserId) == BandAdminStatus.authorized),
              appliedIds: _appliedGigIds,
              showSavedEventDetails: showSavedEventDetails,
            );
            final firstRequest = group.requests.first;
            final compact = showSavedEventDetails &&
                group.requests.length == 1 &&
                presentation.requestType == 'Substitute';
            final allowsStreet = group.requests.every((request) =>
                !request.isNewMember &&
                (request.locationPrecision != LocationPrecision.city ||
                    (showSavedEventDetails && request.hasApproximateMapAddress)));
            final venue = allowsStreet ? firstRequest.venue?.trim() ?? '' : '';
            final location = venue.isNotEmpty || showSavedEventDetails
                ? group.location
                : presentation.locationVenue;
            final paymentText = !showSavedEventDetails
                ? presentation.formattedPayment
                : presentation.isPaid
                    ? formatSubRequestPaymentAmount(
                          group.requests.firstWhere((request) => request.isPaid),
                        ) ?? 'Amount not specified'
                    : null;

            Widget paymentSection(String value) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Payment',
                  style: GoogleFonts.outfit(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryAccent,
                  ),
                ),
                const SizedBox(height: 16),
              ],
            );

            return ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 20,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 30,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 50,
                          height: 5,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      // 1. Band / Project
                      Text(
                        presentation.bandName,
                        style: GoogleFonts.outfit(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 16),

                      if (compact) ...[
                        CompactSubstituteDetails(
                          request: firstRequest,
                          venue: venue,
                          location: location,
                          allowsStreet: allowsStreet,
                        ),
                        const SizedBox(height: 16),
                      ] else ...[
                      // 2. Request Type
                      Text(
                        'Request Type',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        presentation.requestType,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 3. Event Type (omit for New Band Member or if missing)
                      if (presentation.requestType != 'New Band Member' && presentation.eventType != null && presentation.eventType!.trim().isNotEmpty) ...[
                        Text(
                          'Event Type',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          presentation.eventType!.trim(),
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // 4. Role / Instrument
                      Text(
                        'Role / Instrument',
                        style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 10),
                      ],

                      ...group.requests.expand((req) {
                        final reqId = req.subRequestId ?? req.id ?? '';
                        final requestLocation =
                            showSavedEventDetails ? _requestLocation(req) : null;
                        final requestVenue = allowsStreet ? req.venue?.trim() ?? '' : '';
                        final isReqCreator = isCreatorOfSubRequest(req, currentUserId);
                        final bandAdminStatus = (req.bandId != null)
                            ? _getBandAdminStatus(req.bandId, currentUserId)
                            : BandAdminStatus.unauthorized;
                        final isReqAdmin = isReqCreator || bandAdminStatus == BandAdminStatus.authorized;
                        final isReqPending = !isReqCreator && bandAdminStatus == BandAdminStatus.unknown;
                        final isReqFailed = !isReqCreator && bandAdminStatus == BandAdminStatus.failed;
                        final hasApplied = currentUserId != null &&
                            !isReqAdmin &&
                            (req.responses.containsKey(currentUserId) || _appliedGigIds.contains(reqId));
                        final isAssigned = req.status == 'assigned' || (req.assignedUserId != null && req.assignedUserId!.trim().isNotEmpty);

                        final occurrenceKey = req.eventId ?? req.date ?? '';
                        final occurrences = group.requests.map((r) => r.eventId ?? r.date ?? '').toSet().toList();
                        final firstInOccurrence = identical(req, group.requests.firstWhere(
                          (r) => (r.eventId ?? r.date ?? '') == occurrenceKey));
                        final positionCard = Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E1A3A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF2E2A4E)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (!compact)
                                      Text(
                                        resolveSingleRole(req),
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    if (req.replacedMemberName != null && req.replacedMemberName!.trim().isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Replacing: ${req.replacedMemberName!.trim()}',
                                        style: GoogleFonts.inter(fontSize: 11, color: Colors.white60),
                                      ),
                                    ],
                                    if (!compact && requestLocation != null &&
                                        requestLocation != location) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        requestLocation,
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                    if (!compact && requestVenue.isNotEmpty && requestVenue != venue)
                                      Text('Venue: $requestVenue', style: GoogleFonts.inter(
                                        fontSize: 12, color: AppTheme.textSecondary,
                                      )),
                                  ],
                                ),
                              ),
                              if (isAssigned)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppTheme.success.withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Filled',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: AppTheme.success,
                                    ),
                                  ),
                                )
                              else if (isReqAdmin)
                                RequestManagementGate(hideWhenDenied:true,requestId:reqId,bandId:req.bandId,expectedCreatorId:req.creatorUserId ?? req.userId,builder:(_) => ElevatedButton(
                                  key: ValueKey('details_manage_request_$reqId'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryAccent,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(context);
                                    _openManageRequest(req);
                                  },
                                  child: Text(
                                    'Manage Request',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ))
                              else if (isReqPending)
                                SizedBox(
                                  key: ValueKey('details_auth_pending_$reqId'),
                                  height: 28,
                                  width: 60,
                                  child: Center(
                                    child: SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppTheme.primaryAccent.withValues(alpha: 0.6),
                                      ),
                                    ),
                                  ),
                                )
                              else if (isReqFailed)
                                OutlinedButton.icon(
                                  key: ValueKey('details_auth_retry_$reqId'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.textSecondary,
                                    side: BorderSide(color: AppTheme.textSecondary.withValues(alpha: 0.4)),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                  ),
                                  onPressed: () {
                                    setModalState(() {
                                      _retryBandAdminLookup(req.bandId);
                                    });
                                  },
                                  icon: const Icon(Icons.refresh_rounded, size: 12, color: AppTheme.textSecondary),
                                  label: Tooltip(
                                    message: 'Could not verify permissions. Retry',
                                    child: Text(
                                      'Retry',
                                      semanticsLabel: 'Could not verify permissions. Retry',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.textSecondary,
                                      ),
                                    ),
                                  ),
                                )
                              else if (hasApplied)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.white12,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Applied',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white70,
                                    ),
                                  ),
                                )
                              else
                                ElevatedButton(
                                  key: ValueKey('details_apply_$reqId'),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppTheme.primaryAccent,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  ),
                                  onPressed: () async {
                                    if (currentUserId == null) return;
                                    try {
                                      await appState.firebaseService.addResponseToSubRequestAsync(
                                        reqId,
                                        currentUserId,
                                      );
                                      setModalState(() {
                                        _appliedGigIds.add(reqId);
                                        req.responses[currentUserId] = true;
                                      });
                                      setState(() {
                                        _appliedGigIds.add(reqId);
                                        req.responses[currentUserId] = true;
                                      });
                                      appState.markSubRequestApplied(reqId);
                                      _rebuildAppliedGroups();
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          const SnackBar(
                                            content: Text('Applied for position!'),
                                            backgroundColor: AppTheme.success,
                                          ),
                                        );
                                        Navigator.pop(context);
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text('Failed to apply. Please try again.'),
                                            backgroundColor: AppTheme.danger,
                                          ),
                                        );
                                      }
                                    }
                                  },
                                  child: Text(
                                    'Apply',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                        return <Widget>[
                          if (group.eventCount > 1 && firstInOccurrence) ...[
                            Text('Event #${occurrences.indexOf(occurrenceKey) + 1}',
                              style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                            if (req.eventTitle?.trim().isNotEmpty == true)
                              Text(req.eventTitle!.trim(), style: GoogleFonts.inter(color: Colors.white, fontSize: 14)),
                            if (formatFindGigsDateTime(
                              req,
                              showSavedEventDetails: showSavedEventDetails,
                            ) case final String dateTime)
                              Text(dateTime, style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 12)),
                            const SizedBox(height: 8),
                          ],
                          positionCard,
                          if (showSavedEventDetails)
                            ShowSubRequestOnMapButton(request: req),
                        ];
                      }),
                      const SizedBox(height: 16),

                      // Applied retains its existing payment order and summary.
                      if (!showSavedEventDetails && paymentText != null)
                        paymentSection(paymentText),

                      // 5. Date & Time (omit for New Band Member or if missing)
                      if (!compact && presentation.requestType != 'New Band Member' && presentation.formattedDateTime != null && presentation.formattedDateTime!.trim().isNotEmpty) ...[
                        Text(
                          'Date & Time',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          presentation.formattedDateTime!.trim(),
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      // 6. Venue and address (clean omission if missing)
                      if (!compact && venue.isNotEmpty) ...[
                        Text('Venue', style: GoogleFonts.outfit(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        )),
                        Text(venue, style: GoogleFonts.inter(
                          color: AppTheme.textSecondary, fontSize: 14,
                        )),
                        const SizedBox(height: 16),
                      ],
                      if (!compact && location != null) ...[
                        Text(
                          venue.isEmpty ? 'Location / Venue' : 'Address',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.location_on_outlined, color: AppTheme.textSecondary, size: 18),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                location,
                                style: GoogleFonts.inter(color: AppTheme.textSecondary, fontSize: 14),
                              ),
                            ),
                          ],
                        ),
                        if (allowsStreet)
                          OpenEventAddressButton.forLocation(address: firstRequest.location),
                        const SizedBox(height: 16),
                      ],

                      // 7. Description / Details (clean omission if missing)
                      if (!compact && presentation.description != null && presentation.description!.trim().isNotEmpty) ...[
                        Text(
                          requestDescriptionLabel,
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          presentation.description!.trim(),
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppTheme.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      if (!compact && showSavedEventDetails && paymentText != null)
                        paymentSection(paymentText),

                      // Payment Details, when present.
                      if (!compact && presentation.payDetails != null && presentation.payDetails!.trim().isNotEmpty) ...[
                        Text(
                          'Payment Details',
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          presentation.payDetails!.trim(),
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppTheme.textSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],

                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return GradientScaffold(
      appBar: const CustomTopBar(
        title: 'Find Gigs',
        showBack: true,
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Find Gigs',
                      style: GoogleFonts.outfit(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (FeatureToggles.enableMapView &&
                          !FeatureToggles.showMapInTopBar) ...[
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pushNamed(context, '/gig-map');
                          },
                          icon: const Icon(Icons.map_rounded, color: AppTheme.primaryAccent, size: 16),
                          label: Text(
                            'Map View',
                            style: GoogleFonts.inter(
                              color: AppTheme.primaryAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            backgroundColor: AppTheme.primaryAccent.withValues(alpha: 0.12),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(color: AppTheme.primaryAccent.withValues(alpha: 0.3)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      const Icon(Icons.filter_list_rounded, color: Colors.white, size: 22),
                    ],
                  ),
                ],
              ),
            ),

            _buildRequestTabs(),
            const SizedBox(height: 16),

            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: AppTheme.primaryAccent))
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildGigsList(_substituteGigGroups),
                          _buildGigsList(_newMemberGigGroups),
                          _buildGigsList(
                            _appliedGigGroups,
                            showSavedEventDetails: false,
                          ),
                          _buildGigsList(
                            [..._substituteGigGroups, ..._newMemberGigGroups]
                                .where((g) => _savedGigIds.contains(g.groupId))
                                .toList(),
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestTabs() {
    const fontSize = 13.0;
    final scaledSize = MediaQuery.textScalerOf(context).scale(fontSize);
    final tabHeight = math.max(46.0, scaledSize * 2 * 1.2 + 12);

    return LayoutBuilder(builder: (context, constraints) {
      // Use the full width and allow scrolling when equal-width tabs would
      // press the request headings together at the user's text size.
      final scrollable = constraints.maxWidth < 420 * (scaledSize / fontSize);
      return TabBar(
        controller: _tabController,
        isScrollable: scrollable,
        tabAlignment: scrollable ? TabAlignment.start : TabAlignment.fill,
        padding: EdgeInsets.symmetric(horizontal: scrollable ? 0 : 16),
        indicatorColor: AppTheme.primaryAccent,
        labelColor: Colors.white,
        unselectedLabelColor: AppTheme.textSecondary,
        labelPadding: const EdgeInsets.symmetric(horizontal: 4),
        labelStyle: GoogleFonts.inter(
          fontWeight: FontWeight.bold,
          fontSize: fontSize,
          height: 1.2,
        ),
        tabs: [
          Tab(
            height: tabHeight,
            child: const Text(
              'Substitute\nRequests',
              semanticsLabel: 'Substitute Requests',
              textAlign: TextAlign.center,
            ),
          ),
          Tab(
            height: tabHeight,
            child: const Text(
              'New Member\nRequests',
              semanticsLabel: 'New Member Requests',
              textAlign: TextAlign.center,
            ),
          ),
          Tab(height: tabHeight, text: 'Applied'),
          Tab(height: tabHeight, text: 'Saved'),
        ],
      );
    });
  }

  Widget _buildGigsList(
    List<GigGroup> groupList, {
    bool showSavedEventDetails = true,
  }) {
    final appState = Provider.of<AppState>(context, listen: false);
    final currentUserId = appState.currentUserId;

    if (groupList.isEmpty) {
      return RefreshIndicator(
        color: AppTheme.primaryAccent,
        onRefresh: _loadSubRequests,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'No gigs in this list.',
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
      onRefresh: _loadSubRequests,
      child: ListView.builder(
        itemCount: groupList.length,
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        itemBuilder: (context, index) {
          final group = groupList[index];
          final id = group.groupId;
          final primaryReqId = group.requests.isNotEmpty
              ? (group.requests.first.subRequestId ?? group.requests.first.id ?? id)
              : id;
          final isSaved = _savedGigIds.contains(id);

          final hasDirectInvite = group.requests.any(
            (r) => r.targetUserIds != null && currentUserId != null && r.targetUserIds!.contains(currentUserId),
          );

          final isCreator = group.requests.any((r) => isCreatorOfSubRequest(r, currentUserId));
          final relevantBandIds = group.requests
              .map((r) => r.bandId?.trim())
              .where((b) => b != null && b.isNotEmpty && b != 'freelance' && b != 'standalone' && b != 'all')
              .cast<String>()
              .toSet();

          final bool isAdmin;
          final bool isAuthPending;
          final bool isAuthFailed;
          if (isCreator) {
            isAdmin = true;
            isAuthPending = false;
            isAuthFailed = false;
          } else if (relevantBandIds.isEmpty) {
            isAdmin = false;
            isAuthPending = false;
            isAuthFailed = false;
          } else {
            final statuses = relevantBandIds.map((bId) => _getBandAdminStatus(bId, currentUserId)).toList();
            if (statuses.any((s) => s == BandAdminStatus.authorized)) {
              isAdmin = true;
              isAuthPending = false;
              isAuthFailed = false;
            } else if (statuses.any((s) => s == BandAdminStatus.unknown)) {
              isAdmin = false;
              isAuthPending = true;
              isAuthFailed = false;
            } else if (statuses.any((s) => s == BandAdminStatus.failed)) {
              isAdmin = false;
              isAuthPending = false;
              isAuthFailed = true;
            } else {
              isAdmin = false;
              isAuthPending = false;
              isAuthFailed = false;
            }
          }

          final presentation = SubRequestCardPresentation.fromRequests(
            group.requests,
            bandNameOverride: group.bandName,
            descriptionOverride: group.description,
            payDetailsOverride: group.payDetails,
            currentUserId: currentUserId,
            isBandAdmin: isAdmin,
            isBandAdminPending: isAuthPending,
            isBandAdminFailed: isAuthFailed,
            appliedIds: _appliedGigIds,
            showSavedEventDetails: showSavedEventDetails,
          );
          final first = group.requests.first;
          final savedVenue = first.venue?.trim() ?? '';
          final showVenue = showSavedEventDetails && savedVenue.isNotEmpty &&
              group.requests.every((request) =>
                  !request.isNewMember &&
                  (request.locationPrecision != LocationPrecision.city ||
                      request.hasApproximateMapAddress) &&
                  request.venue?.trim() == savedVenue);
          final location = showSavedEventDetails
              ? group.location
              : presentation.locationVenue;
          void openDetails() => _showGigDetailsBottomSheet(
            group,
            showSavedEventDetails: showSavedEventDetails,
          );

          return GestureDetector(
            onTap: openDetails,
            child: Container(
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
                  // 1. Band / Project name + Bookmark icon
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          presentation.bandName,
                          style: GoogleFonts.outfit(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => _toggleSaveGig(id),
                        child: Icon(
                          isSaved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
                          color: isSaved ? AppTheme.primaryAccent : Colors.white,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),

                  if (group.isMultiple) ...[
                    Text('${group.eventCount} events · ${group.totalPositions} positions',
                      style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary)),
                    const SizedBox(height: 4),
                  ],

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

                  // 5. Location / Venue
                  if (showVenue && savedVenue.toLowerCase() != location?.toLowerCase()) ...[
                    const SizedBox(height: 4),
                    Text(
                      savedVenue,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                  if (location != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.location_on_outlined, color: AppTheme.textSecondary, size: 14),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            location,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                            maxLines: showSavedEventDetails ? null : 2,
                            overflow: showSavedEventDetails
                                ? null
                                : TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 12),

                  // 6. Contextual Action
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (isCreator || isAdmin)
                        RequestManagementGate(hideWhenDenied:true,requestId:primaryReqId,bandId:group.requests.first.bandId,expectedCreatorId:group.requests.first.creatorUserId ?? group.requests.first.userId,builder:(_) => ElevatedButton(
                          key: ValueKey('find_gigs_manage_request_$primaryReqId'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _openManageRequestGroup(group, openDetails),
                          child: Text(
                            'Manage Request',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ))
                      else if (isAuthPending)
                        SizedBox(
                          key: ValueKey('find_gigs_auth_pending_$primaryReqId'),
                          height: 34,
                          width: 80,
                          child: Center(
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppTheme.primaryAccent.withValues(alpha: 0.6),
                              ),
                            ),
                          ),
                        )
                      else if (isAuthFailed)
                        OutlinedButton.icon(
                          key: ValueKey('find_gigs_auth_retry_$primaryReqId'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textSecondary,
                            side: BorderSide(color: AppTheme.textSecondary.withValues(alpha: 0.4)),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () {
                            final bId = group.requests.firstWhere((r) => r.bandId != null, orElse: () => group.requests.first).bandId;
                            _retryBandAdminLookup(bId);
                          },
                          icon: const Icon(Icons.refresh_rounded, size: 14, color: AppTheme.textSecondary),
                          label: Tooltip(
                            message: 'Could not verify permissions. Retry',
                            child: Text(
                              'Retry',
                              semanticsLabel: 'Could not verify permissions. Retry',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        )
                      else if (presentation.hasApplied)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: AppTheme.success.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTheme.success.withValues(alpha: 0.45)),
                          ),
                          child: Text(
                            'Applied',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.success,
                            ),
                          ),
                        )
                      else
                        ElevatedButton(
                          key: ValueKey('find_gigs_apply_$primaryReqId'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryAccent,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () {
                            if (group.requests.length == 1) {
                              _applyToSingleSubRequest(group.requests.first);
                            } else {
                              openDetails();
                            }
                          },
                          child: Text(
                            'Apply',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      if (hasDirectInvite) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFFD700), Color(0xFFFFA500)],
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.star_rounded, color: Colors.white, size: 12),
                              const SizedBox(width: 4),
                              Text(
                                'Direct Invite',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
