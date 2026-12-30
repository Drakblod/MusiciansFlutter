import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:musicians_flutter/models/map_event_item.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/utils/map_crosshair_targeting.dart';
import 'package:musicians_flutter/views/gig_map_page.dart';

mixin MapPreviewFixture implements FirebaseService {
  @override
  Future<Set<String>> getUserAppliedSubRequestIdsAsync(String userId) async => {};

  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async => [];

  @override
  Stream<List<SubRequest>> getSubRequestFeedStream({String? targetUserId}) =>
      const Stream.empty();

  @override
  Stream<List<MapEventItem>> getMapEventFeedStream({String? targetUserId}) =>
      const Stream.empty();

  @override
  Stream<List<SubRequest>> getMapPinFeedStream() => const Stream.empty();
}

void expectMapPreview(WidgetTester tester, LatLng point, {required bool approximate}) {
  final view = find.byType(GigMapPage);
  expect(tester.state(view), isA<GigMapPageState>());
  expect(ModalRoute.of(tester.element(view))!.settings.name, '/gig-map');
  expect(find.byTooltip('Refresh Map'), findsOneWidget);
  expect(find.byTooltip('Recenter preview'), findsOneWidget);
  expect(find.text('Pin preview'), findsOneWidget);
  expect(find.text('Approximate Location'), approximate ? findsOneWidget : findsNothing);
  final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
  final pin = map.markers.singleWhere((m) => m.markerId.value == 'request-preview');
  expect(pin.position, point);
  expect(pin.consumeTapEvents, isTrue);
  expect(map.mapToolbarEnabled, isFalse);
  final camera = map.initialCameraPosition;
  expect(camera.zoom, approximate ? 11 : 16);
  expect(camera.target.longitude, point.longitude);
  // The target is under the raised crosshair, not at the screen midpoint.
  final metersPerPixel = MapCrosshairTargeting.metersPerPixel(point.latitude, camera.zoom);
  final offset = (camera.target.latitude - point.latitude) * 111139 / metersPerPixel;
  expect(offset, closeTo(GigMapPageState.crosshairYOffset, 1));
}
