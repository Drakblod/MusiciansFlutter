import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/data/swedish_cities.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/services/location_service.dart';

void main() {
  test('all offline cities agree across map, event and recruitment lookup', () {
    for (final entry in swedishCities.entries) {
      final name = entry.key;
      final point = entry.value;
      for (final city in [
        LocationService.resolveKnownCity('$name, Sweden'),
        LocationService.resolveEventCity('Testgatan 1, $name'),
        LocationService.resolveRecruitmentCity('$name, Sverige'),
      ]) {
        expect(city?.locationLabel, point.name, reason: name);
        expect(city?.precision, LocationPrecision.city);
        expect(city?.latitude, point.lat);
        expect(city?.longitude, point.lng);
      }
    }
    for (final alias in swedishAddressAliases.entries) {
      expect(LocationService.resolveEventCity('Testgatan 1, ${alias.key}')?.locationLabel,
          swedishCities[alias.value]!.name);
    }
  });

  test('Solna is a whole locality, never a guess from a street name', () {
    final pin = LocationService.resolveKnownCity('Ankdammsgatan 32, Solna');
    expect(pin?.locationLabel, 'Solna');
    expect(pin?.latitude, 59.36);
    expect(pin?.longitude, 18.001);
    expect(LocationService.findClosestKnownCity(59.36, 18.001)?.locationLabel, 'Solna');
    expect(LocationService.resolveKnownCity('Solnavägen 1, Stockholm')?.locationLabel, 'Stockholm');
    expect(LocationService.resolveKnownCity('Solnavägen 1'), isNull);
    expect(LocationService.resolveKnownCity('Ankdammsgatan 32, Solna, Norway'), isNull);
    expect(LocationService.resolveRecruitmentCity('Ankdammsgatan 32, Solna'), isNull);
  });

  test('Event pins recognize local variants without guessing an incomplete or conflicting city', () {
    for (final (address, city) in [
      ('Askrikevägen 2, Lidingö', 'Lidingö'),
      ('Askrikevägen 2 A, SE-181 28 Lidingö, Sverige', 'Lidingö'),
      ('Askrikevägen 2A, 181 28, Lidingö, Sverige', 'Lidingö'),
      ('Askrikevägen 2, Lidingö 181 28', 'Lidingö'),
      ('Askrikevägen 2A Lidingö, Sweden', 'Lidingö'),
      ('Askrikevägen 2 A 181 28 Lidingö Sverige', 'Lidingö'),
      ('Askrikevägen 2, SE 18128 Lidingö', 'Lidingö'),
      ('Askrikevägen 2 A, Lidingö', 'Lidingö'),
      ('Askrikevägen 2 A 181 28 Lidingö', 'Lidingö'),
      ('Kungsgatan 63 B, Stockholm', 'Stockholm'),
      ('Askrikevägen 2, 181 28 Lidingo, Sweden', 'Lidingö'),
      ('Askrikevägen 2, Lidingö stad', 'Lidingö'),
      ('Askrikevägen 2, Lidingo\u0308', 'Lidingö'),
      ('Strandvägen 12, Stockholm', 'Stockholm'),
      ('Kungsgatan 63, Stockholmstad', 'Stockholm'),
      ('Kungsgatan 63 Stockholms stad', 'Stockholm'),
      ('Kungsgatan 63, Stockholm stad, Sverige', 'Stockholm'),
      ('Torget 1, Solna', 'Solna'),
      ('Ankdammsgatan 32, Solna', 'Solna'),
      ('Ankdammsgatan 32, 171 43 Solna, Sverige', 'Solna'),
    ]) {
      final pin = LocationService.resolveEventCity(address);
      expect(pin?.locationLabel, city, reason: address);
      expect(pin?.precision, LocationPrecision.city);
    }
    expect(LocationService.resolveEventCity('Askrikevägen 2 A'), isNull);
    expect(LocationService.resolveEventCity('Askrikevägen 2 A, Lidingö, Stockholm'), isNull);
    expect(LocationService.resolveEventCity('Askrikevägen 2, Liding'), isNull);
    expect(LocationService.resolveEventCity('Kungsgatan 63, Stockholmstad, Norway'), isNull);
    expect(LocationService.resolveEventCity('Askrikevägen 2, Lidingö, Stockholm'), isNull);
    expect(LocationService.resolveEventCity('Kungsgatan 63', city: 'Stockholmstad')?.locationLabel,
        'Stockholm');
  });
}
