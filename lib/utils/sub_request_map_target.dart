import '../models/canonical_location.dart';
import '../models/sub_request.dart';
import '../services/location_service.dart';

class SubRequestMapTarget {
  const SubRequestMapTarget._({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.approximate,
  });

  final String id;
  final double latitude;
  final double longitude;
  final bool approximate;

  static SubRequestMapTarget? fromRequest(SubRequest request) {
    final requestId = request.subRequestId?.trim() ?? '';
    final id = requestId.isNotEmpty ? requestId : request.id?.trim() ?? '';
    if (id.isEmpty) return null;

    final address = request.location?.trim() ?? '';
    final city = request.city?.trim() ?? '';
    final cityLabel = _withoutCountry(address.isEmpty ? city : address);
    final knownCity = _knownCity(cityLabel);
    final approximate = request.isNewMember ||
        request.locationPrecision == LocationPrecision.city ||
        (address.isEmpty && city.isNotEmpty) ||
        knownCity != null;

    var lat = request.latitude;
    var lng = request.longitude;
    if (approximate) {
      if (LocationService.isValidCoordinate(lat, lng)) {
        lat = double.parse(lat!.toStringAsFixed(1));
        lng = double.parse(lng!.toStringAsFixed(1));
      } else {
        final match = knownCity ?? _knownCity(_withoutCountry(city));
        lat = match?.latitude;
        lng = match?.longitude;
      }
    }

    if (!LocationService.isValidCoordinate(lat, lng)) return null;
    return SubRequestMapTarget._(
      id: id, latitude: lat!, longitude: lng!, approximate: approximate,
    );
  }

  static String _withoutCountry(String label) =>
      label.replaceFirst(RegExp(r',\s*(Sweden|Sverige)$', caseSensitive: false), '').trim();

  static CanonicalLocation? _knownCity(String label) {
    final match = LocationService.resolveKnownCity(label);
    final normalized = label.toLowerCase();
    if (match?.locationLabel.toLowerCase() == normalized ||
        (normalized == 'gothenburg' && match != null)) {
      return match;
    }
    return null;
  }
}
