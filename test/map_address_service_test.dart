import 'dart:async';
import 'package:musicians_flutter/utils/map_view_unified_feed_helper.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/services/map_address_service.dart';

void main() {
  final row = SubRequest.fromJson({
    'location': 'Askrikevägen 2, Lidingö',
    'latitude': 59.3642,
    'longitude': 18.131,
    'locationPrecision': 'city',
    'mapAddressResolved': true,
    'showOnMapView': true,
    'requestType': 'Substitute',
    'city': 'Lidingö',
  }, 'first');
  const first = LatLng(59.36, 18.14);
  const second = LatLng(59.37, 18.12);
  const exactFirst = MapAddressMatch(first);
  const exactSecond = MapAddressMatch(second);

  test('an estimated street moves the marker but stays approximate and display-only', () async {
    final session = MapAddressSession(lookup: (_) async => MapAddressMatch.fromResponse({
      'latitude': first.latitude, 'longitude': first.longitude, 'approximate': true,
    }));
    final original = row.toJson();
    await session.update([row], () {});
    final marker = processUnifiedMapItems(
      staffingAndPromoItems: [row], eventItems: [], addressPoint: session.pointFor,
    ).single;
    expect(marker.position, first);
    expect(session.hasExactPoint(row), isFalse);
    expect(row.toJson(), original);
    expect(session.pointFor(row.copyWith(location: 'Agavägen 29, Lidingö')), isNull);
    expect(session.hasExactPoint(row.copyWith(location: 'Agavägen 29, Lidingö')), isFalse);
  });

  test('legacy exact points stay exact and malformed provider results are ignored', () async {
    final point = {'latitude': 59.36, 'longitude': 18.14};
    final session = MapAddressSession(lookup: (_) async => MapAddressMatch.fromResponse(point));
    await session.update([row], () {});
    expect(session.pointFor(row), first);
    expect(session.hasExactPoint(row), isTrue);
    for (final data in [null, {}, {...point, 'approximate': 'true'},
        {...point, 'latitude': 91}, {...point, 'longitude': 'bad'}]) {
      expect(MapAddressMatch.fromResponse(data), isNull);
    }
  });

  test('two streets in one city resolve separately, shared roles only once', () async {
    final calls = <String>[];
    final other = row.copyWith(id: 'second', location: 'Gatan 3, Lidingö', requestType: 'Other');
    final session = MapAddressSession(lookup: (r) async {
      calls.add(r.location!);
      return r.location == row.location ? exactFirst : exactSecond;
    });
    final rows = [row, other, row.copyWith(id: 'drums', role: 'Drums')];
    await session.update(rows, () {});
    await session.update(rows.reversed, () {});
    expect(calls, [row.location, other.location]);
    expect(session.pointFor(row), first);
    expect(session.pointFor(other), second);
    expect(session.pointFor(row.copyWith(location: 'Changed 2, Lidingö')), isNull);
    expect(row.locationPrecision, LocationPrecision.city);
    expect(row.latitude, 59.3642);
  });

  test('manual recruitment points stay separate across instruments, revisions and automatic pins', () async {
    final member = row.copyWith(
      id: 'sax', subRequestId: 'sax', bandId: 'north', location: 'Lidingö', requestType: 'New Member',
      requestGroupId: 'same', extraFields: {'memberPinRevision': 0},
    );
    final other = member.copyWith(id: 'bass', subRequestId: 'bass');
    final automatic = member.copyWith(id: 'drums', subRequestId: 'drums',
      extraFields: {'useBandMapAddress': true});
    final updated = member.copyWith(extraFields: {'memberPinRevision': 1});
    final session = MapAddressSession(lookup: (r) async =>
        r.usesBandMapAddress ? null : r == member ? exactFirst : exactSecond);
    await session.update([member, other, automatic], () {});
    expect(session.pointFor(member), first);
    expect(session.pointFor(other), second);
    expect(session.pointFor(automatic), isNull);
    expect(session.pointFor(member.copyWith(showOnMapView:false)), isNull);
    expect(session.pointFor(updated), isNull);
    final distant = LatLngBounds(southwest: const LatLng(63, 17), northeast: const LatLng(64, 18));
    expect(MapAddressSession.nearViewport(distant, member), isTrue);
    expect(MapAddressSession.nearViewport(distant, member.copyWith(showOnMapView: false)), isFalse);
    final pins = processUnifiedMapItems(staffingAndPromoItems: [member, other, automatic],
        eventItems: [], addressPoint: session.pointFor);
    expect(pins.length, 3);
    expect(pins.singleWhere((p) => p.primaryGig == member).position, first);
    await session.update([updated], () {});
    expect(session.pointFor(updated), second);
  });

  test('same-band roles keep the official point and separate cards regardless of feed order', () async {
    final member = row.copyWith(
      id: 'sax', subRequestId: 'sax', bandId: 'north', location: 'Lidingö', requestType: 'New Member',
      requestGroupId: 'same', extraFields: {'useBandMapAddress': true},
    );
    final secondRole = member.copyWith(id: 'drums', subRequestId: 'drums');
    var calls = 0;
    final session = MapAddressSession(lookup: (item) async {
      calls++;
      return item.bandId == 'north' ? exactFirst : null;
    });
    final other = member.copyWith(id: 'other', subRequestId: 'other', bandId: 'south');
    await session.update([member, secondRole, other], () {});
    expect(calls, 2);
    expect(session.pointFor(other), isNull);
    expect(session.pointFor(member.copyWith(showOnMapView: false)), isNull);
    expect(session.pointFor(member.copyWith(extraFields: {})), isNull);
    List<UnifiedMapMarkerItem> pins(List<SubRequest> items) =>
        processUnifiedMapItems(staffingAndPromoItems: items, eventItems: [],
            addressPoint: session.pointFor);
    expect(pins([member]).single.position, first);
    for (final items in [[member, secondRole, other], [other, secondRole, member]]) {
      final all = pins(items);
      expect(all, hasLength(3));
      final stack = markersAtSelection(all, member);
      expect(stack.map((m) => m.primaryGig.id), ['drums', 'sax']);
      expect(stack.map((m) => m.position), everyElement(first));
      expect(stack.map((m) => m.originalPosition), everyElement(const LatLng(59.3642, 18.131)));
      expect(stack.every((m) => m.groupedGigs.single == m.primaryGig), isTrue);
      expect(markersAtSelection(all, secondRole), stack);
      expect(markersAtSelection(all, other).single.position, const LatLng(59.3642, 18.131));
    }
    expect(member.latitude, row.latitude);
    expect(session.pointFor(member), first);
  });

  test('city-only, new member, legacy private, exact and hidden pins never trigger lookup', () async {
    var calls = 0;
    final session = MapAddressSession(lookup: (_) async {
      calls++;
      return exactFirst;
    });
    final rows = [
      row.copyWith(requestType: 'New Member'),
      row.copyWith(locationPrecision: LocationPrecision.exact),
      row.copyWith(showOnMapView: false),
      row.copyWith(location: 'Lidingö, Sweden'),
      row.copyWith(extraFields: {}),
    ];
    await session.update(rows, () {});
    expect(calls, 0);
    await session.update([row], () {});
    expect(calls, 1);
    for (final r in rows) {
      expect(session.pointFor(r), isNull);
    }
  });

  test('private event parts resolve independently and unknown streets keep city precision', () async {
    final a = row.copyWith(extraFields: {'isEventProjection': true, 'eventSource': 'private_band'});
    final b = a.copyWith(id: 'part-b', location: 'Unknown 999, Lidingö');
    final session = MapAddressSession(lookup: (r) async => r == a ? exactFirst : null);
    await session.update([a, b], () {});
    expect(session.pointFor(a), first);
    expect(session.pointFor(b), isNull);
    expect(b.locationPrecision, LocationPrecision.city);
  });

  test('street may be visible just beyond the city centre, distant cities are skipped', () {
    final viewport = LatLngBounds(
      southwest: const LatLng(59.371, 18.160),
      northeast: const LatLng(59.374, 18.164),
    );
    expect(viewport.contains(LatLng(row.latitude!, row.longitude!)), isFalse);
    expect(MapAddressSession.nearViewport(viewport, row), isTrue);
    expect(MapAddressSession.nearViewport(viewport, row.copyWith(
      latitude: 59.3293, longitude: 18.0686,
    )), isFalse);
    expect(MapAddressSession.nearViewport(viewport, row.copyWith(
      requestType: 'New Member',
    )), isFalse);
  });

  test('Stockholm pins resolve independently after a temporary network error', () async {
    const city = LatLng(59.33, 18.06);
    const pointA = LatLng(59.33, 18.09);
    const pointB = LatLng(59.34, 18.09);
    final baner = row.copyWith(
      id: 'a', subRequestId: 'a', requestGroupId: 'group-a',
      city: 'Stockholm', location: 'Banérgatan 2, Stockholm',
      latitude: city.latitude, longitude: city.longitude,
    );
    final narva = baner.copyWith(
      id: 'b', subRequestId: 'b', requestGroupId: 'group-b',
      location: 'Narvavägen 22, Stockholm',
    );
    var failFirst = true;
    final session = MapAddressSession(lookup: (item) async {
      if (item == baner && failFirst) {
        failFirst = false;
        throw FirebaseFunctionsException(code: 'unavailable', message: 'Temporary outage');
      }
      return MapAddressMatch(item == baner ? pointA : pointB);
    });
    final rows = [baner, narva];
    Iterable<LatLng> pins() => processUnifiedMapItems(
      staffingAndPromoItems: rows, eventItems: [], addressPoint: session.pointFor,
    ).map((pin) => pin.position);
    await session.update(rows, () {});
    expect(pins(), unorderedEquals([city, pointB]));
    await session.update(rows, () {});
    expect(pins(), unorderedEquals([pointA, pointB]));
  });

  test('address lookup still stops when the server rate limit is reached', () async {
    var calls = 0;
    final session = MapAddressSession(lookup: (_) async {
      calls++;
      throw FirebaseFunctionsException(code: 'resource-exhausted', message: 'Rate limited');
    });
    final other = row.copyWith(id: 'b', location: 'Stockholmsvägen 50, Lidingö');
    await session.update([row, other], () {});
    expect(calls, 1);
  });

  test('an unavailable row does not prevent resolving another address', () async {
    final other = row.copyWith(id: 'b', location: 'Stockholmsvägen 50, Lidingö');
    final session = MapAddressSession(lookup: (r) async {
      if (r == row) {
        throw FirebaseFunctionsException(code: 'permission-denied', message: 'Unavailable');
      }
      return exactSecond;
    });
    await session.update([row, other], () {});
    expect(session.pointFor(row), isNull);
    expect(session.pointFor(other), second);
  });

  test('one timed-out lookup cannot strand an official band address at the city point', () async {
    final member = row.copyWith(
      id: 'sax', bandId: 'north', location: 'Lidingö', requestType: 'New Member',
      extraFields: {'useBandMapAddress': true},
    );
    final session = MapAddressSession(lookup: (item) async {
      if (item == row) throw TimeoutException('no response');
      return exactSecond;
    });
    await session.update([row, member], () {});
    expect(session.pointFor(row), isNull);
    expect(session.pointFor(member), second);
  });

  test('refresh rejects a stale official address even while its lookup is pending', () async {
    final pending = Completer<MapAddressMatch?>();
    final member = row.copyWith(
      id: 'bass', bandId: 'north', location: 'Lidingö', requestType: 'New Member',
      extraFields: {'useBandMapAddress': true},
    );
    var calls = 0;
    final session = MapAddressSession(lookup: (_) async => ++calls == 1 ? pending.future : exactSecond);
    final loading = session.update([member], () {});
    session.retryUnresolved();
    await session.update([member], () {});
    pending.complete(exactFirst);
    await loading;
    expect(calls, 2);
    expect(session.pointFor(member), second);
  });

  test('refresh retries an unresolved address and keeps good matches', () async {
    var count = 0;
    final session = MapAddressSession(lookup: (r) async {
      count++;
      return r == row ? exactFirst : count == 2 ? null : exactSecond;
    });
    final other = row.copyWith(id: 'b', location: 'Stockholmsvägen 50, Lidingö');
    final rows = [row, other];
    await session.update(rows, () {});
    await session.update(rows, () {});
    expect(count, 2);
    expect(session.pointFor(other), isNull);
    session.retryUnresolved();
    await session.update(rows, () {});
    expect(count, 3);
    expect(session.pointFor(row), first);
    expect(session.pointFor(other), second);
  });

  test('discard a late lookup on account change or close', () async {
    final pending = Completer<MapAddressMatch?>();
    final session = MapAddressSession(lookup: (_) => pending.future);
    final operation = session.update([row], () => fail('late update'));
    session.dispose();
    pending.complete(exactFirst);
    await operation;
    expect(session.pointFor(row), isNull);
  });
}
