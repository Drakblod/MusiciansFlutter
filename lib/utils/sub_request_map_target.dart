import '../models/canonical_location.dart';
import '../models/sub_request.dart';
import '../services/location_service.dart';
import '../services/map_address_service.dart';

class SubRequestMapTarget {
  const SubRequestMapTarget._({
    required this.id,
    required this.request,
    required this.latitude,
    required this.longitude,
    required this.approximate,
    this.addressPreview = false,
  });

  final String id;
  final SubRequest? request;
  final double latitude;
  final double longitude;
  final bool approximate;

  // Estimated streets use the same close zoom as manual pins.
  final bool addressPreview;

  /// Pass only a display point to the map, never the draft address or band.
  static SubRequestMapTarget? forPreview(CanonicalLocation? location, {MapAddressMatch? match}) {
    if (location == null || !location.hasValidCoordinates) return null;
    return SubRequestMapTarget._(
      id: 'request-preview',
      request: null,
      latitude: match?.point.latitude ?? location.latitude!,
      longitude: match?.point.longitude ?? location.longitude!,
      approximate: match?.approximate ?? (location.precision == LocationPrecision.city),
      addressPreview: match != null,
    );
  }

  static SubRequestMapTarget? fromRequest(SubRequest request) {
    if (request.showOnMapView == false) return null;
    final requestId = request.subRequestId?.trim() ?? '';
    final id = requestId.isNotEmpty ? requestId : request.id?.trim() ?? '';
    if (id.isEmpty) return null;

    // Rounding can move a recruitment pin several km into another town.
    // Use a shared public city point for a confirmed city, never a street pin.
    final cityPoint = request.isNewMember && request.locationPrecision == LocationPrecision.city
        ? LocationService.resolveRecruitmentCity(request.location ?? request.city ?? '')
        : null;
    final location = cityPoint ?? resolveLocation(
      address: request.location,
      cityLabel: request.city,
      latitude: request.latitude,
      longitude: request.longitude,
      cityPrecision:
          request.isNewMember || request.locationPrecision == LocationPrecision.city,
      useResolvedCityPoint: !request.isNewMember && request.extraFields['mapAddressResolved'] == true,
    );
    if (location == null) return null;
    return SubRequestMapTarget._(
      id: id,
      request: request,
      latitude: location.latitude!,
      longitude: location.longitude!,
      approximate: location.precision == LocationPrecision.city,
    );
  }

  static SubRequest? forDiscovery(SubRequest request) {
    // Both the initial snapshot and realtime updates must exclude filled roles.
    if (request.isNewMember && !request.isLive) return null;
    // Older requests keep their existing map behavior.
    if (request.showOnMapView == null) {
      return request.hasValidCoordinates ? request : null;
    }
    final target = fromRequest(request);
    if (target == null) return null;
    return request.copyWith(
      latitude: target.latitude,
      longitude: target.longitude,
      locationPrecision:
          target.approximate ? LocationPrecision.city : LocationPrecision.exact,
    );
  }

  static CanonicalLocation? resolveLocation({
    String? address,
    String? cityLabel,
    double? latitude,
    double? longitude,
    bool cityPrecision = false,
    bool useResolvedCityPoint = false,
  }) {
    final text = address?.trim() ?? '';
    final city = cityLabel?.trim() ?? '';
    // Only whole city labels should coarsen saved street coordinates.
    final knownCity = LocationService.resolveRecruitmentCity(text.isEmpty ? city : text);
    final approximate = cityPrecision ||
        (text.isEmpty && city.isNotEmpty) ||
        knownCity != null;

    var lat = latitude;
    var lng = longitude;
    if (approximate && !useResolvedCityPoint) {
      if (LocationService.isValidCoordinate(lat, lng)) {
        lat = double.parse(lat!.toStringAsFixed(1));
        lng = double.parse(lng!.toStringAsFixed(1));
      } else {
        final match = knownCity ?? LocationService.resolveRecruitmentCity(city);
        lat = match?.latitude;
        lng = match?.longitude;
      }
    }

    if (!LocationService.isValidCoordinate(lat, lng)) return null;
    return CanonicalLocation(
      locationLabel: text.isEmpty ? city : text,
      latitude: lat,
      longitude: lng,
      precision: approximate ? LocationPrecision.city : LocationPrecision.exact,
      status: LocationResolutionStatus.resolved,
    );
  }
}
