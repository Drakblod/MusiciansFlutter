import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/services/location_service.dart';

void main() {
  test('Event pins recognize local variants without guessing an incomplete or conflicting city', () {
    for (final (address, city) in [
      ('Askrikevägen 2, Lidingö', 'Lidingö'),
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
