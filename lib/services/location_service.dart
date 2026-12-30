import 'dart:math' as math;
import '../data/swedish_cities.dart';
import '../models/canonical_location.dart';

/// Clean interface abstraction for coordinate validation and location resolution.
/// Eliminates mutable production test callbacks and enforces dependency injection.
abstract class LocationResolver {
  /// Validates whether given coordinates represent a genuine, finite geographic position,
  /// strictly rejecting null island (0.0, 0.0) and out-of-bounds values.
  bool isValidCoordinate(double? lat, double? lng);

  /// Obscures exact residential coordinates to city-level approximate coordinates (~1.1 km area)
  /// to protect privacy for New Member recruitment.
  CanonicalLocation toCityLevelLocation(CanonicalLocation location);

  /// Resolves a known city to its approximate centroid coordinates offline.
  CanonicalLocation? resolveKnownCity(String label);

  /// Finds the closest known Swedish city within [maxDistanceKm], or null if none within range.
  CanonicalLocation? findClosestKnownCity(double? lat, double? lng, {double maxDistanceKm = 40.0});
}

/// Default offline location resolver.
/// Does not call external autocomplete endpoints.
class DefaultLocationResolver implements LocationResolver {
  const DefaultLocationResolver();

  @override
  bool isValidCoordinate(double? lat, double? lng) {
    if (lat == null || lng == null) return false;
    if (!lat.isFinite || !lng.isFinite) return false;
    if (lat < -90.0 || lat > 90.0) return false;
    if (lng < -180.0 || lng > 180.0) return false;
    if (lat == 0.0 && lng == 0.0) return false;
    return true;
  }

  @override
  CanonicalLocation toCityLevelLocation(CanonicalLocation location) {
    // 1. Prefer known Swedish city centroid if label matches
    final known = resolveKnownCity(location.locationLabel);
    if (known != null) {
      return known;
    }

    if (location.latitude == null || location.longitude == null) {
      final cityLabel = LocationService.extractCityLabel(location.locationLabel);
      return location.copyWith(
        precision: LocationPrecision.city,
        locationLabel: cityLabel.isNotEmpty ? cityLabel : location.locationLabel,
      );
    }

    // Coarsen to 1 decimal place (~11 km lat, ~6 km lng uncertainty) to guarantee residential privacy
    final approxLat = double.parse(location.latitude!.toStringAsFixed(1));
    final approxLng = double.parse(location.longitude!.toStringAsFixed(1));
    final cityLabel = LocationService.extractCityLabel(location.locationLabel);

    return CanonicalLocation.city(
      cityName: cityLabel.isNotEmpty ? cityLabel : (location.locationLabel.isNotEmpty ? location.locationLabel : 'Stockholm'),
      latitude: approxLat,
      longitude: approxLng,
      placeId: null, // exact placeId stripped
    );
  }

  @override
  CanonicalLocation? resolveKnownCity(String label) =>
      LocationService.resolveEventCity(label);

  @override
  CanonicalLocation? findClosestKnownCity(double? lat, double? lng, {double maxDistanceKm = 40.0}) {
    if (!isValidCoordinate(lat, lng)) return null;
    CanonicalLocation? closest;
    double minDistance = double.infinity;
    for (final entry in swedishCities.values) {
      final dLat = (entry.lat - lat!) * 111.0;
      final dLng = (entry.lng - lng!) * 111.0 * math.cos(lat * math.pi / 180.0);
      final distKm = math.sqrt(dLat * dLat + dLng * dLng);
      if (distKm < minDistance && distKm <= maxDistanceKm) {
        minDistance = distKm;
        closest = CanonicalLocation.city(
          cityName: entry.name,
          latitude: entry.lat,
          longitude: entry.lng,
        );
      }
    }
    return closest;
  }
}

/// Centralized service for address lookup and coordinate validation.
/// Delegated to an injected [LocationResolver] without test hooks or external autocomplete.
class LocationService {
  static const LocationResolver defaultResolver = DefaultLocationResolver();

  /// Validates whether given coordinates represent a genuine, finite geographic position,
  /// strictly rejecting null island (0.0, 0.0) and out-of-bounds values.
  static bool isValidCoordinate(double? lat, double? lng, {LocationResolver? resolver}) {
    return (resolver ?? defaultResolver).isValidCoordinate(lat, lng);
  }

  /// Obscures exact coordinates to city-level approximate coordinates for New Member recruitment.
  static CanonicalLocation toCityLevelLocation(CanonicalLocation location, {LocationResolver? resolver}) {
    return (resolver ?? defaultResolver).toCityLevelLocation(location);
  }

  /// Resolves a known city centroid offline.
  static CanonicalLocation? resolveKnownCity(String label, {LocationResolver? resolver}) {
    return (resolver ?? defaultResolver).resolveKnownCity(label);
  }

  /// Finds the closest known city within [maxDistanceKm], or null if none within range.
  static CanonicalLocation? findClosestKnownCity(double? lat, double? lng, {double maxDistanceKm = 40.0, LocationResolver? resolver}) {
    return (resolver ?? defaultResolver).findClosestKnownCity(lat, lng, maxDistanceKm: maxDistanceKm);
  }

  /// Recruitment accepts a whole city name, optionally followed by Sweden.
  /// Never infer a city from part of a street name or an unrelated country.
  static CanonicalLocation? resolveRecruitmentCity(String label) {
    final parts = eventAddressKey(label).split(',');
    if (parts.length > 2 ||
        (parts.length == 2 && !const {'sweden', 'sverige', 'se'}.contains(parts.last))) {
      return null;
    }
    final city = swedishCities[parts.first];
    if (city == null) return null;
    return CanonicalLocation.city(
      cityName: city.name,
      latitude: city.lat,
      longitude: city.lng,
    );
  }

  static String eventAddressKey(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\s*,\s*'), ',');

  // Match whole locality names only. Keep the entered street label intact.
  static String _eventCityKey(String value) {
    final city = value.replaceFirst(RegExp(r'^\d{3}\s?\d{2}(?:\s+|$)'), '')
        .replaceAll('o\u0308', 'ö');
    return swedishAddressAliases[city] ?? city;
  }

  // Lookup only. Keep the original label and the saved-pin equality key intact.
  // Mirror addressLookupText in firebase_functions/swedish_cities.js.
  static String _addressLookupText(String value) => eventAddressKey(value)
      .replaceAllMapped(RegExp(r'(^|[ ,])se[- ](?=\d{3} ?\d{2}(?:[ ,]|$))'),
          (match) => match[1]!)
      .replaceFirstMapped(RegExp(r' (sweden|sverige)$'), (match) => ',${match[1]}')
      .replaceFirstMapped(
        RegExp(r',([\p{L}\p{M} .-]+) (\d{3} ?\d{2})(?=,|$)', unicode: true),
        (match) => ',${match[2]} ${match[1]}',
      );

  /// Matches an explicit locality to the offline city catalogue.
  static CanonicalLocation? resolveEventCity(String address, {String city = ''}) {
    final parts = _addressLookupText(address).split(',').where((part) => part.isNotEmpty).toList();
    final explicitCity = eventAddressKey(city).split(',').where((part) => part.isNotEmpty).toList();
    const countries = {'sweden', 'sverige', 'se'};
    final postcode = RegExp(r'^\d{3}\s?\d{2}(?:\s+|$)');
    if (parts.isNotEmpty) {
      final first = parts.first;
      final streetNumber = RegExp(
        // A house suffix may be separated by a space (e.g. 2 A).
        r'\s+\d{1,5}(?:\s?\p{L}(?=\s|$))?(?:\s+((?:\d{3}\s?\d{2}\s+)?\p{L}.*))?$',
        unicode: true,
      ).firstMatch(first);
      if (streetNumber != null && !postcode.hasMatch(first)) {
        parts.removeAt(0);
        if (streetNumber.group(1) case final String locality) {
          parts.insert(0, locality);
        }
      } else if (parts.length > 1 && !countries.contains(parts[1]) &&
          !swedishCities.containsKey(_eventCityKey(first))) {
        parts.removeAt(0);
      } else if (parts.length == 1 && explicitCity.isNotEmpty &&
          !swedishCities.containsKey(_eventCityKey(first))) {
        parts.clear();
      }
    }

    final addressLocalities = parts
        .map(_eventCityKey)
        .where((part) => part.isNotEmpty && !countries.contains(part))
        .toSet();
    final candidates = addressLocalities.isEmpty
        ? explicitCity.map(_eventCityKey).where((part) => !countries.contains(part)).toSet()
        : addressLocalities;
    if (candidates.length != 1) return null;
    final point = swedishCities[candidates.single];
    return point == null
        ? null
        : CanonicalLocation.city(
            cityName: point.name,
            latitude: point.lat,
            longitude: point.lng,
          );
  }

  /// Extracts the city label from a full address string by stripping street numbers and street names.
  static String extractCityLabel(String rawLocation) {
    final str = rawLocation.trim();
    if (str.isEmpty) return '';

    if (str.contains(',')) {
      final parts = str.split(',').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
      for (int i = parts.length - 1; i >= 0; i--) {
        final part = parts[i];
        if ((part.toLowerCase() == 'sweden' || part.toLowerCase() == 'sverige') && i > 0) {
          continue;
        }
        final cleaned = part.replaceAll(RegExp(r'^\d{3}\s?\d{2}\s+'), '').trim();
        if (cleaned.isNotEmpty && !RegExp(r'^\d+$').hasMatch(cleaned)) {
          return cleaned;
        }
      }
      return parts.last;
    }

    final noHouseNum = str.replaceAll(RegExp(r'^[A-Za-zåäöÅÄÖ\s\.\-]+\s+\d+[A-Za-z]?\s+'), '').trim();
    if (noHouseNum.isNotEmpty && !RegExp(r'^\d+$').hasMatch(noHouseNum)) {
      return noHouseNum;
    }

    return str;
  }
}
