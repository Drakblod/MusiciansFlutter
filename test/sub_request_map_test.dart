import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:musicians_flutter/main.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/utils/sub_request_map_target.dart';
import 'package:musicians_flutter/widgets/show_sub_request_on_map_button.dart';

void main() {
  Future<void> openMap(WidgetTester tester, SubRequest request) async {
    await tester.pumpWidget(MaterialApp(
      onGenerateRoute: MyApp.buildDiscoveryRoute,
      home: Scaffold(body: ShowSubRequestOnMapButton(request: request)),
    ));
    await tester.tap(find.text('Show on Map'));
    await tester.pumpAndSettle();
  }

  testWidgets('a request with saved coordinates opens one pin at those coordinates', (tester) async {
    final request = SubRequest(
      id: 'list-id', subRequestId: 'request-id', location: 'Torggatan 14, Ljusdal',
      latitude: 61.8271, longitude: 16.0984,
    );
    await openMap(tester, request);
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    const point = LatLng(61.8271, 16.0984);
    expect(map.initialCameraPosition.target, point);
    expect(map.markers.single.markerId.value, 'request-id');
    expect(map.markers.single.position, point);
    expect(find.text('Approximate city location'), findsNothing);
    expect(find.text('Upload Map View Pin / Audio'), findsNothing);
  });

  testWidgets('a city-only request is centered on an approximate location', (tester) async {
    await openMap(tester, SubRequest(id: 'city', location: 'Ljusdal, Sweden'));
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    expect(find.text('Approximate city location'), findsOneWidget);
    expect(map.initialCameraPosition.target, const LatLng(61.8286, 16.0958));
    expect(map.initialCameraPosition.zoom, lessThan(13));
    expect(map.markers.single.markerId.value, 'city');
  });

  test('saved coordinates for city-precision records cannot expose the exact point', () {
    final request = SubRequest(
      id: 'city-precision', city: 'Ljusdal', locationPrecision: LocationPrecision.city,
      latitude: 61.8271, longitude: 16.0984,
    );
    final point = SubRequestMapTarget.fromRequest(request)!;
    expect(point.approximate, isTrue);
    expect([point.latitude, point.longitude], [61.8, 16.1]);
  });

  for (final address in ['Torggatan 14, Ljusdal', 'Unknown place outside the catalogue']) {
    testWidgets('an unmatched location is explained without opening the map [$address]', (tester) async {
      await openMap(tester, SubRequest(id: 'missing', location: address));
      expect(find.text('Map location unavailable'), findsOneWidget);
      expect(find.textContaining('An exact location is unavailable'), findsOneWidget);
      expect(find.byType(GoogleMap), findsNothing);
    });
  }

  test('an opted-in city produces only a city pin and an unknown street has no pin', () {
    final city = SubRequest.fromJson({
      'location': 'Ljusdal, Sweden', 'showOnMapView': true,
    }, 'city');
    final marker = SubRequestMapTarget.forDiscovery(city)!;
    expect(marker.locationPrecision, LocationPrecision.city);
    expect([marker.latitude, marker.longitude], [61.8286, 16.0958]);
    final street = SubRequest.fromJson({
      'location': 'Torggatan 14, Ljusdal', 'showOnMapView': true,
    }, 'street');
    expect(SubRequestMapTarget.forDiscovery(street), isNull);
    expect(street.isLive, isTrue);
  });

  testWidgets('explicit opt-out removes the pin and detail action after reload', (tester) async {
    final original = SubRequest(
      id: 'existing', location: 'Torggatan 14, Ljusdal',
      latitude: 61.8271, longitude: 16.0984,
    );
    expect(SubRequestMapTarget.forDiscovery(original), same(original));
    final saved = SubRequest.fromJson(
      original.copyWith(showOnMapView: false).toJson(), 'existing');
    expect(saved.showOnMapView, isFalse);
    expect(saved.isLive, isTrue);
    expect(SubRequestMapTarget.forDiscovery(saved), isNull);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ShowSubRequestOnMapButton(request: saved)),
    ));
    expect(find.text('Show on Map'), findsNothing);
    final enabled = SubRequest.fromJson(
      saved.copyWith(showOnMapView: true).toJson(), 'existing');
    expect(SubRequestMapTarget.forDiscovery(enabled)?.latitude, 61.8271);
  });
}
