import 'support/map_track_fixture.dart';
import 'support/bounded_ui_pump.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';

import 'package:musicians_flutter/main.dart' show MyApp;
import 'package:musicians_flutter/models/public_calendar_event.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/utils/event_address_map.dart';
import 'package:musicians_flutter/services/location_service.dart';
import 'package:musicians_flutter/repositories/public_event_repository.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/create_public_event_screen.dart';
import 'package:musicians_flutter/views/public_event_calendar_screen.dart';
import 'package:musicians_flutter/widgets/location_picker_field.dart';
import 'package:musicians_flutter/widgets/map_track.dart';

class SpyingFirebaseService extends FirebaseService with TrackUploadFixture {
  final List<PublicCalendarEvent> savedEvents = [];

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return UserProfile(userId: 'user_test_123', displayName: 'Alex Tester');
  }

  @override
  Future<String> savePublicCalendarEventAsync(PublicCalendarEvent event) async {
    final id = event.id.isNotEmpty ? event.id : 'firebase_evt_${savedEvents.length + 1}';
    final saved = event.copyWith(id: id, isMock: false);
    savedEvents.add(saved);
    return id;
  }

  @override
  Future<List<PublicCalendarEvent>> getPublicCalendarEventsAsync() async {
    return List.from(savedEvents);
  }

  @override
  Future<String> uploadPublicEventCoverImageAsync(dynamic image, [String? eventId]) async {
    return 'https://firebasestorage.googleapis.com/v0/b/mock/cover_uploaded.jpg';
  }
}

class MockAppStateForCreateTest extends AppState {
  final SpyingFirebaseService spyService;

  MockAppStateForCreateTest(this.spyService);

  @override
  FirebaseService get firebaseService => spyService;

  @override
  UserProfile? get currentUserProfile => UserProfile(
        userId: 'user_test_123',
        displayName: 'Alex Tester',
        email: 'alex@example.com',
      );

  @override
  String? get currentUserId => 'user_test_123';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  testWidgets('Only a server with track support enables Upload Audio', (tester) async {
    Future<void> open(Future<bool> Function() check) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: MapTrackField(
        key: UniqueKey(),
        draft: MapTrackDraft(),
        enabled: true,
        checkSupport: check,
      ))));
      await tester.pump();
    }

    await open(() async => throw StateError('Older server'));
    expect(find.text('Upload Audio'), findsNothing);
    await open(() async => false);
    expect(find.text('Upload Audio'), findsNothing);
    await open(() async => true);
    expect(find.text('Upload Audio'), findsOneWidget);
  });

  group('PublicCalendarEvent Model Tests', () {
    test('Map link treats the full address as text and excludes venue names', () {
      final uri = eventAddressMapUri(' Strandvägen 12, Stockholm ', city: 'Uppsala')!;
      expect(uri.scheme, 'https');
      expect(uri.host, 'www.google.com');
      expect(uri.path, '/maps/search/');
      expect(uri.queryParameters, {'api': '1', 'query': 'Strandvägen 12, Stockholm'});
      expect(eventAddressMapUri('Turistvägen 3', city: 'Järvsö')?.queryParameters['query'],
          'Turistvägen 3, Järvsö');
      expect(eventAddressMapUri(' ', city: 'Stockholm'), isNull);
    });

    test('Event city fallback uses an explicit locality and rejects lookalike street names', () {
      for (final (address, city) in [
        ('Torggatan 14, 827 30 Ljusdal, Sverige', ''),
        ('Torggatan 14 Ljusdal', ''),
        ('Torggatan 14', 'Ljusdal, Sweden'),
        ('Ljusdal, Sweden', ''),
      ]) {
        final pin = LocationService.resolveEventCity(address, city: city);
        expect(pin?.precision, LocationPrecision.city);
        expect(pin?.locationLabel, 'Ljusdal');
        expect(pin?.latitude, 61.8286);
      }
      expect(LocationService.resolveEventCity('Stockholmsvägen 14'), isNull);
      expect(LocationService.resolveEventCity('Torggatan 14, Okänd ort', city: 'Ljusdal'), isNull);
      expect(LocationService.resolveEventCity('Torggatan 14, Ljusdal, Norway'), isNull);
    });

    test('toJson and fromJson preserves all fields properly', () {
      final now = DateTime(2026, 10, 5, 20, 0);
      final later = DateTime(2026, 10, 5, 23, 0);

      final event = PublicCalendarEvent(
        id: 'test_id_1',
        title: 'Autumn Jazz Showcase',
        shortDescription: 'Live jazz at the café.',
        description: 'Detailed description about the musicians and setlist.',
        eventType: PublicEventType.liveGig,
        organizerName: 'Jazz Band',
        venueName: 'Café Blue',
        city: 'Stockholm',
        address: 'Storgatan 1',
        startDateTime: now,
        endDateTime: later,
        genres: ['Jazz', 'Swing'],
        priceAmount: 120.0,
        currency: 'SEK',
        isFree: false,
        status: PublicEventStatus.published,
        isMock: false,
        imageUrl: 'https://example.com/image.png',
        createdBy: 'user_test_123',
        createdAt: 1727700000000,
      );

      final json = event.toJson();
      expect(json['id'], 'test_id_1');
      expect(json['title'], 'Autumn Jazz Showcase');
      expect(json['eventType'], 'liveGig');
      expect(json['priceAmount'], 120.0);
      expect(json['isFree'], false);
      expect(json['createdBy'], 'user_test_123');

      final fromJson = PublicCalendarEvent.fromJson(json, 'test_id_1');
      expect(fromJson.id, 'test_id_1');
      expect(fromJson.title, 'Autumn Jazz Showcase');
      expect(fromJson.eventType, PublicEventType.liveGig);
      expect(fromJson.formattedPrice, '120 SEK');
      expect(fromJson.genres, ['Jazz', 'Swing']);
      expect(fromJson.createdBy, 'user_test_123');
      expect(fromJson.createdAt, 1727700000000);
    });

    test('Free event formats price label as Free', () {
      final event = PublicCalendarEvent(
        id: 'free_event_1',
        title: 'Open Jam',
        shortDescription: 'Open jam',
        description: 'Bring instruments',
        eventType: PublicEventType.openSession,
        organizerName: 'Local Jam',
        venueName: 'Studio A',
        city: 'Göteborg',
        address: '',
        startDateTime: DateTime.now(),
        endDateTime: DateTime.now().add(const Duration(hours: 2)),
        isFree: true,
      );

      expect(event.formattedPrice, 'Free');
    });
  });

  group('PublicEventRepository Tests', () {
    test('MockPublicEventRepository supports createEvent and keeps events in sorted order', () async {
      final repo = MockPublicEventRepository(referenceNow: DateTime(2026, 10, 1, 12, 0));
      final initialEvents = await repo.getUpcomingEvents();
      expect(initialEvents.length, 3);

      final newEvent = PublicCalendarEvent(
        id: '',
        title: 'Immediate Showcase',
        shortDescription: 'Tomorrow event',
        description: 'Details',
        eventType: PublicEventType.liveGig,
        organizerName: 'Band X',
        venueName: 'Club Y',
        city: 'Stockholm',
        address: 'Gatan 1',
        startDateTime: DateTime(2026, 10, 1, 18, 0), // 6 hours from ref
        endDateTime: DateTime(2026, 10, 1, 21, 0),
      );

      final createdId = await repo.createEvent(newEvent);
      expect(createdId.isNotEmpty, true);

      final updatedEvents = await repo.getUpcomingEvents();
      expect(updatedEvents.length, 4);
      // New event is earlier than mock event 1 (which is at ref + 2 days), so it should be first
      expect(updatedEvents.first.title, 'Immediate Showcase');
    });

    test('FirebasePublicEventRepository merges real and mock events', () async {
      final spyService = SpyingFirebaseService();
      final repo = FirebasePublicEventRepository(
        firebaseService: spyService,
        includeMock: true,
        referenceNow: DateTime(2026, 10, 1, 12, 0),
      );

      // Create through repository
      final newEvent = PublicCalendarEvent(
        id: '',
        title: 'Created Real Event',
        shortDescription: 'Real event description',
        description: 'Full real description',
        eventType: PublicEventType.workshopCourse,
        organizerName: 'Instructor Jane',
        venueName: 'Sound Lab',
        city: 'Malmö',
        address: 'Vägen 2',
        startDateTime: DateTime(2026, 10, 4, 14, 0),
        endDateTime: DateTime(2026, 10, 4, 18, 0),
      );

      await repo.createEvent(newEvent);
      expect(spyService.savedEvents.length, 1);

      final events = await repo.getUpcomingEvents();
      // 3 mock + 1 real
      expect(events.length, 4);
      expect(events.any((e) => e.title == 'Created Real Event'), true);
    });
  });

  group('CreatePublicEventScreen Widget Tests', () {
    testWidgets('Renders form fields and validates required inputs', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final spyService = SpyingFirebaseService();
      final appState = MockAppStateForCreateTest(spyService);
      final repo = MockPublicEventRepository();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: CreatePublicEventScreen(repository: repo),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Check title and headers
      expect(find.text('ADD TO EVENT CALENDAR'), findsOneWidget);
      expect(find.text('EVENT DETAILS'), findsOneWidget);
      expect(find.text('Event Description / Details *'), findsOneWidget);

      final publishFinder = find.text('Publish Event');
      await tester.ensureVisible(publishFinder);
      await pumpUiTransitions(tester);

      // Tap Publish with empty fields
      await tester.tap(publishFinder);
      await pumpUiTransitions(tester);

      // Should show validation error snackbar
      expect(find.text('Please fill in all required fields.'), findsOneWidget);
      expect(find.text('Enter a street address and city, or just a city.'), findsOneWidget);
    });

    for (final width in [320.0, 430.0]) {
      testWidgets('Single address field and map controls fit at $width px',
          (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ChangeNotifierProvider<AppState>(
            create: (_) => MockAppStateForCreateTest(SpyingFirebaseService()),
            child: MaterialApp(
              home: CreatePublicEventScreen(repository: EmptyPublicEventRepository()),
            ),
          ),
        );
        await pumpUiTransitions(tester);

        expect(find.byType(LocationPickerField), findsNothing);
        expect(find.text('Address *'), findsOneWidget);
        expect(find.text('City *'), findsNothing);
        expect(find.text('City (Optional)'), findsNothing);
        expect(find.text('Open in Map View'), findsNothing);
        expect(find.text('Map View Pin Location'), findsOneWidget);
        final address = find.widgetWithText(TextFormField, 'e.g. Ankdammsgatan 32, Solna');
        await tester.ensureVisible(address);
        await tester.enterText(
          address,
          'Gamla Rådstugugatan 42, Norrköping',
        );
        await pumpUiTransitions(tester);
        final toggle = find.widgetWithText(SwitchListTile, 'Show in Map View');
        await tester.ensureVisible(toggle);
        await pumpUiTransitions(tester);
        expect(tester.takeException(), isNull);
        expect(toggle.hitTestable(), findsOneWidget);
        expect(tester.getBottomLeft(toggle).dy, lessThan(tester.getTopLeft(find.text('Map View Pin Location')).dy));
        expect(find.byTooltip('About map pins'), findsOneWidget);
        expect(tester.getRect(toggle).right, lessThanOrEqualTo(width));
        expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
        expect(find.text('Approximate city pin available.'), findsOneWidget);
        expect(find.text('City (Optional)'), findsNothing);
        expect(find.text('Open in Map View'), findsOneWidget);
        await tester.tap(toggle);
        await pumpUiTransitions(tester);
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        expect(find.text('Set Map Pin'), findsNothing);
        expect(find.text('Open in Map View'), findsNothing);
        await tester.enterText(address, 'Strandvägen 12, Stockholm');
        await pumpUiTransitions(tester);
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.tap(toggle);
        await pumpUiTransitions(tester);
        expect(find.text('Set Map Pin'), findsOneWidget);
        expect(find.byType(GoogleMap), findsNothing);
      });
    }

    testWidgets('A full street address sets a pin on Publish without a venue or separate city', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const address = 'Strandvägen 12, Stockholm';
      final repo = MockPublicEventRepository();
      final service = SpyingFirebaseService();
      await tester.pumpWidget(ChangeNotifierProvider<AppState>(
        create: (_) => MockAppStateForCreateTest(service),
        child: MaterialApp(
          onGenerateRoute: MyApp.buildDiscoveryRoute,
          home: CreatePublicEventScreen(repository: repo),
        ),
      ));
      await pumpUiTransitions(tester);

      await tester.enterText(find.widgetWithText(TextFormField,
          'e.g. Stockholm Live Showcase, Jazz Jam'), 'Address-only event');
      await tester.enterText(find.widgetWithText(TextFormField,
          'e.g. Ankdammsgatan 32, Solna'), 'Strandvägen 12, Stockholm');
      await pumpUiTransitions(tester);
      expect(find.text('Open in Google Maps'), findsNothing);
      final preview = find.text('Open in Map View');
      await tester.ensureVisible(preview);
      await tester.tap(preview);
      await pumpUiTransitions(tester);
      expect(find.text('Approximate Location'), findsOneWidget);
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(map.markers.single.position, const LatLng(59.3293, 18.0686));
      expect((await repo.getUpcomingEvents()).where((e) => !e.isMock), isEmpty);
      await tester.pageBack();
      await pumpUiTransitions(tester);
      expect(find.text(address), findsOneWidget);
      expect(find.byType(LocationPickerField), findsNothing);
      final description = find.widgetWithText(TextFormField,
          'Detailed program, schedule, line-up, participant details...');
      await tester.ensureVisible(description);
      await tester.enterText(description, 'An event with a street address.');

      final publish = find.text('Publish Event');
      await tester.ensureVisible(publish);
      await pumpUiTransitions(tester);
      await tester.tap(publish);
      await pumpUiTransitions(tester);

      final saved = (await repo.getUpcomingEvents()).singleWhere((e) => e.title == 'Address-only event');
      expect(saved.address, address);
      expect(saved.venueName, isEmpty);
      expect(saved.city, 'Stockholm');
      expect(saved.addressWithCity, address);
      expect(saved.latitude, 59.3293);
      expect(saved.longitude, 18.0686);
      expect(saved.locationPrecision, 'city');
      expect(find.text('Use this pin'), findsNothing);
    });

    testWidgets('A public event can save an address pin and clear it by editing the address', (tester) async {
      tester.view.physicalSize = const Size(1000, 1700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repo = MockPublicEventRepository();
      final service = SpyingFirebaseService();
      Future<void> open([PublicCalendarEvent? event]) async {
        await tester.pumpWidget(const SizedBox.shrink());
        final navigator = GlobalKey<NavigatorState>();
        await tester.pumpWidget(ChangeNotifierProvider<AppState>(
          create: (_) => MockAppStateForCreateTest(service),
          child: MaterialApp(
            navigatorKey: navigator,
            onGenerateRoute: MyApp.buildDiscoveryRoute,
            home: const Scaffold(),
          ),
        ));
        navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => CreatePublicEventScreen(repository: repo, eventToEdit: event),
        ));
        await pumpUiTransitions(tester);
      }
      final address = find.widgetWithText(TextFormField, 'e.g. Ankdammsgatan 32, Solna');
      Future<void> tapVisible(Finder finder) async {
        // A new address can change the height of the map section.
        await pumpUiTransitions(tester);
        await tester.ensureVisible(finder);
        await pumpUiTransitions(tester);
        expect(finder.hitTestable(), findsOneWidget);
        await tester.tap(finder);
        await pumpUiTransitions(tester);
      }
      await open();
      await tester.enterText(find.widgetWithText(TextFormField,
          'e.g. Stockholm Live Showcase, Jazz Jam'), 'Public pin test');
      await tester.enterText(address, 'Strandvägen 12, Stockholm');
      await pumpUiTransitions(tester);
      await tapVisible(find.text('Set Map Pin'));
      final usePin = find.widgetWithText(FilledButton, 'Use this pin');
      expect(tester.widget<FilledButton>(usePin).onPressed, isNull);
      const position = LatLng(59.333, 18.082);
      tester.widget<GoogleMap>(find.byType(GoogleMap)).onTap!(position);
      await pumpUiTransitions(tester);
      await tapVisible(usePin);
      installTrackPicker();
      await tapVisible(find.text('Upload Audio'));
      expect(service.audioUploads, 0);
      await tapVisible(find.text('Open in Map View'));
      expect(find.text('Approximate Location'), findsNothing);
      expect(tester.widget<GoogleMap>(find.byType(GoogleMap)).markers.single.position, position);
      await tester.pageBack();
      await pumpUiTransitions(tester);
      final description = find.widgetWithText(TextFormField,
          'Detailed program, schedule, line-up, participant details...');
      await tester.ensureVisible(description);
      await tester.enterText(description, 'Public pin test.');
      service.audioFails = true;
      await tapVisible(find.text('Publish Event'));
      expect(find.textContaining('Audio upload failed.'),findsOneWidget);
      expect(find.text('demo.wav'),findsOneWidget);
      expect((await repo.getUpcomingEvents()).where((e) => !e.isMock),isEmpty);
      service.audioFails = false;
      await tapVisible(find.text('Publish Event'));
      Future<PublicCalendarEvent> readSaved() async => (await repo.getUpcomingEvents())
          .singleWhere((event) => event.title == 'Public pin test');
      final saved = await readSaved();
      expect(saved.mapTrackId, '2'.padLeft(32,'0'));
      expect(service.audioBand, isNull);
      expect(PublicCalendarEvent.fromJson(saved.toJson()).mapTrackId, saved.mapTrackId);
      expect(saved.latitude, position.latitude);
      expect(saved.longitude, position.longitude);
      await open(saved);
      expect(find.text('Change Map Pin'), findsOneWidget);
      await tester.enterText(address, '  Strandvägen 12, Stockholm  ');
      await tapVisible(find.text('Save Changes'));
      final sameAddress = await readSaved();
      expect(sameAddress.mapTrackId, saved.mapTrackId);
      expect(service.audioUploads, 2);
      expect(sameAddress.latitude, position.latitude);
      expect(sameAddress.longitude, position.longitude);
      expect(sameAddress.locationPrecision, 'exact');

      // The old two-field layout stored the street and town separately.
      final legacy = sameAddress.copyWith(
        address: 'Strandvägen 12', city: 'Stockholm', placeId: 'original',
      );
      await open(legacy);
      expect(find.text('Strandvägen 12, Stockholm'), findsOneWidget);
      expect(find.text('City (Optional)'), findsNothing);
      await tapVisible(find.text('Save Changes'));
      final unchanged = await readSaved();
      expect(unchanged.address, legacy.address);
      expect(unchanged.city, legacy.city);
      expect(unchanged.latitude, position.latitude);
      expect(unchanged.longitude, position.longitude);
      expect(unchanged.placeId, legacy.placeId);

      await open(unchanged);
      await tapVisible(find.text('Replace Audio'));
      await tapVisible(find.text('Save Changes'));
      expect((await readSaved()).mapTrackId, '3'.padLeft(32,'0'));
      await open(await readSaved());
      await tester.enterText(address, 'Stockholmsvägen 14');
      await pumpUiTransitions(tester);
      expect(find.text('Change Map Pin'), findsNothing);
      await tapVisible(find.text('Save Changes'));
      expect(find.textContaining('Set a map pin or remove'), findsOneWidget);
      await tapVisible(find.text('Remove Audio'));
      expect(find.text('Open in Map View'), findsNothing);
      await tapVisible(find.text('Save Changes'));
      final updated = await readSaved();
      expect(updated.address, 'Stockholmsvägen 14');
      expect(updated.mapTrackId, isNull);
      expect(updated.city, isEmpty);
      expect(updated.placeId, isNull);
      expect(updated.latitude, isNull);
      expect(updated.longitude, isNull);
      expect(find.textContaining('No map pin was added.'), findsOneWidget);

      await open(updated);
      await tester.enterText(address, 'Askrikevägen 2, Lidingö');
      await tapVisible(find.text('Save Changes'));
      final relocated = await readSaved();
      expect(relocated.address, 'Askrikevägen 2, Lidingö');
      expect(relocated.city, 'Lidingö');
      expect(relocated.latitude, 59.3642);
      expect(relocated.longitude, 18.1310);
      expect(relocated.locationPrecision, 'city');

      final toggle = find.widgetWithText(SwitchListTile, 'Show in Map View');
      await open(relocated);
      await tapVisible(toggle);
      await tapVisible(find.text('Save Changes'));
      final hidden = await readSaved();
      expect(hidden.latitude, isNull);
      expect(hidden.longitude, isNull);
      expect(hidden.address, relocated.address);
      expect(hidden.city, relocated.city);
      expect(hidden.locationStatus, 'unresolved');

      await open(hidden);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tapVisible(toggle);
      await tapVisible(find.text('Save Changes'));
      final restored = await readSaved();
      expect(restored.latitude, relocated.latitude);
      expect(restored.longitude, relocated.longitude);
      expect(restored.locationPrecision, 'city');
    });

    testWidgets('Fills in form and successfully creates event', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final spyService = SpyingFirebaseService();
      final appState = MockAppStateForCreateTest(spyService);
      final repo = MockPublicEventRepository();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: CreatePublicEventScreen(repository: repo),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Enter Event Title
      final titleField = find.widgetWithText(TextFormField, 'e.g. Stockholm Live Showcase, Jazz Jam');
      expect(titleField, findsOneWidget);
      await tester.enterText(titleField, 'Nordic Synth Gathering');

      // Venue
      final venueField = find.widgetWithText(TextFormField, 'e.g. Jazzbaren, Fasching');
      expect(venueField, findsOneWidget);
      await tester.enterText(venueField, 'Kulturhuset Studio 3');

      // A city alone remains valid in the combined address field.
      final addressField = find.widgetWithText(TextFormField, 'e.g. Ankdammsgatan 32, Solna');
      expect(addressField, findsOneWidget);
      await tester.enterText(addressField, 'Stockholm');

      // Description
      final descField = find.widgetWithText(TextFormField, 'Detailed program, schedule, line-up, participant details...');
      expect(descField, findsOneWidget);
      await tester.enterText(descField, 'An immersive synth meetup with guest live performers.');
      await selectBlues(tester, find.text('Select Genres & Tags'));

      // Toggle Free Admission
      final switchFinder = find.byType(Switch).last;
      await tester.ensureVisible(switchFinder);
      await pumpUiTransitions(tester);
      await tester.tap(switchFinder);
      await pumpUiTransitions(tester);

      // Tap Publish Event
      final publishFinder = find.text('Publish Event');
      await tester.ensureVisible(publishFinder);
      await pumpUiTransitions(tester);
      await tester.tap(publishFinder);
      await pumpUiTransitions(tester);

      // Verify repository has the created event
      final events = await repo.getUpcomingEvents();
      expect(events.any((e) => e.title == 'Nordic Synth Gathering'), true);
      final created = events.firstWhere((e) => e.title == 'Nordic Synth Gathering');
      expect(created.venueName, 'Kulturhuset Studio 3');
      expect(created.address, 'Stockholm');
      expect(created.city, 'Stockholm');
      expect(created.locationPrecision, 'city');
      expect(created.addressWithCity, 'Stockholm');
      expect(created.isFree, true);
      expect(created.genres, ['Blues']);
      expect(PublicCalendarEvent.fromJson(created.toJson(), created.id).genres, ['Blues']);
    });

    testWidgets('Renders the reviewed Cover Image upload and allows publication without a cover', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final spyService = SpyingFirebaseService();
      final appState = MockAppStateForCreateTest(spyService);
      final repo = MockPublicEventRepository();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: CreatePublicEventScreen(repository: repo),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Check Cover Image section title and upload prompt
      expect(find.text('COVER IMAGE & POSTER'), findsOneWidget);
      expect(find.text('Upload Cover Photo or Poster'), findsOneWidget);

      // Enter Event Details
      final titleField = find.widgetWithText(TextFormField, 'e.g. Stockholm Live Showcase, Jazz Jam');
      await tester.enterText(titleField, 'Poster Showcase');

      final venueField = find.widgetWithText(TextFormField, 'e.g. Jazzbaren, Fasching');
      await tester.enterText(venueField, 'Grand Hall');

      final address = find.widgetWithText(TextFormField, 'e.g. Ankdammsgatan 32, Solna');
      await tester.enterText(address, 'Malmö');

      final descField = find.widgetWithText(TextFormField, 'Detailed program, schedule, line-up, participant details...');
      await tester.enterText(descField, 'Show with poster.');

      expect(find.text('Or paste image link (Optional)'), findsNothing);
      expect(find.text('New cover images are reviewed before they appear publicly.'), findsOneWidget);
      await pumpUiTransitions(tester);

      // Tap Publish Event
      final publishFinder = find.text('Publish Event');
      await tester.ensureVisible(publishFinder);
      await pumpUiTransitions(tester);
      await tester.tap(publishFinder);
      await pumpUiTransitions(tester);

      final events = await repo.getUpcomingEvents();
      final created = events.firstWhere((e) => e.title == 'Poster Showcase');
      expect(created.imageUrl, isNull);
    });
  });

  group('PublicEventCalendarScreen Add Event Navigation', () {
    testWidgets('Displays Add Event button in header and FloatingActionButton', (tester) async {
      final spyService = SpyingFirebaseService();
      final appState = MockAppStateForCreateTest(spyService);
      final repo = MockPublicEventRepository();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: PublicEventCalendarScreen(repository: repo),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Expect Add Event buttons
      expect(find.text('Add Event'), findsWidgets);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    });
  });
}
