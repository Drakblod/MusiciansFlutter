import 'package:intl/intl.dart';

import '../models/band_event.dart';

const bandEventVenueAddressLabel = 'Venue / Address';

String? bandEventSpecificTypeLabel(String value) {
  final type = value.trim();
  return switch (type.toLowerCase()) {
    '' || 'event' || 'gig' => null,
    _ => type,
  };
}

String? bandEventScheduleItemTitle(EventRehearsal item, String mainTitle) {
  final title = item.title.trim();
  return title.isEmpty || title == mainTitle.trim() ? null : title;
}

/// Sort a copy for display. Incomplete dates/times come last and ties keep
/// their saved order.
List<EventRehearsal> sortedBandEventSchedule(List<EventRehearsal> schedule) {
  final slots = [
    for (final (index, item) in schedule.indexed)
      (
        index: index,
        item: item,
        day: DateTime.tryParse(item.date.trim()),
        minutes: _scheduleStartMinutes(item.startTime),
      ),
  ];
  slots.sort((a, b) {
    final dayA = a.day;
    final dayB = b.day;
    if (dayA == null || dayB == null) {
      if (dayA != dayB) return dayA == null ? 1 : -1;
      return a.index.compareTo(b.index);
    }
    final dayOrder = DateTime.utc(dayA.year, dayA.month, dayA.day)
        .compareTo(DateTime.utc(dayB.year, dayB.month, dayB.day));
    if (dayOrder != 0) return dayOrder;
    final timeOrder = a.minutes.compareTo(b.minutes);
    return timeOrder == 0 ? a.index.compareTo(b.index) : timeOrder;
  });
  return slots.map((slot) => slot.item).toList();
}

int _scheduleStartMinutes(String value) {
  final time = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(value.trim());
  if (time == null) return 24 * 60;
  final hour = int.parse(time[1]!);
  final minute = int.parse(time[2]!);
  return hour < 24 && minute < 60 ? hour * 60 + minute : 24 * 60;
}

/// A missing or ambiguous saved ID cannot identify a response to write.
Set<String> bandEventRsvpScheduleIds(List<EventRehearsal> schedule) {
  final ids = <String>{};
  final duplicates = <String>{};
  for (final item in schedule) {
    if (item.id.trim().isNotEmpty && !ids.add(item.id)) duplicates.add(item.id);
  }
  return ids..removeAll(duplicates);
}

String? formatBandEventVenueAddress(String venue, String address) {
  final name = venue.trim();
  final street = address.trim();
  if (name.isEmpty) return street.isEmpty ? null : street;
  if (street.isEmpty || name.toLowerCase() == street.toLowerCase()) return name;
  return '$name · $street';
}

String formatBandEventScheduleItemDateTime(EventRehearsal item) {
  final date = DateTime.tryParse(item.date);
  final dateLabel = date == null
      ? item.date.trim()
      : DateFormat('EEEE, MMMM d, yyyy').format(date);
  final times = [
    item.startTime.trim(),
    item.endTime.trim(),
  ].where((value) => value.isNotEmpty).join(' - ');
  return [dateLabel, times].where((value) => value.isNotEmpty).join(' • ');
}

/// A parent summary can show a place only when it represents the whole event.
String? bandEventOverviewVenueAddress(BandEvent event) {
  final schedule = event.rehearsals;
  if (schedule.isEmpty) {
    return formatBandEventVenueAddress(event.venue, event.location);
  }
  final first = schedule.first;
  final venue = first.venue.trim();
  final address = first.location.trim();
  if (schedule.any(
    (item) => item.venue.trim() != venue || item.location.trim() != address,
  )) {
    return null;
  }
  return formatBandEventVenueAddress(venue, address);
}
