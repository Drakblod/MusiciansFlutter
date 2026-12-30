import '../views/gig_map_page.dart' show MapEventType;
import '../models/sub_request.dart';
import '../models/mock_live_rehearsal.dart';
import 'date_parser.dart';
import 'map_view_unified_feed_helper.dart';
import 'sub_request_card_helper.dart'
    show parseSubRequestCalendarDate, subRequestExpirationBoundary;

/// Helper to determine whether a map item (Gig/Concert or Rehearsal) is currently active.
///
/// Boundary rule:
/// An item is active if and only if: `start <= now < end`
/// (Strictly `< end`, not `<= end`).
///
/// Only items with [MapEventType.gigConcert] or [MapEventType.rehearsal] are eligible.
/// All other types return `false`.

bool isMapItemActive({
  required MapEventType type,
  DateTime? startDateTime,
  DateTime? endDateTime,
  String? date,
  String? startTime,
  String? endTime,
  String? timeRange,
  DateTime? now,
}) {
  // Only Gig, Concert and Rehearsal are eligible for active state.
  if (type != MapEventType.gigConcert && type != MapEventType.concert && type != MapEventType.rehearsal) {
    return false;
  }

  final current = now ?? DateTime.now();

  // 1. Direct DateTime objects
  DateTime? start = startDateTime;
  DateTime? end = endDateTime;

  // 2. Parse from date and time strings if start is not already provided
  if (start == null && date != null && date.trim().isNotEmpty) {
    final parsedDate = _parseDateOnly(date.trim());
    if (parsedDate != null) {
      final startComponents = _parseTimeComponents(startTime) ?? _parseStartTimeFromRange(timeRange);
      if (startComponents != null) {
        start = DateTime(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
          startComponents.hour,
          startComponents.minute,
        );

        if (end == null) {
          final endComponents = _parseTimeComponents(endTime) ?? _parseEndTimeFromRange(timeRange);
          if (endComponents != null) {
            end = DateTime(
              parsedDate.year,
              parsedDate.month,
              parsedDate.day,
              endComponents.hour,
              endComponents.minute,
            );
          }
        }
      } else {
        // Date might be a full ISO datetime string with time component
        final fullParsed = parseDateTime(date);
        if (fullParsed != null && (fullParsed.hour != 0 || fullParsed.minute != 0 || date.contains('T'))) {
          start = fullParsed.toLocal();
        }
      }
    }
  }

  // Both a valid start and valid end MUST be resolved. Never infer or invent an event duration.
  if (start == null || end == null) {
    return false;
  }

  // Handling of midnight-crossing events:
  // If end time is numerically less than or equal to start time, add 1 day to end.
  if (!end.isAfter(start)) {
    end = end.add(const Duration(days: 1));
  }

  // Canonical boundary condition: start <= now < end
  return !current.isBefore(start) && current.isBefore(end);
}

/// Returns the start and the boundary at which an item leaves Map View.
({DateTime? start, DateTime? cutoff}) _mapVisibilityTimes(SubRequest gig) {
  final kind = classifyMapItem(gig);
  final isStaffing = kind == MapItemKind.staffingRequest;
  final fields = gig.extraFields;
  DateTime? start = parseDateTime(fields['startDateTime'] ?? fields['StartDateTime']);
  DateTime? end = parseDateTime(fields['endDateTime'] ?? fields['EndDateTime']);

  final date = gig.date;
  if (date != null) {
    final day = (isStaffing ? parseSubRequestCalendarDate(date) : null) ??
        _parseDateOnly(date.trim());
    if (day != null) {
      DateTime? clockTime(String? raw) {
        final time = _parseTimeComponents(raw);
        if (time == null) return null;
        return DateTime(day.year, day.month, day.day, time.hour, time.minute);
      }

      start ??= clockTime(gig.startTime);
      end ??= clockTime(gig.endTime);
    }
  }

  if (end != null && start != null && !end.isAfter(start)) {
    final nextDay = end.isUtc ? DateTime.utc : DateTime.new;
    end = nextDay(
      end.year, end.month, end.day + 1, end.hour, end.minute,
      end.second, end.millisecond, end.microsecond,
    );
  }

  // A dated request lasts through its calendar day if the end time is
  // missing. For events, retain the start-only cutoff. Legacy date-only
  // pins must also leave the map, even without an explicit clock time.
  final dated = isStaffing || kind == MapItemKind.musicPromotion ||
      kind == MapItemKind.event || kind == MapItemKind.eventSchedulePart;
  final dayEnd = dated && end == null && (isStaffing || start == null)
      ? subRequestExpirationBoundary(gig)
      : null;
  final scheduled = end ?? dayEnd ?? start;
  final expires = parseDateTime(fields['expiresAt'] ?? fields['ExpiresAt']);
  // A separate expiry can shorten visibility but never prolong a finished gig.
  final cutoff = expires != null && (scheduled == null || expires.isBefore(scheduled))
      ? expires
      : scheduled;
  return (start: start, cutoff: cutoff);
}

/// An item is visible up to, but excluding, its cutoff if one is known.
bool isMapEventVisible(SubRequest gig, {DateTime? now}) {
  final cutoff = _mapVisibilityTimes(gig).cutoff;
  return cutoff == null || (now ?? DateTime.now()).isBefore(cutoff);
}

/// Evaluates whether an Event pin is currently active (blinking).
///
/// Blinking Rules:
/// - Only eligible types: Gig/Concert/Live Performance ([MapEventType.gigConcert], [MapEventType.concert])
///   or Rehearsal ([MapEventType.rehearsal]).
/// - All other event types (Jam Session, Recorded Music, Promo, New Member, Subs, Paid, generic Event)
///   remain static and NEVER blink.
/// - Boundary condition: strictly active if and only if: `start <= now < end` (strictly `< end`).
/// - Future Events (`now < start`): visible but static (never blinking).
/// - Past Events (`now >= end`): absent (filtered out of map).
/// - Missing end time: strictly non-active (never blinks, never infers or invents an end duration).
bool isMapEventCurrentlyActive(SubRequest gig, {DateTime? now}) {
  if (gig.extraFields['isLive'] == false || gig.extraFields['isLiveBroadcast'] == false) {
    return false;
  }

  final eventType = _resolveMapEventType(gig);
  if (eventType != MapEventType.gigConcert && eventType != MapEventType.concert && eventType != MapEventType.rehearsal) {
    return false;
  }

  DateTime? startDt;
  DateTime? endDt;

  if (gig.extraFields['startDateTime'] != null) {
    startDt = parseDateTime(gig.extraFields['startDateTime']);
  }
  if (gig.extraFields['endDateTime'] != null) {
    endDt = parseDateTime(gig.extraFields['endDateTime']);
  }

  return isMapItemActive(
    type: eventType,
    startDateTime: startDt,
    endDateTime: endDt,
    date: gig.date,
    startTime: gig.startTime,
    endTime: gig.endTime,
    timeRange: gig.formattedTimeRange,
    now: now,
  );
}

/// Evaluates whether an event pin has expired (is in the past).
///
/// Backward-compatible alias for `!isMapEventVisible(gig, now: now)`.
bool isEventExpired(SubRequest gig, {DateTime? now}) {
  return !isMapEventVisible(gig, now: now);
}

/// Evaluates whether a [SubRequest] gig or rehearsal is currently active.
///
/// Backward-compatible alias for [isMapEventCurrentlyActive].
bool isSubRequestActive(SubRequest gig, {DateTime? now}) {
  return isMapEventCurrentlyActive(gig, now: now);
}

/// Calculates the nearest future boundary (start or end) across a collection of events.
/// Returns null if no upcoming boundaries exist.
DateTime? findNearestEventBoundary(List<SubRequest> events, {DateTime? now}) {
  final current = now ?? DateTime.now();
  DateTime? nearest;

  for (final gig in events) {
    final times = _mapVisibilityTimes(gig);
    if (times.cutoff != null && !times.cutoff!.isAfter(current)) continue;
    for (final boundary in [times.start, times.cutoff]) {
      if (boundary != null &&
          boundary.isAfter(current) &&
          (nearest == null || boundary.isBefore(nearest))) {
        nearest = boundary;
      }
    }
  }

  return nearest;
}

/// Evaluates whether a [MockLiveRehearsal] broadcast is currently active.
bool isMockLiveRehearsalActive(MockLiveRehearsal rehearsal, {DateTime? now}) {
  if (!rehearsal.isLiveBroadcast) {
    return false;
  }

  if (rehearsal.startDateTime != null) {
    return isMapItemActive(
      type: MapEventType.rehearsal,
      startDateTime: rehearsal.startDateTime,
      endDateTime: rehearsal.endDateTime,
      now: now,
    );
  }

  return isMapItemActive(
    type: MapEventType.rehearsal,
    startDateTime: rehearsal.startDateTime,
    endDateTime: rehearsal.endDateTime,
    date: rehearsal.date,
    startTime: rehearsal.startTime,
    endTime: rehearsal.endTime,
    now: now,
  );
}

MapEventType _resolveMapEventType(SubRequest gig) {
  final explicitType = gig.extraFields["eventType"]?.toString().toLowerCase();
  if (explicitType == 'concert') return MapEventType.concert;
  if (explicitType == 'gig' || explicitType == 'gigconcert' || explicitType == 'gig_concert') return MapEventType.gigConcert;
  if (explicitType == 'rehearsal') return MapEventType.rehearsal;
  if (explicitType == 'jamsession' || explicitType == 'jam_session') return MapEventType.jamSession;
  if (explicitType == 'recordedmusic' || explicitType == 'recorded_music' || explicitType == 'studio') return MapEventType.recordedMusic;
  if (explicitType == 'gigpromo' || explicitType == 'gig_promo') return MapEventType.gigPromo;
  if (explicitType == 'newmember' || explicitType == 'new_member') return MapEventType.newMember;
  if (explicitType == 'subs' || explicitType == 'sub') return MapEventType.subs;
  if (explicitType == 'paid') return MapEventType.paid;

  final text = '${gig.requestType ?? ""} ${gig.role ?? ""} ${gig.eventTitle ?? ""} ${gig.description ?? ""}'.toLowerCase();

  if (text.contains('gig promo') || text.contains('promo')) return MapEventType.gigPromo;
  if (text.contains('concert') || text.contains('konsert')) return MapEventType.concert;
  if (text.contains('new member') || text.contains('ny medlem') || text.contains('audition') || text.contains('permanent') || text.contains('join the band') || text.contains('söker musiker')) {
    return MapEventType.newMember;
  }
  if (gig.isPaid && (text.contains('paid') || text.contains('betalt') || (gig.payAmount != null && gig.payAmount! > 0 && text.contains('gig')))) {
    if (!text.contains('concert') && !text.contains('rehearsal')) return MapEventType.paid;
  }
  if (text.contains('sub') || text.contains('vikarie') || (gig.requestType?.toLowerCase() == 'sub')) {
    if (!text.contains('rehearsal') && !text.contains('concert')) return MapEventType.subs;
  }
  if ((gig.rehearsalDayOfWeek != null && gig.rehearsalDayOfWeek!.isNotEmpty) ||
      gig.requestType?.toLowerCase() == 'rehearsal' ||
      text.contains('rehearsal') ||
      text.contains('repetition') ||
      text.contains('repa') ||
      text.contains('rep ')) {
    return MapEventType.rehearsal;
  }
  if (text.contains('jam') || text.contains('öppen scen') || text.contains('open mic')) return MapEventType.jamSession;
  if (text.contains('demo') || text.contains('inspelning') || text.contains('studio') || text.contains('release') || text.contains('album') || text.contains('ep') || text.contains('singel') || text.contains('single') || text.contains('recorded music')) {
    return MapEventType.recordedMusic;
  }
  return MapEventType.gigConcert;
}

/// Parses date string into year, month, day.
DateTime? _parseDateOnly(String raw) {
  try {
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) return parsed;
  } catch (_) {}

  // Try common Swedish / European format YYYY-MM-DD or DD/MM/YYYY
  final ymd = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(raw);
  if (ymd != null) {
    final y = int.tryParse(ymd.group(1)!);
    final m = int.tryParse(ymd.group(2)!);
    final d = int.tryParse(ymd.group(3)!);
    if (y != null && m != null && d != null) {
      try {
        return DateTime(y, m, d);
      } catch (_) {}
    }
  }

  return null;
}

class _TimeComponents {
  final int hour;
  final int minute;
  const _TimeComponents(this.hour, this.minute);
}

/// Parses time strings such as "18:00", "18.00", "6:00 PM", "6.00 PM", "6pm", "18:30:00" safely.
_TimeComponents? _parseTimeComponents(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  // 12-hour format with AM/PM: e.g. "6:00 PM", "6.00 PM", "6:30pm", "6pm"
  final amPmMatch = RegExp(r'^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)$', caseSensitive: false).firstMatch(trimmed);
  if (amPmMatch != null) {
    int h = int.tryParse(amPmMatch.group(1)!) ?? 0;
    final int m = int.tryParse(amPmMatch.group(2) ?? '0') ?? 0;
    final isPm = amPmMatch.group(3)!.toLowerCase() == 'pm';

    if (h == 12) {
      h = isPm ? 12 : 0;
    } else if (isPm) {
      h += 12;
    }
    if (h >= 0 && h < 24 && m >= 0 && m < 60) {
      return _TimeComponents(h, m);
    }
  }

  // 24-hour format: e.g. "18:00", "18.00", "9:30", "18:00:00"
  final standardMatch = RegExp(r'^(\d{1,2})[:.](\d{2})(?::\d{2})?$').firstMatch(trimmed);
  if (standardMatch != null) {
    final h = int.tryParse(standardMatch.group(1)!);
    final m = int.tryParse(standardMatch.group(2)!);
    if (h != null && m != null && h >= 0 && h < 24 && m >= 0 && m < 60) {
      return _TimeComponents(h, m);
    }
  }

  return null;
}

/// Parses time range like "18:00 - 21:00" or "6.00 PM 9.00 PM"
_TimeComponents? _parseStartTimeFromRange(String? timeRange) {
  if (timeRange == null || timeRange.trim().isEmpty) return null;
  final parts = timeRange.split(RegExp(r'[-–—]'));
  if (parts.isNotEmpty) {
    return _parseTimeComponents(parts.first.trim());
  }
  return null;
}

_TimeComponents? _parseEndTimeFromRange(String? timeRange) {
  if (timeRange == null || timeRange.trim().isEmpty) return null;
  final parts = timeRange.split(RegExp(r'[-–—]'));
  if (parts.length >= 2) {
    return _parseTimeComponents(parts[1].trim());
  }
  return null;
}
