import '../models/band.dart';
import '../models/canonical_location.dart';
import '../services/location_service.dart';
import 'event_address_map.dart';

/// Manager-only draft information. The published listing receives just the city.
class MemberBandLocation {
  const MemberBandLocation._(this.city, this.streetAddress);

  final CanonicalLocation city;
  final String? streetAddress;

  static MemberBandLocation? fromBand(Band band) {
    final address = band.address?.trim() ?? '';
    final explicit = LocationService.resolveEventCity(address);
    if (explicit != null) {
      return MemberBandLocation._(
        explicit,
        eventLocationMapUri(address) == null ? null : address,
      );
    }

    // Only complete a bare numbered street. Never replace an unrecognized
    // locality with the band's home city, or use its rehearsal location.
    if (address.isNotEmpty &&
        !RegExp(r"^[\p{L}\p{M} .'-]+\s+\d{1,5}\s?\p{L}?$", unicode: true)
            .hasMatch(address)) {
      return null;
    }
    final confirmed = band.publicLocation;
    if (confirmed == null) return null;
    final country = (confirmed.countryCode ?? confirmed.country).trim().toLowerCase();
    if (!const {'se', 'sweden', 'sverige'}.contains(country)) return null;
    final city = LocationService.resolveEventCity(confirmed.city);
    if (city == null) return null;
    return MemberBandLocation._(
      city,
      address.isEmpty ? null : '$address, ${city.locationLabel}',
    );
  }
}
