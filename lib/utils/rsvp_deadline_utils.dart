import '../models/band_event.dart';

/// Pure Dart utility for resolving RSVP deadlines and calculating remaining hours.
class RsvpDeadlineUtils {
  /// Resolves the effective RSVP deadline timestamp in epoch milliseconds.
  ///
  /// Precedence rules:
  /// 1. If [event.requireResponse] is false, returns null.
  /// 2. Explicit timelines close 20 min, 40 min or 84 h after publication.
  /// 3. If [event.reminderIntervalHours] == 0, returns null (no automatic deadline).
  /// 4. If [event.createdAt] > 0 and [event.reminderIntervalHours] > 0, calculates:
  ///    `createdAt + (reminderIntervalHours * 3600 * 1000)`.
  ///    (This takes precedence over any legacy persisted rsvpDeadline calculated from event start).
  /// 5. If publication metadata is missing/invalid, but a valid persisted
  ///    [event.rsvpDeadline] (> 0) exists, uses rsvpDeadline as compatibility fallback.
  /// 6. Otherwise returns null (never calculates from startDateTime).
  static int? calculateEffectiveRsvpDeadlineMs(BandEvent event) {
    if (!event.requireResponse) return null;

    final createdAt = event.createdAt;
    if (event.hasRsvpTimeline && createdAt > 0) {
      return createdAt + Duration(minutes: event.shortRsvpMinutes ?? 84 * 60).inMilliseconds;
    }

    final interval = event.reminderIntervalHours;
    if (interval == 0) return null;

    if (createdAt > 0 &&
        interval != null &&
        interval > 0) {
      return createdAt + (interval * 3600 * 1000);
    }

    final persistedDeadline = event.rsvpDeadline;
    if (persistedDeadline != null && persistedDeadline > 0) {
      return persistedDeadline;
    }

    return null;
  }

  static ({Duration first, Duration last})? reminderOffsets(BandEvent event) {
    if (!event.hasRsvpTimeline || !event.requireResponse || event.createdAt <= 0) {
      return null;
    }
    final minutes = event.shortRsvpMinutes;
    return minutes == null
        ? (first: const Duration(hours: 48), last: const Duration(hours: 72))
        : (first: Duration(minutes: minutes ~/ 2), last: Duration(minutes: minutes * 3 ~/ 4));
  }

  static ({String title, String body})? stagedReminderCopy(
    BandEvent event, {required int nowMs}
  ) {
    final offsets = reminderOffsets(event);
    if (offsets == null || hasRsvpDeadlinePassed(event, nowMs: nowMs)) {
      return null;
    }
    final elapsed = Duration(milliseconds: nowMs - event.createdAt);
    if (elapsed >= offsets.last) {
      return (
        title: 'EVENT REQUEST - FINAL REMINDER',
        body: 'Please be aware that if you do not respond to your event request '
            'before RSVP closes, your Bandleader (or other Event Creator) reserves '
            'the right to look for a substitute.',
      );
    }
    if (elapsed >= offsets.first) {
      return (title: 'EVENT REQUEST REMINDER', body: 'Please respond before the final reminder.');
    }
    return (title: 'EVENT REQUEST', body: 'Please respond before the first reminder.');
  }

  static bool hasRsvpDeadlinePassed(BandEvent event, {required int nowMs}) {
    final deadlineMs = calculateEffectiveRsvpDeadlineMs(event);
    return deadlineMs != null && nowMs >= deadlineMs;
  }

  /// Calculates remaining hours until the RSVP response deadline.
  ///
  /// Parameters:
  /// - [event]: the target BandEvent.
  /// - [nowMs]: optional current epoch milliseconds for deterministic testing
  ///   (defaults to system DateTime.now().millisecondsSinceEpoch).
  ///
  /// Returns:
  /// - null if no legitimate/automatic deadline can be calculated.
  /// - 0 if at or past the deadline (never returns negative numbers).
  /// - Positive integer rounded UP (ceil) to the nearest hour.
  static int? calculateRemainingRsvpHours(BandEvent event, {int? nowMs}) {
    final effectiveDeadlineMs = calculateEffectiveRsvpDeadlineMs(event);
    if (effectiveDeadlineMs == null) return null;

    final currentMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final remainingMs = effectiveDeadlineMs - currentMs;

    if (remainingMs <= 0) {
      return 0;
    }

    const msPerHour = 3600 * 1000;
    return (remainingMs / msPerHour).ceil();
  }
}
