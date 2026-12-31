import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:musicians_flutter/models/map_event_item.dart';
import 'package:musicians_flutter/views/gig_map_page.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/utils/sub_request_map_target.dart';
import 'package:musicians_flutter/widgets/map_pin_details_card.dart';
import 'support/existing_map_pin.dart';

class MockFirebaseServiceForMapTest extends FirebaseService {
  @override
  String? get currentUserId => 'u1';

  Completer<void>? readGate;
  Stream<List<SubRequest>>? liveRequests;
  List<SubRequest> requests = [];
  List<SubRequest> pins = [];

  @override
  Future<Set<String>> getUserAppliedSubRequestIdsAsync(String userId) async => {};

  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async {
    await readGate?.future;
    return requests;
  }

  @override
  Stream<List<SubRequest>> getSubRequestFeedStream({String? targetUserId}) =>
      liveRequests ?? (readGate == null ? Stream.value(requests) : const Stream.empty());

  @override
  Stream<List<MapEventItem>> getMapEventFeedStream({String? targetUserId}) =>
      readGate == null ? Stream.value(const []) : const Stream.empty();

  @override
  Stream<List<SubRequest>> getMapPinFeedStream() =>
      readGate == null ? Stream.value(pins) : const Stream.empty();
}

class MockAppStateForMapTest extends AppState {
  final MockFirebaseServiceForMapTest _service = MockFirebaseServiceForMapTest();

  @override
  FirebaseService get firebaseService => _service;

  @override
  UserProfile? get currentUserProfile => UserProfile(userId: 'u1', displayName: 'Test User');

  @override
  String? get currentUserId => 'u1';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  group('Map View Light Version Comprehensive Tests', () {
    testWidgets('only read-only previews request estimates, using the right draft scope', (tester) async {
      const channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
        StandardMessageCodec(),
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <Map>[];
      messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
        calls.add((message as List).single as Map);
        return [{'latitude': 59.34, 'longitude': 18.09, 'approximate': true}];
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(channel, null));
      final service = MockFirebaseServiceForMapTest();
      const address = 'Narvavägen 14, Stockholm';
      final band = await service.previewMapAddress(address, bandId: 'north');
      expect(band?.point, const LatLng(59.34, 18.09));
      expect(band?.approximate, isTrue);
      final calendar = await service.previewMapAddress(address, bandId: null);
      expect(calendar?.approximate, isTrue);
      expect(await service.previewRequestAddress('north', address), isNull);
      expect(calls.map((c) => c['functionName']), everyElement('resolveMapAddress'));
      expect(calls.map((c) => c['parameters']), [
        {'source': 'request_draft', 'bandId': 'north', 'address': address, 'allowApproximate': true},
        {'source': 'calendar_draft', 'address': address, 'allowApproximate': true},
        {'source': 'request_draft', 'bandId': 'north', 'address': address},
      ]);
    });

    testWidgets('a published street estimate opens at the address with an approximate label',
        (tester) async {
      const channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
        StandardMessageCodec(),
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      Map? call;
      messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
        call = (message as List).single as Map;
        return [{'latitude': 59.34, 'longitude': 18.09, 'approximate': true}];
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(channel, null));
      final request = SubRequest.fromJson({
        'location': 'Narvavägen 14, Stockholm', 'city': 'Stockholm',
        'latitude': 59.3293, 'longitude': 18.0686, 'locationPrecision': 'city',
        'requestType': 'Substitute', 'showOnMapView': true, 'mapAddressResolved': true,
      }, 'slot');
      await tester.pumpWidget(MaterialApp(
        home: GigMapPage(requestTarget: SubRequestMapTarget.fromRequest(request)!),
      ));
      await tester.pumpAndSettle();
      expect(call?['functionName'], 'resolveMapAddress');
      expect(call?['parameters'], {
        'source': 'request', 'id': 'slot', 'address': request.location,
        'city': 'Stockholm', 'allowApproximate': true,
      });
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(map.markers.single.position, const LatLng(59.34, 18.09));
      expect(map.initialCameraPosition.target, map.markers.single.position);
      expect(map.initialCameraPosition.zoom, greaterThan(13));
      expect(find.text('Approximate Location'), findsOneWidget);
    });

    testWidgets('Stockholm pins survive a late initial read and a late refresh cannot undo a removal',
        (tester) async {
      final state = MockAppStateForMapTest();
      final live = StreamController<List<SubRequest>>();
      addTearDown(live.close);
      final service = state._service..liveRequests = live.stream;
      final date = DateTime.now().add(const Duration(days: 3)).toIso8601String();
      SubRequest slot(String id, String address, double lat) => SubRequest(
        id: id, subRequestId: id, requestGroupId: 'group-$id',
        requestType: 'Substitute', creatorUserId: 'u1', status: 'published',
        date: date, location: address, latitude: lat, longitude: 18.09,
        showOnMapView: true, locationPrecision: LocationPrecision.exact,
      );
      final first = slot('baner', 'Banérgatan 2, Stockholm', 59.33);
      final next = slot('narva', 'Narvavägen 22, Stockholm', 59.34);
      final initial = service.readGate = Completer<void>();
      service.requests = [first];
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state, child: const MaterialApp(home: GigMapPage()),
      ));
      await tester.pump();
      Iterable<double> pins() => tester.widget<GoogleMap>(find.byType(GoogleMap))
          .markers.map((m) => m.position.latitude);
      live.add([first]);
      await tester.pump();
      await tester.pump();
      expect(pins(), [59.33]);
      live.add([next, first]);
      await tester.pump();
      await tester.pump();
      expect(pins(), unorderedEquals([59.33, 59.34]));
      initial.complete();
      await tester.pump();
      await tester.pump();
      expect(pins(), unorderedEquals([59.33, 59.34]));

      final refresh = service.readGate = Completer<void>();
      service.requests = [first, next];
      await tester.tap(find.byTooltip('Refresh Map'));
      await tester.pump();
      live.add([next]);
      await tester.pump();
      await tester.pump();
      refresh.complete();
      await tester.pump();
      await tester.pump();
      expect(pins(), [59.34]);
      live.add([]);
      await tester.pump();
      await tester.pump();
      expect(pins(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });

    testWidgets('Direct Map View renders before Firebase and keeps the map on refresh',
        (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = MockAppStateForMapTest();
      final gate = state._service.readGate = Completer<void>();
      state._service.requests = [
        SubRequest(
          id: 'late-request',
          date: DateTime.now().add(const Duration(days: 3)).toIso8601String(),
          latitude: 59.33,
          longitude: 18.06,
          showOnMapView: true,
        ),
      ];
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          initialRoute: '/gig-map',
          routes: {
            '/': (_) => const SizedBox.shrink(),
            '/gig-map': (_) => const GigMapPage(),
          },
        ),
      ));
      await tester.pump(const Duration(seconds: 5));
      final map = find.byType(GoogleMap);
      final original = tester.element(map);
      expect(tester.widget<GoogleMap>(map).markers, isEmpty);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.widget<GoogleMap>(map).markers, hasLength(1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final refresh = state._service.readGate = Completer<void>();
      await tester.tap(find.byTooltip('Refresh Map'));
      await tester.pump();
      expect(tester.element(map), same(original));
      expect(tester.widget<GoogleMap>(map).markers, hasLength(1));
      refresh.complete();
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Draft preview stays separate from a real pin at the same point and survives filters', (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = MockAppStateForMapTest();
      final location = CanonicalLocation.city(
        cityName: 'Ljusdal', latitude: 61.8286, longitude: 16.0958,
      );
      final draft = SubRequestMapTarget.forPreview(location)!;
      state._service.requests = [
        SubRequest(
          id: 'public-staff', requestType: 'Substitute', showOnMapView: true,
          latitude: draft.latitude, longitude: draft.longitude,
          date: DateTime.now().add(const Duration(days: 3)).toIso8601String(),
        ),
      ];
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(home: GigMapPage(requestTarget: draft)),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      GoogleMap map() => tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(map().markers, hasLength(2));
      map().onCameraMove!(map().initialCameraPosition);
      map().onCameraIdle!();
      await tester.pump();
      expect(find.byType(MapPinDetailsCard), findsNothing);
      await tester.tap(find.text('Music'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(map().markers.single.markerId.value, draft.id);
      await tester.tap(find.text('All'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(map().markers, hasLength(2));
      map().markers.singleWhere((m) => m.markerId.value != draft.id).onTap!();
      await tester.pump();
      expect(find.byType(MapPinDetailsCard), findsOneWidget);
      await tester.tap(find.byTooltip('Recenter preview'));
      await tester.pump();
      expect(find.byType(MapPinDetailsCard), findsNothing);
      expect(find.text('Pin preview'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });

    testWidgets('Public Map View shows only real pins, including after refresh',
        (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = MockAppStateForMapTest();
      final date = DateTime.now().add(const Duration(days: 3)).toIso8601String();
      state._service.pins = [
        SubRequest(
          id: 'demo_sthlm_1',
          date: date,
          latitude: 59.33,
          longitude: 18.06,
          extraFields: const {'isDemoStockholm': true, 'NotificationMode': 'map_pin'},
        ),
      ];
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: GigMapPage()),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      Set<Marker> markers() =>
          tester.widget<GoogleMap>(find.byType(GoogleMap)).markers;
      expect(markers(), isEmpty);
      expect(find.text('20 Sthlm Pins'), findsNothing);
      expect(find.text('Clear Sthlm Pins'), findsNothing);
      expect(find.text('LIVE AUDIO'), findsNothing);

      state._service.requests = [
        SubRequest(
          id: 'real-map-request',
          date: date,
          latitude: 59.33,
          longitude: 18.06,
          showOnMapView: true,
        ),
        SubRequest(
          id: 'list-only-request',
          date: date,
          latitude: 59.34,
          longitude: 18.07,
          showOnMapView: false,
        ),
        SubRequest(
          id: 'mock_saved',
          date: date,
          latitude: 59.35,
          longitude: 18.08,
          showOnMapView: true,
        ),
      ];
      await tester.tap(find.byTooltip('Refresh Map'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(markers(), hasLength(1));
      expect(markers().single.markerId.value, contains('real-map-request'));

      state._service.requests = [];
      await tester.tap(find.byTooltip('Refresh Map'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(markers(), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });
    test('1. SubRequest model correctly exposes audio snippet getters', () {
      final gigWithAudio = SubRequest(
        role: 'Rock Guitarist Needed',
        requestType: 'Gig',
        extraFields: {
          'audioSnippetUrl': 'audio/bandrep1.mp3',
          'audioSnippetTitle': 'Live Promo Demo',
        },
      );

      expect(gigWithAudio.hasAudioSnippet, isTrue);
      expect(gigWithAudio.audioSnippetUrl, 'audio/bandrep1.mp3');
      expect(gigWithAudio.audioSnippetTitle, 'Live Promo Demo');

      final gigWithoutAudio = SubRequest(
        role: 'Acoustic Player',
        requestType: 'Gig',
      );
      expect(gigWithoutAudio.hasAudioSnippet, isFalse);
      expect(gigWithoutAudio.audioSnippetUrl, isNull);
    });

    testWidgets('2. Map View renders All, Music, Subs/Members and This week',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForMapTest(),
          child: const MaterialApp(
            home: GigMapPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Close auto-targeted bottom card if open
      final closeBtn = find.byIcon(Icons.close);
      if (closeBtn.evaluate().isNotEmpty) {
        await tester.tap(closeBtn.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      expect(find.text('All'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Text && (w.data == 'MUSIC' || w.data == 'Music')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Text && (w.data == 'SUB & MEMBER SEARCH' || w.data == 'Subs/Members')), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Text && (w.data == 'THIS WEEK' || w.data == 'This week')), findsOneWidget);
      expect(find.text('Upload Map View Pin / Audio'), findsNothing);
    });

    testWidgets('All restores eligible pins across filters at 320 px',
        (tester) async {
      tester.view.physicalSize = const Size(320, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = MockAppStateForMapTest();
      final date = DateTime.now().add(const Duration(days: 10)).toIso8601String();
      state._service.pins = [
        SubRequest(
          id: 'gig', role: 'map_pin', requestType: 'Gig', date: date,
          latitude: 59.1, longitude: 18.06,
          extraFields: const {'NotificationMode': 'map_pin', 'eventType': 'gigConcert'},
        ),
        SubRequest(
          id: 'jam', role: 'map_pin', requestType: 'Jam Session', date: date,
          latitude: 59.2, longitude: 18.06,
          extraFields: const {'NotificationMode': 'map_pin', 'eventType': 'jamSession'},
        ),
      ];
      state._service.requests = [
        SubRequest(
          id: 'staff', requestType: 'Substitute', date: date,
          latitude: 59.3, longitude: 18.06, showOnMapView: true,
        ),
        SubRequest(
          id: 'list-only', requestType: 'Substitute', date: date,
          latitude: 59.4, longitude: 18.06, showOnMapView: false,
        ),
        SubRequest(
          id: 'expired', requestType: 'Substitute',
          date: DateTime.now().subtract(const Duration(days: 3)).toIso8601String(),
          latitude: 59.5, longitude: 18.06, showOnMapView: true,
        ),
      ];
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: GigMapPage()),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump(const Duration(milliseconds: 100));
      }

      void checkPins(List<double> latitudes, {required bool all}) {
        final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
        expect(map.markers.map((m) => m.position.latitude), unorderedEquals(latitudes));
        final chip = find.ancestor(
          of: find.text('All'),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && w.properties.selected != null,
          ),
        );
        expect(tester.widget<Semantics>(chip.first).properties.selected, all);
      }

      const visible = [59.1, 59.2, 59.3];
      checkPins(visible, all: true);
      await tap('Gigs');
      checkPins([59.2, 59.3], all: false);
      await tap('All');
      checkPins(visible, all: true);
      await tap('Music');
      checkPins([59.1, 59.2], all: false);
      await tap('Sessions');
      checkPins([59.1], all: false);
      await tap('Subs/\nMembers');
      checkPins([59.3], all: false);
      await tap('New Members');
      checkPins([], all: false);
      await tap('All');
      checkPins(visible, all: true);
      await tap('Subs/\nMembers');
      checkPins([59.3], all: false);
      await tap('This week');
      checkPins([], all: false);
      await tap('All');
      checkPins(visible, all: true);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });

    testWidgets('3. Map View keeps independent music filters and the existing staffing sub-filters',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForMapTest(),
          child: const MaterialApp(
            home: GigMapPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Close auto-targeted bottom card if open
      final closeBtn = find.byIcon(Icons.close);
      if (closeBtn.evaluate().isNotEmpty) {
        await tester.tap(closeBtn.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      bool enabled(String label) => tester.widget<Semantics>(find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.toggled != null),
      ).first).properties.toggled!;

      expect(enabled('Gigs'), isTrue);
      expect(enabled('Sessions'), isTrue);
      final musicTab = find.byWidgetPredicate((w) => w is Text && (w.data == 'MUSIC' || w.data == 'Music'));
      await tester.tap(musicTab);
      await tester.pump(const Duration(milliseconds: 300));

      for (final oldLabel in ['Gig Promo', 'Gigs / Rehearsals', 'Gig', 'Concert', 'Jam Sessions', 'Demos / Recordings']) {
        expect(find.text(oldLabel), findsNothing);
      }
      await tester.tap(find.text('Gigs'));
      await tester.pump();
      expect(enabled('Gigs'), isFalse);
      expect(enabled('Sessions'), isTrue);
      await tester.tap(find.text('Sessions'));
      await tester.pump();
      expect(enabled('Gigs'), isFalse);
      expect(enabled('Sessions'), isFalse);

      // Tap 'SUB & MEMBER SEARCH' tab
      final subTab = find.byWidgetPredicate((w) => w is Text && (w.data == 'SUB & MEMBER SEARCH' || w.data == 'Subs/Members'));
      await tester.tap(subTab);
      await tester.pump(const Duration(milliseconds: 300));

      // Verify sub-filters under Sub & Member Search appear
      expect(find.text('Substitutes'), findsOneWidget);
      expect(find.text('New Members'), findsOneWidget);
      expect(find.text('Paid Gigs'), findsWidgets);
      expect(find.text('Search Instruments'), findsOneWidget);
      expect(find.text('Gigs'), findsNothing);
      expect(find.text('Sessions'), findsNothing);

      // Tap 'Search Instruments' to open instrument picker
      await tester.tap(find.text('Search Instruments'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('SELECT ROLE / INSTRUMENT'), findsOneWidget);
      expect(find.byType(TextField), findsWidgets);
    });

    testWidgets('4. Map View keeps top controls streamlined with City Jumpers omitted',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForMapTest(),
          child: const MaterialApp(
            home: GigMapPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // City Jumpers are omitted from the top row
      expect(find.text('All Sweden'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => (w is Text && (w.data?.contains('What is Map View') ?? false)) ||
              (w is RichText && w.text.toPlainText().contains('What is Map View')) ||
              (w is IconButton && w.tooltip == 'What is Map View?'),
        ),
        findsWidgets,
      );
    });

    testWidgets('5. Map View contains Live Audio control with Turn OFF / Turn ON power toggle',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForMapTest(),
          child: const MaterialApp(
            home: GigMapPage(showDemoData: true),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Trigger selection of a mock rehearsal to display the docked Live Audio bar
      final mapFinder = find.byType(GoogleMap);
      if (mapFinder.evaluate().isNotEmpty) {
        final map = tester.widget<GoogleMap>(mapFinder);
        final rehearsalMarker = map.markers.firstWhere(
          (m) => m.markerId.value.startsWith('live_rehearsal'),
          orElse: () => map.markers.first,
        );
        rehearsalMarker.onTap?.call();
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Live Audio bar exists
      expect(find.text('LIVE AUDIO'), findsOneWidget);
      expect(find.text('Turn OFF'), findsOneWidget);

      // Tap Turn OFF
      await tester.tap(find.text('Turn OFF'));
      await tester.pump(const Duration(milliseconds: 300));

      // Audio is stopped and button displays Turn ON
      expect(find.textContaining('Turn ON'), findsOneWidget);

      // Tap Turn ON
      await tester.tap(find.textContaining('Turn ON'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Turn OFF'), findsOneWidget);
    });

    testWidgets('6. Edit Map Pin sheet opens and contains category selection and form fields',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForMapTest(),
          child: const MaterialApp(
            home: GigMapPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Close auto-targeted bottom card if open
      final closeBtn = find.byIcon(Icons.close);
      if (closeBtn.evaluate().isNotEmpty) {
        await tester.tap(closeBtn.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Open the existing pin editor
      openExistingMapPin(tester);
      await tester.pump(const Duration(milliseconds: 300));

      // Verify bottom sheet opens
      expect(find.text('Edit Map Pin'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);
      expect(find.text('Music Pin Type'), findsOneWidget);
      expect(find.byType(DropdownButton<String>), findsOneWidget);
    });

    test('7. MAP-VIEW-ROAD-LABELS-01: Both map themes show street names and preserve geometry, locality and transit', () {
      final darkRules = (jsonDecode(GigMapPage.darkMapStyle) as List).cast<Map<String, dynamic>>();
      final whiteRules = (jsonDecode(GigMapPage.whiteMapStyle) as List).cast<Map<String, dynamic>>();

      for (final rules in [darkRules, whiteRules]) {
        final roadText = rules.where((rule) {
          final feature = rule['featureType'] as String? ?? '';
          final element = rule['elementType'] as String? ?? '';
          return feature.startsWith('road') &&
              (element == 'labels' || element.startsWith('labels.text'));
        });
        expect(roadText.any((rule) =>
            rule['featureType'] == 'road' &&
            rule['elementType'] == 'labels.text' &&
            (rule['stylers'] as List).any((style) => style['visibility'] == 'on')),
            isTrue);
        for (final rule in roadText) {
          expect((rule['stylers'] as List).any((style) => style['visibility'] == 'off'),
              isFalse, reason: 'Hidden street names for ${rule['featureType']}');
        }

        // 2. Road geometry remains visible (no visibility: off on road geometry)
        final roadGeomRules = rules.where(
          (rule) => rule['featureType'] == 'road' && rule['elementType']?.toString().startsWith('geometry') == true,
        );
        expect(roadGeomRules.isNotEmpty, isTrue);
        for (final geom in roadGeomRules) {
          expect(
            (geom['stylers'] as List).any((s) => s['visibility'] == 'off'),
            isFalse,
          );
        }

        // 3. administrative.locality labels remain visible (no visibility: off)
        final localityRules = rules.where(
          (rule) => rule['featureType'] == 'administrative.locality',
        );
        expect(localityRules.isNotEmpty, isTrue);
        for (final loc in localityRules) {
          expect(
            (loc['stylers'] as List).any((s) => s['visibility'] == 'off'),
            isFalse,
          );
        }
      }

      // 4. Transit labels configured in whiteMapStyle
      final transitStationLabels = whiteRules.where(
        (rule) => rule['featureType']?.toString().startsWith('transit') == true,
      );
      expect(transitStationLabels.isNotEmpty, isTrue);
    });

    testWidgets('8. MAP-VIEW-FEEDBACK-01: Edit form cleanup, labels and single Description field',
        (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForMapTest(),
          child: const MaterialApp(
            home: GigMapPage(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Close auto-targeted bottom card if open
      final closeBtn = find.byIcon(Icons.close);
      if (closeBtn.evaluate().isNotEmpty) {
        await tester.tap(closeBtn.first);
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Edit an existing pin
      openExistingMapPin(tester);
      await tester.pump(const Duration(milliseconds: 300));

      // Verify Music Pin Type selector and no staffing options
      expect(find.text('Music Pin Type'), findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Sub & Member Search'), findsNothing);
      expect(find.widgetWithText(ChoiceChip, 'Gig Promo'), findsNothing);

      // Verify Type selector under Music contains 'Demos / Recordings' and not 'Recorded Music'
      expect(find.byType(DropdownButton<String>), findsOneWidget);
      final dropdown = tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>));
      final itemValues = dropdown.items!.map((i) => i.value).toList();
      expect(itemValues.contains('Music Promotion'), isTrue);
      expect(itemValues.contains('Jam Session'), isTrue);
      expect(itemValues.contains('Demos / Recordings'), isTrue);
      expect(itemValues.contains('Recorded Music'), isFalse);
      expect(itemValues.contains('Substitute'), isFalse);
      expect(itemValues.contains('Band Member Search'), isFalse);

      // Verify Description / Details appears exactly once as an input label
      expect(find.text('Event Description / Details'), findsOneWidget);
      expect(find.textContaining('Event Title / Role'), findsNothing);

      // Verify Map View Pin Location / Address label
      expect(
        find.byWidgetPredicate(
          (w) => w is TextField &&
              (w.decoration?.labelText?.contains('Location') == true ||
                  w.decoration?.labelText?.contains('Address') == true),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Pin Location (Street, City without postal code)'), findsNothing);

      // Verify Audio Track Info (title + info) section header and field
      expect(find.textContaining('Audio Track Info'), findsWidgets);

      expect(tester.takeException(), isNull);
    });
  });
}
