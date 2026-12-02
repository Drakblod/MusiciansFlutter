import '../models/band_event.dart';

/// Keep the schedule's display order, but use the earliest entry for the
/// compatibility fields consumed by clients that still read the parent event.
EventRehearsal? firstScheduledBandEvent(List<EventRehearsal> schedule) {
  EventRehearsal? first;
  DateTime? firstStart;
  for (final item in schedule) {
    final date = DateTime.tryParse(item.date);
    final parts = item.startTime.split(':');
    final hour = parts.length == 2 ? int.tryParse(parts[0]) : null;
    final minute = parts.length == 2 ? int.tryParse(parts[1]) : null;
    final start = date == null
        ? null
        : DateTime(date.year, date.month, date.day, hour ?? 0, minute ?? 0);
    if (first == null ||
        (start != null && (firstStart == null || start.isBefore(firstStart)))) {
      first = item;
      firstStart = start;
    }
  }
  return first;
}

/// Older events can have separately authored details on the parent. Only
/// refresh a summary on edit if it still matches the old schedule item.
EventRehearsal? bandEventScheduleSummary(
  BandEvent? original,
  EventRehearsal? firstScheduled,
) {
  if (original == null || firstScheduled == null) return firstScheduled;
  if (original.latitude != null ||
      original.longitude != null ||
      original.placeId?.isNotEmpty == true) {
    return null;
  }
  final previous = firstScheduledBandEvent(original.rehearsals);
  if (previous == null ||
      original.location != previous.location ||
      original.venue != previous.venue ||
      original.description != previous.description ||
      original.eventType != previous.type) {
    return null;
  }
  return firstScheduled;
}
