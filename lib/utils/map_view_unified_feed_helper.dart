import 'dart:math' as math;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../models/sub_request.dart';
import '../views/gig_map_page.dart' show MapEventType, MapCategory, MapEventTypeHelper;
import 'date_parser.dart';
import 'map_event_activity_helper.dart';

/// Centralized presentation classification for every Map View item.
/// Every displayed item resolves to exactly one source kind.
enum MapItemKind {
  event,
  eventSchedulePart,
  staffingRequest,
  newMemberRequest,
  musicPromotion,
  liveBroadcast,
  mockDemo,
}

enum MapMusicFilter { gigs, sessions }

MapMusicFilter? mapMusicFilterFor(SubRequest item) {
  switch (classifyMapItem(item)) {
    case MapItemKind.staffingRequest:
    case MapItemKind.newMemberRequest:
    case MapItemKind.liveBroadcast:
      return null;
    case MapItemKind.event:
    case MapItemKind.eventSchedulePart:
    case MapItemKind.musicPromotion:
    case MapItemKind.mockDemo:
      return MapEventTypeHelper.getEventType(item) == MapEventType.jamSession
          ? MapMusicFilter.sessions
          : MapMusicFilter.gigs;
  }
}

/// Represents a processed, deduplicated visual map marker item.
class UnifiedMapMarkerItem {
  final String id;
  final SubRequest primaryGig;
  final List<SubRequest> groupedGigs;
  final MapItemKind kind;
  final LatLng position;
  final LatLng originalPosition;
  final bool isLive;

  const UnifiedMapMarkerItem({
    required this.id,
    required this.primaryGig,
    this.groupedGigs = const [],
    required this.kind,
    required this.position,
    required this.originalPosition,
    this.isLive = false,
  });
}

/// Classifies any [SubRequest] or map entity into its canonical [MapItemKind].
/// Uses canonical fields only; never searches arbitrary description text.
MapItemKind classifyMapItem(SubRequest item) {
  final id = item.id ?? '';

  // 1. Mock / Demo Fixtures
  if (id.startsWith('mock_') || item.subRequestId?.startsWith('mock_') == true) {
    return MapItemKind.mockDemo;
  }

  // 2. Go Live Broadcasts
  if (item.extraFields['isLiveBroadcast'] == true ||
      id.startsWith('live:') ||
      item.extraFields['broadcastId'] != null) {
    return MapItemKind.liveBroadcast;
  }

  // 3. Automatic Event Projections (Band Events & Public Calendar Events)
  final isEventProj = item.extraFields['isEventProjection'] == true ||
      id.startsWith('event:') ||
      item.extraFields['eventSource'] != null;
  if (isEventProj) {
    final schedulePartId = item.extraFields['schedulePartId']?.toString();
    final hasSchedulePart = schedulePartId != null && schedulePartId.trim().isNotEmpty;
    final segments = id.split(':');
    final isMultiPartId = (id.startsWith('event:public:') && segments.length >= 4) ||
        (id.startsWith('event:private:') && segments.length >= 5);
    if (hasSchedulePart || isMultiPartId) {
      return MapItemKind.eventSchedulePart;
    }
    return MapItemKind.event;
  }

  // 4. Manual Music Promotion Pins (created via Map View upload)
  final notifMode = (item.extraFields['NotificationMode'] ?? item.extraFields['notificationMode'])?.toString();
  final role = item.role?.toString().toLowerCase();
  final reqType = item.requestType?.toString().toLowerCase();
  final rawEventType = item.extraFields['eventType']?.toString().toLowerCase();

  final isMusicPromotion = notifMode == 'map_pin' ||
      role == 'map_pin' ||
      rawEventType == 'gigpromo' ||
      rawEventType == 'gig_promo' ||
      reqType == 'gig promo' ||
      reqType == 'music promotion';

  if (isMusicPromotion) {
    return MapItemKind.musicPromotion;
  }

  // 5. Staffing Searches: New Member vs Substitute Request
  final isNewMember = item.isNewMember ||
      reqType == 'new member' ||
      reqType == 'newmember' ||
      rawEventType == 'newmember' ||
      rawEventType == 'new_member';

  if (isNewMember) {
    return MapItemKind.newMemberRequest;
  }

  // 6. Otherwise: Staffing Request (Substitute request, open band positions)
  return MapItemKind.staffingRequest;
}

/// Returns a stable, collision-free marker ID prefixed with its source namespace.
String getNamespacedMarkerId(SubRequest item) {
  final kind = classifyMapItem(item);
  final rawId = (item.canonicalTargetId ?? item.id ?? '').trim();
  switch (kind) {
    case MapItemKind.event:
    case MapItemKind.eventSchedulePart:
      return rawId.startsWith('event:') ? rawId : 'event:$rawId';
    case MapItemKind.musicPromotion:
      return rawId.startsWith('map_pin:') ? rawId : 'map_pin:$rawId';
    case MapItemKind.liveBroadcast:
      return rawId.startsWith('live:') ? rawId : 'live:$rawId';
    case MapItemKind.mockDemo:
      return rawId.startsWith('mock:') ? rawId : 'mock:$rawId';
    case MapItemKind.newMemberRequest:
    case MapItemKind.staffingRequest:
      return rawId.startsWith('subrequest:') ? rawId : 'subrequest:$rawId';
  }
}

/// Returns the deduplication key for an item.
/// Ensures public and private projections of the same Event deduplicate deterministically.
/// Different bands with the same eventId remain separate.
/// Accidental collisions between public events and band events remain separate.
String getDeduplicationKey(SubRequest item) {
  final kind = classifyMapItem(item);
  if (kind == MapItemKind.event || kind == MapItemKind.eventSchedulePart) {
    final eventId = item.eventId ?? item.extraFields['eventId']?.toString() ?? item.id ?? '';
    final partId = item.extraFields['schedulePartId']?.toString() ?? '';
    final bandId = (item.bandId ?? item.extraFields['bandId'] ?? item.extraFields['originBandId'] ?? item.extraFields['canonicalBandId'])?.toString().trim();

    if (bandId != null && bandId.isNotEmpty) {
      // Band-scoped event identity
      return 'event_dedup:band:$bandId:$eventId:$partId';
    } else {
      // Pure public calendar event
      return 'event_dedup:public:$eventId:$partId';
    }
  }
  if (kind == MapItemKind.staffingRequest || kind == MapItemKind.newMemberRequest) {
    final subId = item.subRequestId ?? item.id ?? '';
    return 'sub_dedup:$subId';
  }
  return getNamespacedMarkerId(item);
}

/// Returns the primary [MapCategory] for a given [MapItemKind].
MapCategory getCategoryForKind(MapItemKind kind) {
  switch (kind) {
    case MapItemKind.event:
    case MapItemKind.eventSchedulePart:
    case MapItemKind.musicPromotion:
    case MapItemKind.liveBroadcast:
    case MapItemKind.mockDemo:
      return MapCategory.music;
    case MapItemKind.staffingRequest:
    case MapItemKind.newMemberRequest:
      return MapCategory.subAndMember;
  }
}

/// Evaluates whether an item's start date falls within the local calendar week of [now].
/// Uses standard Monday-to-Sunday calendar boundaries.
/// Returns false if the item has no date or is undated.
bool isDateWithinLocalCalendarWeek(SubRequest item, {DateTime? now}) {
  final current = now ?? DateTime.now();

  DateTime? eventDate;
  if (item.extraFields['startDateTime'] != null) {
    eventDate = parseDateTime(item.extraFields['startDateTime']);
  }
  if (eventDate == null && item.date != null && item.date!.trim().isNotEmpty) {
    final d = item.date!.trim();
    if (d.contains('T')) {
      eventDate = parseDateTime(d);
    } else {
      eventDate = DateTime.tryParse(d);
    }
  }

  // Undated promotion pins or items missing a date never match "This Week"
  if (eventDate == null) {
    return false;
  }

  final localDate = eventDate.toLocal();
  final localNow = current.toLocal();

  // Calculate local week start (Monday 00:00:00) and end (Sunday 23:59:59.999)
  final startOfWeek = DateTime(localNow.year, localNow.month, localNow.day - (localNow.weekday - 1));
  final endOfWeek = DateTime(localNow.year, localNow.month, localNow.day + (7 - localNow.weekday), 23, 59, 59, 999);

  final isInWeek = !localDate.isBefore(startOfWeek) && !localDate.isAfter(endOfWeek);
  if (!isInWeek) return false;

  // Must also be currently visible (not already ended/expired)
  return isMapEventVisible(item, now: current);
}

/// Pure filtering policy function for Map View.
/// Evaluates whether [item] matches the active [mainCategory], [subCategory], and [instrumentQuery].
bool isItemMatchingFilter({
  required SubRequest item,
  required String? mainCategory,
  required String? subCategory,
  required String instrumentQuery,
  Set<MapMusicFilter> musicFilters = const {MapMusicFilter.gigs, MapMusicFilter.sessions},
  DateTime? now,
}) {
  final current = now ?? DateTime.now();

  // 1. Client-side visibility check: expired/past items are hidden
  if (!isMapEventVisible(item, now: current)) {
    return false;
  }

  final kind = classifyMapItem(item);
  if (musicFilters.length < MapMusicFilter.values.length) {
    final musicFilter = mapMusicFilterFor(item);
    if (musicFilter != null && !musicFilters.contains(musicFilter)) return false;
  }

  // 2. Primary Category Filter
  if (mainCategory == 'Music') {
    // Show: Events, schedule parts, Music Promotion pins, active Go Live broadcasts, mock demos
    // Do NOT show: staffing or new member requests
    if (kind == MapItemKind.staffingRequest || kind == MapItemKind.newMemberRequest) {
      return false;
    }

    return true;
  }

  if (mainCategory == 'Sub & Member Search') {
    // Show: eligible open Substitute requests and New Member requests
    // Do NOT show: Events, Music Promotion pins, Go Live broadcasts
    if (kind != MapItemKind.staffingRequest && kind != MapItemKind.newMemberRequest) {
      return false;
    }

    // Secondary subfilter under Sub & Member Search
    if (subCategory != null &&
        subCategory != 'All Sub/Member' &&
        subCategory != 'All Sub & Member') {
      if (subCategory == 'Substitutes' || subCategory == 'Substitute' || subCategory == 'Subs') {
        if (kind != MapItemKind.staffingRequest) return false;
      } else if (subCategory == 'New Members' || subCategory == 'New Member') {
        if (kind != MapItemKind.newMemberRequest) return false;
      } else if (subCategory == 'Paid Gigs' || subCategory == 'Paid') {
        if (!item.isPaid && item.payAmount == null) return false;
      }
    }

    // Instrument search query
    if (instrumentQuery.trim().isNotEmpty) {
      final q = instrumentQuery.trim().toLowerCase();
      final vp = (item.voicePart ?? '').toLowerCase();
      final r = (item.role ?? '').toLowerCase();
      final d = (item.description ?? '').toLowerCase();
      if (!vp.contains(q) && !r.contains(q) && !d.contains(q)) {
        return false;
      }
    }

    return true;
  }

  if (mainCategory == 'This Week' || mainCategory == 'THIS WEEK') {
    // Show only items within current local calendar week
    return isDateWithinLocalCalendarWeek(item, now: current);
  }

  // When no category is selected ('All' mode):
  return true;
}

/// Processes raw feeds into unified, deduplicated marker items.
///
/// Rules:
/// 1. Group staffing requests with the same `requestGroupId` into ONE visual marker.
/// 2. Multi-part events render one marker per schedule part; container parent is omitted.
/// 3. Public and private projections of the same Event deduplicate deterministically.
/// 4. Items sharing one point remain selectable without moving their coordinates.
List<UnifiedMapMarkerItem> processUnifiedMapItems({
  required List<SubRequest> staffingAndPromoItems,
  required List<SubRequest> eventItems,
  List<SubRequest> liveBroadcastItems = const [],
  List<SubRequest> mockItems = const [],
  LatLng? Function(SubRequest)? addressPoint,
  double zoom = 12.5,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();

  // Combine all items
  final allCandidates = <SubRequest>[
    ...staffingAndPromoItems,
    ...eventItems,
    ...liveBroadcastItems,
    ...mockItems,
  ];

  // 1. Filter out invalid coordinates and expired items
  final validItems = allCandidates.where((item) {
    if (item.latitude == null || item.longitude == null) return false;
    if (!item.latitude!.isFinite || !item.longitude!.isFinite) return false;
    if (item.latitude! < -90.0 || item.latitude! > 90.0) return false;
    if (item.longitude! < -180.0 || item.longitude! > 180.0) return false;
    return isMapEventVisible(item, now: current);
  }).toList();

  // 2. Deterministic Deduplication:
  // Public/private copies of the same Event deduplicate into one entry (preferring private band projection).
  final dedupedMap = <String, SubRequest>{};
  for (final item in validItems) {
    final key = getDeduplicationKey(item);
    if (!dedupedMap.containsKey(key)) {
      dedupedMap[key] = item;
    } else {
      final existing = dedupedMap[key]!;
      // Prefer private band projection over public projection
      final existingIsPublic = existing.extraFields['eventSource'] == 'public_calendar' || (existing.id ?? '').startsWith('event:public:');
      final newIsPrivate = item.extraFields['eventSource'] == 'private_band' || (item.id ?? '').startsWith('event:private:');
      if (existingIsPublic && newIsPrivate) {
        dedupedMap[key] = item;
      }
    }
  }

  final dedupedList = dedupedMap.values.toList();

  // 3. Multi-part Event Parent Omission:
  // If schedule parts exist for an event, omit the standalone container parent marker.
  final eventsWithParts = <String>{};
  for (final item in dedupedList) {
    final kind = classifyMapItem(item);
    if (kind == MapItemKind.eventSchedulePart) {
      final evId = item.eventId ?? item.extraFields['eventId']?.toString();
      if (evId != null && evId.isNotEmpty) {
        eventsWithParts.add(evId);
      }
    }
  }

  final itemsFilteredOfParentEvents = dedupedList.where((item) {
    final kind = classifyMapItem(item);
    if (kind == MapItemKind.event) {
      final evId = item.eventId ?? item.extraFields['eventId']?.toString();
      if (evId != null && eventsWithParts.contains(evId)) {
        return false; // Parent container omitted because schedule parts exist
      }
    }
    return true;
  }).toList();

  // 4. Staffing Grouping:
  // Multiple slots with the same requestGroupId within the same band/creator scope form ONE visual marker.
  // Independent bands/creators with colliding requestGroupId strings are kept strictly isolated.
  final groupedStaffing = <String, List<SubRequest>>{};
  final standaloneItems = <SubRequest>[];

  for (final item in itemsFilteredOfParentEvents) {
    final kind = classifyMapItem(item);
    // New Member postings are separate positions even on older shared group IDs.
    if (kind == MapItemKind.staffingRequest || (kind == MapItemKind.newMemberRequest && !item.hasRecruitmentMapTarget)) {
      final groupId = item.requestGroupId?.trim();
      if (groupId != null && groupId.isNotEmpty) {
        final ownerScope = (item.bandId ?? item.creatorUserId ?? '').trim();
        final groupKey = ownerScope.isNotEmpty ? '${ownerScope}_$groupId' : groupId;
        groupedStaffing.putIfAbsent(groupKey, () => []).add(item);
        continue;
      }
    }
    standaloneItems.add(item);
  }

  final markers = <UnifiedMapMarkerItem>[];

  // Add grouped staffing items
  groupedStaffing.forEach((groupKey, groupMembers) {
    // A group can contain several places. Preserve each saved point and
    // do not combine distinct address labels that share a city-level point.
    final places = <({LatLng point, String location}), List<SubRequest>>{};
    for (final member in groupMembers) {
      final point = LatLng(member.latitude!, member.longitude!);
      final location = (member.location ?? member.city ?? '').trim().toLowerCase();
      places.putIfAbsent((point: point, location: location), () => []).add(member);
    }

    places.forEach((place, members) {
      members.sort((a, b) => (a.id ?? '').compareTo(b.id ?? ''));
      final primary = members.first;
      final subKey = places.length > 1
          ? '${groupKey}_${primary.canonicalTargetId}'
          : groupKey;
      final markerId = 'reqgrp_$subKey';
      final kind = classifyMapItem(primary);
      final origPos = LatLng(primary.latitude!, primary.longitude!);
      final renderedPos = addressPoint?.call(primary) ?? origPos;
      markers.add(UnifiedMapMarkerItem(
        id: markerId,
        primaryGig: primary,
        groupedGigs: members,
        kind: kind,
        position: renderedPos,
        originalPosition: origPos,
        isLive: isMapEventCurrentlyActive(primary, now: current),
      ));
    });
  });

  // Add standalone items
  for (final item in standaloneItems) {
    final markerId = getNamespacedMarkerId(item);
    final kind = classifyMapItem(item);
    final origPos = LatLng(item.latitude!, item.longitude!);
    final renderedPos = addressPoint?.call(item) ?? origPos;
    markers.add(UnifiedMapMarkerItem(
      id: markerId,
      primaryGig: item,
      groupedGigs: [item],
      kind: kind,
      position: renderedPos,
      originalPosition: origPos,
      isLive: isMapEventCurrentlyActive(item, now: current),
    ));
  }

  // Sort final marker list deterministically by ID
  markers.sort((a, b) => a.id.compareTo(b.id));
  _separateRecruitmentPins(markers, zoom);
  return markers;
}

// Fan out coincident recruitment markers in display pixels. The original city,
// resolved building, saved coordinates and other marker types stay untouched.
void _separateRecruitmentPins(List<UnifiedMapMarkerItem> markers, double zoom) {
  final groups = <LatLng, List<int>>{};
  for (var i = 0; i < markers.length; i++) {
    final marker = markers[i];
    if (marker.primaryGig.hasRecruitmentMapTarget) {
      groups.putIfAbsent(marker.position, () => []).add(i);
    }
  }
  for (final entry in groups.entries) {
    final ids = entry.value;
    if (ids.length < 2) continue;
    final centre = entry.key;
    // At regional zoom keep the group close to its actual town.
    final degreesPerPixel = 360 / (256 * math.pow(2, math.max(10, zoom)));
    // Keep adjacent pin centres 44 logical pixels apart at street zoom.
    final radius = 22 * degreesPerPixel / math.sin(math.pi / ids.length);
    final latitudeScale = math.cos(centre.latitude * math.pi / 180);
    for (var j = 0; j < ids.length; j++) {
      final marker = markers[ids[j]];
      final angle = 2 * math.pi * j / ids.length;
      markers[ids[j]] = UnifiedMapMarkerItem(
        id: marker.id,
        primaryGig: marker.primaryGig,
        groupedGigs: marker.groupedGigs,
        kind: marker.kind,
        originalPosition: marker.originalPosition,
        isLive: marker.isLive,
        position: LatLng(
          centre.latitude + radius * latitudeScale * math.sin(angle),
          centre.longitude + radius * math.cos(angle),
        ),
      );
    }
  }
}

/// Only match a visible public projection, never a nearby pin or a private
/// event that happens to have the same event ID.
UnifiedMapMarkerItem? publicCalendarMarker(
  Iterable<UnifiedMapMarkerItem> visible, String eventId,
) {
  if (eventId.trim().isEmpty) return null;
  return visible.where((marker) {
    final row = marker.primaryGig;
    return row.extraFields['eventSource'] == 'public_calendar' &&
        row.eventId == eventId &&
        row.canonicalTargetId == 'event:public:$eventId';
  }).firstOrNull;
}

/// Keep real coordinates, including when several entries share one building.
List<UnifiedMapMarkerItem> markersAtSelection(
  List<UnifiedMapMarkerItem> visible, SubRequest selected,
) {
  final id = selected.canonicalTargetId;
  if (id == null) return const [];
  final point = visible.where((m) =>
      m.groupedGigs.any((g) => g.canonicalTargetId == id)).firstOrNull?.position;
  if (point == null) return const [];
  return visible.where((m) => m.position == point).toList();
}

/// Centralized bitmap cache for Map View marker icons.
/// Keyed by kind, eventType, live active/static, blink phase, color/theme, and scale.
class UnifiedMarkerIconCache {
  static final UnifiedMarkerIconCache instance = UnifiedMarkerIconCache._();
  UnifiedMarkerIconCache._();

  static const int maxCacheEntries = 256;
  final Map<String, BitmapDescriptor> _cache = {};
  int _bitmapGenerationCount = 0;

  int get generationCount => _bitmapGenerationCount;
  int get cachedIconCount => _cache.length;

  void resetStats() {
    _bitmapGenerationCount = 0;
  }

  void clear() {
    _cache.clear();
    _bitmapGenerationCount = 0;
  }

  static String buildCacheKey({
    required MapItemKind kind,
    required MapEventType eventType,
    required bool isLive,
    required bool blinkPhase,
    required bool isDarkTheme,
    double scale = 1.0,
  }) {
    return '${kind.name}:${eventType.name}:$isLive:$blinkPhase:$isDarkTheme:$scale';
  }

  Future<BitmapDescriptor> getOrCreateIcon({
    required MapItemKind kind,
    required MapEventType eventType,
    required bool isLive,
    required bool blinkPhase,
    required bool isDarkTheme,
    double scale = 1.0,
    required Future<BitmapDescriptor> Function() generator,
  }) async {
    final key = buildCacheKey(
      kind: kind,
      eventType: eventType,
      isLive: isLive,
      blinkPhase: blinkPhase,
      isDarkTheme: isDarkTheme,
      scale: scale,
    );

    if (_cache.containsKey(key)) {
      return _cache[key]!;
    }

    _bitmapGenerationCount++;
    final icon = await generator();
    putIcon(key, icon);
    return icon;
  }

  BitmapDescriptor? getCachedIcon({
    required MapItemKind kind,
    required MapEventType eventType,
    required bool isLive,
    required bool blinkPhase,
    required bool isDarkTheme,
    double scale = 1.0,
  }) {
    final key = buildCacheKey(
      kind: kind,
      eventType: eventType,
      isLive: isLive,
      blinkPhase: blinkPhase,
      isDarkTheme: isDarkTheme,
      scale: scale,
    );
    return _cache[key];
  }

  void putIcon(String key, BitmapDescriptor icon) {
    if (_cache.length >= maxCacheEntries && !_cache.containsKey(key)) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = icon;
  }
}

