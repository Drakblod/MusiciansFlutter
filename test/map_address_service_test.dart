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

  test('two streets in one city resolve separately, shared roles only once', () async {
    final calls = <String>[];
    final other = row.copyWith(id: 'second', location: 'Gatan 3, Lidingö', requestType: 'Other');
    final session = MapAddressSession(lookup: (r) async {
      calls.add(r.location!);
      return r.location == row.location ? first : second;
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
        r.usesBandMapAddress ? null : r == member ? first : second);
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

  test('two eligible New Member pins share a band lookup and stay selectable at different zooms', () async {
    final member = row.copyWith(
      id: 'sax', subRequestId: 'sax', bandId: 'north', location: 'Lidingö', requestType: 'New Member',
      requestGroupId: 'same', extraFields: {'useBandMapAddress': true},
    );
    final secondRole = member.copyWith(id: 'drums', subRequestId: 'drums');
    var calls = 0;
    final session = MapAddressSession(lookup: (item) async {
      calls++;
      return item.bandId == 'north' ? first : null;
    });
    final other = member.copyWith(id: 'other', subRequestId: 'other', bandId: 'south');
    await session.update([member, secondRole, other], () {});
    expect(calls, 2);
    expect(session.pointFor(other), isNull);
    expect(session.pointFor(member.copyWith(showOnMapView: false)), isNull);
    expect(session.pointFor(member.copyWith(extraFields: {})), isNull);
    List<UnifiedMapMarkerItem> pins(List<SubRequest> items, double zoom) =>
        processUnifiedMapItems(staffingAndPromoItems: items, eventItems: [],
            zoom: zoom, addressPoint: session.pointFor);
    expect(pins([member], 13).single.position, first);
    final pair = pins([member, secondRole], 13);
    expect(pair.length, 2);
    expect(pair.first.position, isNot(pair.last.position));
    final spacing = (pair.first.position.longitude - pair.last.position.longitude).abs() *
        256 * (1 << 13) / 360;
    expect(spacing, closeTo(44, 0.01));
    expect(markersAtSelection(pair, member).single.primaryGig.id, 'sax');
    expect(markersAtSelection(pair, secondRole).single.primaryGig.id, 'drums');
    expect((pair.first.position.longitude + pair.last.position.longitude) / 2,
        closeTo(first.longitude, 0.000001));
    expect(pins([secondRole, member], 13).first.position, pair.first.position);
    final zoomed = pins([member, secondRole], 14);
    expect((zoomed.first.position.longitude - first.longitude).abs(),
        closeTo((pair.first.position.longitude - first.longitude).abs() / 2, 0.000001));
    expect(member.latitude, row.latitude);
    expect(session.pointFor(member), first);
  });

  test('city-only, new member, legacy private, exact and hidden pins never trigger lookup', () async {
    var calls = 0;
    final session = MapAddressSession(lookup: (_) async {
      calls++;
      return first;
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
    final session = MapAddressSession(lookup: (r) async => r == a ? first : null);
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

  test('an unavailable row does not prevent resolving another address', () async {
    final other = row.copyWith(id: 'b', location: 'Stockholmsvägen 50, Lidingö');
    final session = MapAddressSession(lookup: (r) async {
      if (r == row) {
        throw FirebaseFunctionsException(code: 'permission-denied', message: 'Unavailable');
      }
      return second;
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
      return second;
    });
    await session.update([row, member], () {});
    expect(session.pointFor(row), isNull);
    expect(session.pointFor(member), second);
  });

  test('refresh rejects a stale official address even while its lookup is pending', () async {
    final pending = Completer<LatLng?>();
    final member = row.copyWith(
      id: 'bass', bandId: 'north', location: 'Lidingö', requestType: 'New Member',
      extraFields: {'useBandMapAddress': true},
    );
    var calls = 0;
    final session = MapAddressSession(lookup: (_) async => ++calls == 1 ? pending.future : second);
    final loading = session.update([member], () {});
    session.retryUnresolved();
    await session.update([member], () {});
    pending.complete(first);
    await loading;
    expect(calls, 2);
    expect(session.pointFor(member), second);
  });

  test('refresh retries an unresolved address and keeps good matches', () async {
    var count = 0;
    final session = MapAddressSession(lookup: (r) async {
      count++;
      return r == row ? first : count == 2 ? null : second;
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
    final pending = Completer<LatLng?>();
    final session = MapAddressSession(lookup: (_) => pending.future);
    final operation = session.update([row], () => fail('late update'));
    session.dispose();
    pending.complete(first);
    await operation;
    expect(session.pointFor(row), isNull);
  });
}
