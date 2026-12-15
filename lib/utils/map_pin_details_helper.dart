import '../services/location_service.dart';
import 'package:flutter/material.dart';
import '../models/sub_request.dart';
import '../views/gig_map_page.dart' show MapEventType, MapEventTypeHelper, MapCategory;

/// Presentation data model for displaying a Map View pin / note details card.
class MapPinDetails {
  final String id;
  final String bandName;
  final String? genre;
  final String typeDisplayLabel;
  final Color typeColor;
  final IconData typeIcon;
  final String? postedDateDisplay;
  final String? dateTimeDisplay;
  final String? description;
  final String? audioTrackTitle;
  final String? audioTrackInfo;
  final String? audioSnippetUrl;
  final bool hasUsableAudio;
  final List<String> positionsNeeded;
  final String? locationDisplay;

  const MapPinDetails({
    required this.id,
    required this.bandName,
    this.genre,
    required this.typeDisplayLabel,
    required this.typeColor,
    required this.typeIcon,
    this.postedDateDisplay,
    this.dateTimeDisplay,
    this.description,
    this.audioTrackTitle,
    this.audioTrackInfo,
    this.audioSnippetUrl,
    required this.hasUsableAudio,
    this.positionsNeeded = const [],
    this.locationDisplay,
  });
}

/// Canonical presentation resolver for Map View pins.
/// Ensures consistent field resolution and strict backward compatibility with legacy records.
MapPinDetails resolveMapPinDetails(SubRequest gig, {List<SubRequest>? groupedGigs}) {
  final id = gig.canonicalTargetId ?? '';

  final isEventProj = gig.extraFields['isEventProjection'] == true;
  final resolvedBandName = [
    gig.bandName,
    gig.extraFields['bandName'],
    gig.extraFields['BandName'],
    if (isEventProj) gig.extraFields['organizerName'],
    if (isEventProj) gig.eventTitle,
  ].whereType<String>().map((v) => v.trim()).firstWhere(
    (v) => v.isNotEmpty, orElse: () => isEventProj ? 'Event' : 'Band',
  );

  // 2. Genres / Band Types: Prefer canonical genre in extraFields, then style, fallback to null
  String? resolvedGenre = gig.extraFields['genre']?.toString().trim() ??
      gig.extraFields['Genre']?.toString().trim() ??
      gig.extraFields['genres']?.toString().trim() ??
      gig.style?.trim();
  if (resolvedGenre != null && resolvedGenre.isEmpty) {
    resolvedGenre = null;
  }
  // 3. Type resolution and display mapping
  final eventType = MapEventTypeHelper.getEventType(gig);
  final typeColor = MapEventTypeHelper.getColor(eventType);
  final typeIcon = MapEventTypeHelper.getIcon(eventType);

  final rawType = gig.requestType?.trim() ?? gig.extraFields['eventType']?.toString().trim() ?? '';
  final String typeDisplayLabel;
  if (rawType.toLowerCase() == 'demos / recordings' ||
      rawType.toLowerCase() == 'recorded music' ||
      eventType == MapEventType.recordedMusic) {
    typeDisplayLabel = 'Demos / Recordings';
  } else if (rawType.toLowerCase() == 'concert' || eventType == MapEventType.concert) {
    typeDisplayLabel = 'Concert';
  } else if (rawType.toLowerCase() == 'live gigs / rehearsals' ||
      rawType.toLowerCase() == 'gigs / rehearsals' ||
      rawType.toLowerCase() == 'gig / concert' ||
      rawType.toLowerCase() == 'gig' ||
      eventType == MapEventType.gigConcert) {
    typeDisplayLabel = 'Gig';
  } else if (rawType.toLowerCase() == 'rehearsal' || eventType == MapEventType.rehearsal) {
    typeDisplayLabel = 'Rehearsal';
  } else if (rawType.toLowerCase() == 'jam session' || eventType == MapEventType.jamSession) {
    typeDisplayLabel = 'Jam Session';
  } else if (rawType.toLowerCase() == 'gig promo' || eventType == MapEventType.gigPromo) {
    typeDisplayLabel = 'Gig Promo';
  } else if (gig.isNewMember || rawType.toLowerCase() == 'new member' || eventType == MapEventType.newMember) {
    typeDisplayLabel = 'New Member';
  } else if (rawType.toLowerCase() == 'subs' || rawType.toLowerCase() == 'substitute' || eventType == MapEventType.subs) {
    typeDisplayLabel = 'Substitute';
  } else if (rawType.toLowerCase() == 'paid gigs' || rawType.toLowerCase() == 'paid' || eventType == MapEventType.paid) {
    typeDisplayLabel = 'Paid Gigs';
  } else {
    typeDisplayLabel = MapEventTypeHelper.getShortLabel(eventType);
  }

  // 4. Posted date for Sub & Member Search pins (omit for ordinary Music pins or if missing timestamp)
  final String? postedDateDisplay = _resolvePostedDate(gig, eventType, rawType);

  // 5. Date & Time formatting: Omit if not applicable or unavailable
  String? dateTimeDisplay = _formatPinDateTime(gig);
  if (dateTimeDisplay != null && dateTimeDisplay.trim().isEmpty) {
    dateTimeDisplay = null;
  }

  // Some older audio pins used role or title for the track description.
  final legacyTrack = eventType == MapEventType.recordedMusic || gig.isMapOnlyPin;
  final resolvedDescription = [
    gig.description,
    gig.extraFields['details'],
    if (legacyTrack && !isEventProj) gig.eventTitle,
    if (legacyTrack && !isEventProj) gig.role,
  ].whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).firstOrNull;

  // 7. Audio Track Info (Title + Info)
  String? audioTrackTitle = gig.audioSnippetTitle?.trim() ??
      gig.extraFields['audioSnippetTitle']?.toString().trim() ??
      gig.extraFields['audioTitle']?.toString().trim() ??
      gig.extraFields['audioTrack']?.toString().trim();
  if (audioTrackTitle != null && audioTrackTitle.isEmpty) {
    audioTrackTitle = null;
  }

  String? audioTrackInfo = gig.extraFields['infoAudioTrack']?.toString().trim() ??
      gig.extraFields['audioInfo']?.toString().trim() ??
      gig.extraFields['infoAudio']?.toString().trim() ??
      gig.extraFields['audioTrackInfo']?.toString().trim();
  if (audioTrackInfo != null && audioTrackInfo.isEmpty) {
    audioTrackInfo = null;
  }

  // 8. Usable Audio URL
  String? audioUrl = gig.audioSnippetUrl?.trim() ??
      gig.extraFields['audioSnippetUrl']?.toString().trim() ??
      gig.extraFields['audioUrl']?.toString().trim() ??
      gig.extraFields['audioAssetPath']?.toString().trim();
  if (audioUrl != null && audioUrl.isEmpty) {
    audioUrl = null;
  }

  final bool hasUsableAudio = audioUrl != null &&
      (audioUrl.startsWith('http://') ||
          audioUrl.startsWith('https://') ||
          audioUrl.startsWith('assets/') ||
          audioUrl.startsWith('audio/') ||
          audioUrl.startsWith('blob:') ||
          audioUrl.startsWith('/') ||
          audioUrl.contains('.'));

  final positionsNeeded = <String>[];
  final seen = <String>{};
  for (final item in groupedGigs?.isNotEmpty == true ? groupedGigs! : [gig]) {
    final part = [item.voicePart, item.role].whereType<String>().map((v) => v.trim())
        .where((v) => v.isNotEmpty && !const {
          'substitute', 'new member', 'newmember', 'other', 'sub', 'map_pin',
        }.contains(v.toLowerCase())).firstOrNull;
    if (!isEventProj && part != null && seen.add(part.toLowerCase())) {
      positionsNeeded.add(part);
    }
  }

  final location = gig.location?.trim() ?? '';
  final city = gig.city?.trim() ?? '';
  final venue = gig.venue?.trim() ?? '';
  final address = gig.isNewMember
      ? (city.isNotEmpty ? city : LocationService.extractCityLabel(location))
      : (location.isNotEmpty && location != venue ? location : city);
  final resolvedLocationDisplay = [
    if (!gig.isNewMember && venue.isNotEmpty) venue,
    if (address.isNotEmpty && address != venue) address,
  ].join('\n');

  return MapPinDetails(
    id: id,
    bandName: resolvedBandName,
    locationDisplay: resolvedLocationDisplay.isEmpty ? null : resolvedLocationDisplay,
    genre: resolvedGenre,
    typeDisplayLabel: typeDisplayLabel,
    typeColor: typeColor,
    typeIcon: typeIcon,
    postedDateDisplay: postedDateDisplay,
    dateTimeDisplay: dateTimeDisplay,
    description: resolvedDescription,
    audioTrackTitle: audioTrackTitle,
    audioTrackInfo: audioTrackInfo,
    audioSnippetUrl: audioUrl,
    hasUsableAudio: hasUsableAudio,
    positionsNeeded: positionsNeeded,
  );
}

String? _resolvePostedDate(SubRequest gig, MapEventType eventType, String rawType) {
  // Only show for Sub & Member Search pins:
  // - Substitute Requests
  // - New Member Requests
  // - other pins belonging to Sub & Member Search category (e.g. paid)
  final isSubOrMemberSearch = MapEventTypeHelper.getCategory(eventType) == MapCategory.subAndMember ||
      rawType.toLowerCase() == 'subs' ||
      rawType.toLowerCase() == 'substitute' ||
      rawType.toLowerCase() == 'substitute request' ||
      rawType.toLowerCase() == 'new member' ||
      rawType.toLowerCase() == 'new member request' ||
      rawType.toLowerCase() == 'paid' ||
      rawType.toLowerCase() == 'paid gigs';

  if (!isSubOrMemberSearch) {
    return null;
  }

  // Resolve timestamp from canonical createdAt or legacy extraFields
  dynamic rawTs = gig.createdAt ??
      gig.extraFields['CreatedAt'] ??
      gig.extraFields['createdAt'] ??
      gig.extraFields['created_at'] ??
      gig.extraFields['timestamp'] ??
      gig.extraFields['postedAt'] ??
      gig.extraFields['posted_at'] ??
      gig.extraFields['postedDate'] ??
      gig.extraFields['PostedDate'];

  if (rawTs == null) {
    return null;
  }

  DateTime? dt;
  if (rawTs is int) {
    if (rawTs > 1000000000000) {
      dt = DateTime.fromMillisecondsSinceEpoch(rawTs);
    } else if (rawTs > 1000000000) {
      dt = DateTime.fromMillisecondsSinceEpoch(rawTs * 1000);
    }
  } else if (rawTs is String) {
    final parsedInt = int.tryParse(rawTs);
    if (parsedInt != null) {
      if (parsedInt > 1000000000000) {
        dt = DateTime.fromMillisecondsSinceEpoch(parsedInt);
      } else if (parsedInt > 1000000000) {
        dt = DateTime.fromMillisecondsSinceEpoch(parsedInt * 1000);
      }
    } else {
      dt = DateTime.tryParse(rawTs);
    }
  }

  if (dt == null) {
    return null;
  }

  return 'Posted: ${_formatDate(dt)}';
}

String? _formatPinDateTime(SubRequest gig) {
  // Calendar projections store ISO instants. Schedule rows already contain
  // local wall-clock times, so use those unchanged whenever available.
  if (gig.extraFields['isEventProjection'] == true &&
      (gig.startTime?.trim().isEmpty ?? true)) {
    DateTime? instant(String key) {
      final value = gig.extraFields[key]?.toString() ?? '';
      return value.contains('T') ? DateTime.tryParse(value)?.toLocal() : null;
    }
    final start = instant('startDateTime');
    final end = instant('endDateTime');
    if (start != null) {
      String time(DateTime d) => _formatTime(d.toIso8601String().split('T').last);
      final from = '${_formatDate(start)} · ${time(start)}';
      if (end == null || !end.isAfter(start)) return from;
      final until = DateUtils.isSameDay(start, end)
          ? time(end) : '${_formatDate(end)} · ${time(end)}';
      return '$from – $until';
    }
  }
  // If formattedTimeRange or explicit DateLabel is provided
  if (gig.formattedTimeRange != null && gig.formattedTimeRange!.trim().isNotEmpty) {
    if (gig.date != null && gig.date!.trim().isNotEmpty) {
      final parsedDate = DateTime.tryParse(gig.date!.trim());
      if (parsedDate != null) {
        return '${_formatDate(parsedDate)} · ${gig.formattedTimeRange!.trim()}';
      }
    }
    return gig.formattedTimeRange!.trim();
  }

  if (gig.date == null || gig.date!.trim().isEmpty) {
    return null;
  }

  final dt = DateTime.tryParse(gig.date!.trim());
  if (dt == null) {
    return gig.date!.trim();
  }

  final datePart = _formatDate(dt);
  final start = gig.startTime?.trim();
  final end = gig.endTime?.trim();

  if (start != null && start.isNotEmpty && end != null && end.isNotEmpty) {
    return '$datePart · ${_formatTime(start)} – ${_formatTime(end)}';
  } else if (start != null && start.isNotEmpty) {
    return '$datePart · ${_formatTime(start)}';
  }

  return datePart;
}

String _formatDate(DateTime dt) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
}

String _formatTime(String rawTime) {
  final match = RegExp(r'^(\d{1,2})[:.](\d{2})').firstMatch(rawTime);
  if (match != null) {
    final h = match.group(1)!.padLeft(2, '0');
    final m = match.group(2)!;
    return '$h:$m';
  }
  return rawTime;
}
