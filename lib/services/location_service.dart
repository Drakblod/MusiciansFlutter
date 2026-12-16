import 'dart:math' as math;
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

  // Curated Swedish city centroids for offline resolution
  static const Map<String, ({double lat, double lng, String name})> _swedishCities = {
    'stockholm': (lat: 59.3293, lng: 18.0686, name: 'Stockholm'),
    'göteborg': (lat: 57.7089, lng: 11.9746, name: 'Göteborg'),
    'gothenburg': (lat: 57.7089, lng: 11.9746, name: 'Göteborg'),
    'malmö': (lat: 55.6050, lng: 13.0038, name: 'Malmö'),
    'uppsala': (lat: 59.8586, lng: 17.6389, name: 'Uppsala'),
    'linköping': (lat: 58.4108, lng: 15.6214, name: 'Linköping'),
    'örebro': (lat: 59.2753, lng: 15.2134, name: 'Örebro'),
    'västerås': (lat: 59.6099, lng: 16.5448, name: 'Västerås'),
    'helsingborg': (lat: 56.0465, lng: 12.6945, name: 'Helsingborg'),
    'jönköping': (lat: 57.7826, lng: 14.1618, name: 'Jönköping'),
    'norrköping': (lat: 58.5877, lng: 16.1924, name: 'Norrköping'),
    'lund': (lat: 55.7047, lng: 13.1910, name: 'Lund'),
    'umeå': (lat: 63.8258, lng: 20.2630, name: 'Umeå'),
    'gävle': (lat: 60.6749, lng: 17.1417, name: 'Gävle'),
    'borås': (lat: 57.7210, lng: 12.9401, name: 'Borås'),
    'halmstad': (lat: 56.6745, lng: 12.8578, name: 'Halmstad'),
    'karlstad': (lat: 59.3793, lng: 13.5036, name: 'Karlstad'),
    'sundsvall': (lat: 62.3908, lng: 17.3069, name: 'Sundsvall'),
    'ljusdal': (lat: 61.8286, lng: 16.0958, name: 'Ljusdal'),
    'lidingö': (lat: 59.3642, lng: 18.1310, name: 'Lidingö'),
  };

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
  CanonicalLocation? resolveKnownCity(String label) {
    final clean = label.trim().toLowerCase();
    if (clean.isEmpty) return null;

    for (final entry in _swedishCities.entries) {
      if (clean.contains(entry.key)) {
        return CanonicalLocation.city(
          cityName: entry.value.name,
          latitude: entry.value.lat,
          longitude: entry.value.lng,
        );
      }
    }
    return null;
  }

  @override
  CanonicalLocation? findClosestKnownCity(double? lat, double? lng, {double maxDistanceKm = 40.0}) {
    if (!isValidCoordinate(lat, lng)) return null;
    CanonicalLocation? closest;
    double minDistance = double.infinity;
    for (final entry in _swedishCities.values) {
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

  static const _mapCities = {
    ...DefaultLocationResolver._swedishCities,
    'solna': (lat: 59.36, lng: 18.001, name: 'Solna'),
  };

  /// Recruitment accepts a whole city name, optionally followed by Sweden.
  /// Never infer a city from part of a street name or an unrelated country.
  static CanonicalLocation? resolveRecruitmentCity(String label) {
    final parts = eventAddressKey(label).split(',');
    if (parts.length > 2 ||
        (parts.length == 2 && !const {'sweden', 'sverige', 'se'}.contains(parts.last))) {
      return null;
    }
    final city = _mapCities[parts.first];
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
    return switch (city) {
      'stockholmstad' || 'stockholm stad' || 'stockholms stad' => 'stockholm',
      'lidingo' || 'lidingo stad' || 'lidingö stad' => 'lidingö',
      _ => city,
    };
  }

  /// Matches an explicit locality to the offline city catalogue.
  static CanonicalLocation? resolveEventCity(String address, {String city = ''}) {
    final parts = eventAddressKey(address).split(',').where((part) => part.isNotEmpty).toList();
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
          !_mapCities.containsKey(_eventCityKey(first))) {
        parts.removeAt(0);
      } else if (parts.length == 1 && explicitCity.isNotEmpty &&
          !_mapCities.containsKey(_eventCityKey(first))) {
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
    final point = _mapCities[candidates.single];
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
