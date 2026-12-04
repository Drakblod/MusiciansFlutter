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
