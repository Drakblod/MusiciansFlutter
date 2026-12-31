import 'support/map_track_fixture.dart';
import 'support/map_preview_fixture.dart';
import 'dart:async';
import 'package:musicians_flutter/services/map_address_service.dart';
import 'support/bounded_ui_pump.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';

import 'package:musicians_flutter/utils/description_labels.dart';
import 'package:musicians_flutter/main.dart' show MyApp;
import 'package:musicians_flutter/theme/app_theme.dart';
import 'package:musicians_flutter/services/route_observer.dart';
import 'package:musicians_flutter/views/gig_map_page.dart';
import 'package:musicians_flutter/models/map_event_item.dart';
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

class SpyingFirebaseService extends FirebaseService with TrackUploadFixture, MapPreviewFixture {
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

class _CalendarMapService extends SpyingFirebaseService {
  final feed = StreamController<List<MapEventItem>>.broadcast();

  @override
  Stream<List<MapEventItem>> getMapEventFeedStream({String? targetUserId}) => feed.stream;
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

  testWidgets('A blank track name uses the fallback and sends trimmed notes', (tester) async {
    installTrackPicker().name = 'Private studio take.wav';
    final draft = MapTrackDraft();
    final service = SpyingFirebaseService();
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: SingleChildScrollView(child: MapTrackField(
        draft: draft,
        enabled: true,
        checkSupport: () async => true,
      )),
    )));
    await tester.pump();
    await tester.tap(find.text('Upload Audio'));
    await tester.pump();
    expect(find.text('4 B'), findsOneWidget);
    expect(find.text('Private studio take'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Track Name (Optional)'), '   ');
    await tester.enterText(find.widgetWithText(TextFormField, 'Track Info (Optional)'), '  Piano & bass  ');
    expect(service.audioUploads, 0);
    await draft.upload(service);
    expect(service.audioTitle, 'Audio Track');
    expect(service.audioInfo, 'Piano & bass');
    await draft.upload(service);
    expect(service.audioUploads, 1);
  });

  testWidgets('Only a successful replacement resets the selected track and its edits', (tester) async {
    final picker = installTrackPicker()..name = 'Snö.03.mp3';
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 260,
          child: MapTrackField(
            draft: MapTrackDraft(),
            enabled: true,
            checkSupport: () async => true,
          ),
        ),
      ),
    ));
    await tester.pump();
    Future<void> tap(String action) async {
      await tester.tap(find.text(action));
      await tester.pump();
    }

    await tap('Upload Audio');
    final title = find.widgetWithText(TextFormField, 'Track Name (Optional)');
    final info = find.widgetWithText(TextFormField, 'Track Info (Optional)');
    expect(find.descendant(of: title, matching: find.text('Snö.03')), findsOneWidget);
    expect(find.text('Audio selected · MP3'), findsOneWidget);
    await tester.enterText(title, 'My title');
    await tester.enterText(info, 'First recording');
    picker.cancel = true;
    await tap('Replace Audio');
    expect(find.text('My title'), findsOneWidget);
    expect(find.text('First recording'), findsOneWidget);

    picker.cancel = false;
    picker.name = 'notes.txt';
    await tap('Replace Audio');
    expect(find.text('Choose a valid audio file up to 10 MB.'), findsOneWidget);
    expect(find.text('My title'), findsOneWidget);
    expect(find.text('First recording'), findsOneWidget);

    // Keep multi-code-unit characters whole near the title length limit.
    final prefix = 'a' * 119;
    picker.name = '${prefix}🎵.M4A';
    await tap('Replace Audio');
    expect(find.descendant(of: title, matching: find.text(prefix)), findsOneWidget);
    expect(find.text('Audio selected · M4A'), findsOneWidget);
    expect(find.text('First recording'), findsNothing);
    expect(find.text('Choose a valid audio file up to 10 MB.'), findsNothing);
    await tap('Remove Audio');
    expect(find.text('Upload Audio'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Replace Audio'), findsNothing);
    expect(find.text('Remove Audio'), findsNothing);
    expect(tester.takeException(), isNull);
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
    testWidgets('Event Title quotes follow the text at 320px and stay out of the value', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ChangeNotifierProvider<AppState>(
        create: (_) => MockAppStateForCreateTest(SpyingFirebaseService()),
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: CreatePublicEventScreen(repository: EmptyPublicEventRepository()),
        ),
      ));
      await pumpUiTransitions(tester);
      final field = find.widgetWithText(TextFormField, 'e.g. Stockholm Live Showcase, Jazz Jam');
      final controller = tester.widget<TextFormField>(field).controller!;
      expect(find.text('Event Title *'), findsOneWidget);
      for (final title in ['', '   ', 'Gig', 'A very long event title for a jazz concert in Stockholm', 'Jazz på ön']) {
        await tester.enterText(field, title);
        await pumpUiTransitions(tester);
        expect(controller.text, title);
        expect(controller.selection.extentOffset, title.length);
        if (title.trim().isEmpty) {
          expect(find.text('“'), findsNothing);
          expect(find.text('”'), findsNothing);
          continue;
        }
        expect(find.text('“'), findsOneWidget);
        expect(find.text('”'), findsOneWidget);
        expect(tester.getTopRight(find.text('”')).dx, lessThanOrEqualTo(tester.getTopRight(field).dx));
        if (title.length < 15) {
          final editable = tester.state<EditableTextState>(
            find.descendant(of: field, matching: find.byType(EditableText)),
          ).renderEditable;
          final boxes = editable.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: title.length));
          final start = editable.localToGlobal(boxes.first.toRect().topLeft).dx;
          final end = editable.localToGlobal(boxes.last.toRect().topRight).dx;
          expect(start - tester.getTopRight(find.text('“')).dx, inInclusiveRange(-0.1, 1.0));
          expect(tester.getTopLeft(find.text('”')).dx - end, inInclusiveRange(-0.1, 3.0));
        }
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpUiTransitions(tester);
      expect(find.text('“'), findsOneWidget);
      expect(find.text('”'), findsOneWidget);
      await tester.enterText(field, '');
      await pumpUiTransitions(tester);
      expect(find.text('“'), findsNothing);
      expect(find.text('”'), findsNothing);
      expect(tester.takeException(), isNull);
    });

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
        final address = find.widgetWithText(TextFormField, mapAddressHint);
        expect(tester.renderObject<RenderParagraph>(find.text(mapAddressHint)).didExceedMaxLines, isFalse);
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
        expect(find.text('Approximate city pin available.'), findsNothing);
        final help = find.text('If the exact address is unavailable use “Set Map View Pin” as backup.');
        expect(help, findsOneWidget);
        final bottom = tester.getBottomLeft(find.text('Map View Pin Location')).dy;
        expect(tester.getTopLeft(help).dy - bottom, closeTo(4, 0.1));
        expect(find.text('City (Optional)'), findsNothing);
        expect(find.text('Open in Map View'), findsOneWidget);
        await tester.tap(toggle);
        await pumpUiTransitions(tester);
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        expect(find.text('Set Map View Pin'), findsNothing);
        expect(find.text('Open in Map View'), findsNothing);
        await tester.enterText(address, 'Strandvägen 12, Stockholm');
        await pumpUiTransitions(tester);
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        await tester.tap(toggle);
        await pumpUiTransitions(tester);
        expect(find.text('Set Map View Pin'), findsOneWidget);
        expect(find.byType(GoogleMap), findsNothing);
        final info = find.byTooltip('About map pins');
        await tester.ensureVisible(info);
        await pumpUiTransitions(tester);
        await tester.tap(info);
        await pumpUiTransitions(tester);
        expect(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('If the exact address is unavailable use “Set Map View Pin” as backup.'),
        ), findsOneWidget);
        expect(find.textContaining('Use Upload Audio'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await pumpUiTransitions(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('A retained map shows All after publishing, but preserves filters on cancel', (tester) async {
      final service = _CalendarMapService();
      addTearDown(service.feed.close);
      final repo = MockPublicEventRepository();
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(ChangeNotifierProvider<AppState>(
        create: (_) => MockAppStateForCreateTest(service),
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [appRouteObserver],
          onGenerateRoute: MyApp.buildDiscoveryRoute,
          home: const GigMapPage(),
        ),
      ));
      await pumpUiTransitions(tester);
      Future<void> tap(String text) async {
        final finder = find.text(text);
        await tester.ensureVisible(finder);
        await pumpUiTransitions(tester);
        await tester.tap(finder);
        await pumpUiTransitions(tester);
      }
      Future<void> create() async {
        unawaited(navigator.currentState!.push(MaterialPageRoute<bool>(
          builder: (_) => CreatePublicEventScreen(repository: repo),
        )));
        await pumpUiTransitions(tester);
      }

      expect(allMapFiltersSelected(tester), isTrue);
      await tap('Gigs');
      await tap('Subs/Members');
      await tap('New Members');
      await create();
      navigator.currentState!.pop();
      await pumpUiTransitions(tester);
      expect(allMapFiltersSelected(tester), isFalse);
      expect(find.text('New Members'), findsOneWidget);

      await create();
      await tester.enterText(find.widgetWithText(TextFormField,
          'e.g. Stockholm Live Showcase, Jazz Jam'), 'All map test');
      await tester.enterText(find.widgetWithText(TextFormField, mapAddressHint), 'Lidingö');
      await tester.enterText(find.widgetWithText(TextFormField,
          'Detailed program, schedule, line-up, participant details...'), 'Map test');
      await pumpUiTransitions(tester);
      await tap('Open in Map View');
      expect(allMapFiltersSelected(tester), isTrue);
      await tap('Music');
      expect(allMapFiltersSelected(tester), isFalse);
      await tester.pageBack();
      await pumpUiTransitions(tester);
      await tap('Publish Event');
      expect(find.byType(CreatePublicEventScreen), findsNothing);
      final saved = (await repo.getUpcomingEvents()).singleWhere((e) => e.title == 'All map test');
      expect(allMapFiltersSelected(tester), isTrue);
      service.feed.add([MapEventItem(
        mapItemId: 'event:public:${saved.id}', eventId: saved.id,
        source: 'public_calendar', title: saved.title, eventType: 'Gig',
        startDateTime: saved.startDateTime.toIso8601String(),
        endDateTime: saved.endDateTime.toIso8601String(),
        latitude: saved.latitude, longitude: saved.longitude,
      )]);
      await pumpUiTransitions(tester);
      GoogleMap map() => tester.widget<GoogleMap>(find.byType(GoogleMap));
      expect(map().markers.single.position, const LatLng(59.3642, 18.131));
      await tap('Gigs');
      expect(map().markers, isEmpty);
      expect(allMapFiltersSelected(tester), isFalse);
      await create();
      navigator.currentState!.pop();
      await pumpUiTransitions(tester);
      expect(allMapFiltersSelected(tester), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Calendar ignores duplicate taps and a result for a replaced address', (tester) async {
      final service = SpyingFirebaseService();
      final pending = Completer<MapAddressMatch?>();
      service.draftResponse = () => pending.future;
      await tester.pumpWidget(ChangeNotifierProvider<AppState>(
        create: (_) => MockAppStateForCreateTest(service),
        child: MaterialApp(
          onGenerateRoute: MyApp.buildDiscoveryRoute,
          home: CreatePublicEventScreen(repository: MockPublicEventRepository()),
        ),
      ));
      await pumpUiTransitions(tester);
      final field = find.widgetWithText(TextFormField, mapAddressHint);
      final button = find.text('Open in Map View');
      await tester.enterText(field, 'Agavägen 29, Lidingö');
      await pumpUiTransitions(tester);
      await tester.ensureVisible(button);
      await pumpUiTransitions(tester);
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button);
      expect(service.draftLookups, hasLength(1));
      await tester.enterText(field, 'Kungsgatan 63, Stockholm');
      await tester.pump();
      pending.complete(const MapAddressMatch(LatLng(59.36, 18.14)));
      await pumpUiTransitions(tester);
      expect(find.byType(GoogleMap), findsNothing);
      service.draftResponse = () async => null;
      await tester.ensureVisible(button);
      await pumpUiTransitions(tester);
      await tester.tap(button);
      await pumpUiTransitions(tester);
      expect(service.draftLookups.last.address, 'Kungsgatan 63, Stockholm');
      expectMapPreview(tester, const LatLng(59.3293, 18.0686), approximate: true);
    });

    testWidgets('A full street address sets a pin on Publish without a venue or separate city', (tester) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const address = 'Strandvägen 12, SE-114 56 Stockholm Sverige';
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
          mapAddressHint), address);
      await pumpUiTransitions(tester);
      expect(find.text('Open in Google Maps'), findsNothing);
      final preview = find.text('Open in Map View');
      final upload = find.text('Upload Audio');
      installTrackPicker();
      await tester.ensureVisible(upload);
      await pumpUiTransitions(tester);
      expect(tester.getTopLeft(find.text('Set Map View Pin')).dy, lessThan(tester.getTopLeft(upload).dy));
      expect(tester.getTopLeft(upload).dy, lessThan(tester.getTopLeft(preview).dy));
      await tester.tap(upload);
      await pumpUiTransitions(tester);
      expect(service.audioUploads, 0);
      await tester.ensureVisible(preview);
      await pumpUiTransitions(tester);
      expect(service.draftLookups, isEmpty);
      const street = LatLng(59.33, 18.085);
      service.draftResponse = () async => const MapAddressMatch(street);
      await tester.tap(preview);
      await pumpUiTransitions(tester);
      expect(service.draftLookups, [(address: address, bandId: null)]);
      expectMapPreview(tester, street, approximate: false, street: true);
      expect(service.audioUploads, 0);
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
      expect(service.audioUploads, 1);
      expect(saved.mapTrackId, isNotNull);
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
      final address = find.widgetWithText(TextFormField, mapAddressHint);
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
      await tapVisible(find.text('Set Map View Pin'));
      expect(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Set Map View Pin'),
      ), findsOneWidget);
      final usePin = find.widgetWithText(FilledButton, 'Use this pin');
      expect(tester.widget<FilledButton>(usePin).onPressed, isNull);
      const position = LatLng(59.333, 18.082);
      tester.widget<GoogleMap>(find.byType(GoogleMap)).onTap!(position);
      await pumpUiTransitions(tester);
      await tapVisible(usePin);
      expect(find.text('Change Map View Pin'), findsOneWidget);
      expect(find.text('Map View will use the selected pin for this address.'), findsOneWidget);
      final picker = installTrackPicker();
      await tapVisible(find.text('Upload Audio'));
      expect(service.audioUploads, 0);
      await tapVisible(find.text('Open in Map View'));
      expectMapPreview(tester, position, approximate: false);
      expect(service.draftLookups, isEmpty);
      await tester.pageBack();
      await pumpUiTransitions(tester);
      final description = find.widgetWithText(TextFormField,
          'Detailed program, schedule, line-up, participant details...');
      await tester.ensureVisible(description);
      await tester.enterText(description, 'Public pin test.');
      service.audioFails = true;
      await tapVisible(find.text('Publish Event'));
      expect(find.textContaining('Audio upload failed.'),findsOneWidget);
      final title = find.widgetWithText(TextFormField, 'Track Name (Optional)');
      expect(find.descendant(of: title, matching: find.text('demo')), findsOneWidget);
      expect(find.text('demo.wav'), findsNothing);
      expect((await repo.getUpcomingEvents()).where((e) => !e.isMock),isEmpty);
      service.audioFails = false;
      await tapVisible(find.text('Publish Event'));
      Future<PublicCalendarEvent> readSaved() async => (await repo.getUpcomingEvents())
          .singleWhere((event) => event.title == 'Public pin test');
      final saved = await readSaved();
      expect(saved.mapTrackId, '2'.padLeft(32,'0'));
      expect(service.audioBand, isNull);
      expect(service.audioTitle, 'demo');
      expect(PublicCalendarEvent.fromJson(saved.toJson()).mapTrackId, saved.mapTrackId);
      expect(saved.latitude, position.latitude);
      expect(saved.longitude, position.longitude);
      await open(saved);
      final eventTitle = find.widgetWithText(TextFormField, 'e.g. Stockholm Live Showcase, Jazz Jam');
      expect(tester.widget<TextFormField>(eventTitle).controller!.text, 'Public pin test');
      expect(find.descendant(of: eventTitle, matching: find.text('“')), findsOneWidget);
      expect(find.descendant(of: eventTitle, matching: find.text('”')), findsOneWidget);
      expect(find.text('Change Map View Pin'), findsOneWidget);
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
      await tapVisible(find.text('Change Map View Pin'));
      expect(tester.widget<GoogleMap>(find.byType(GoogleMap)).initialCameraPosition.target, position);
      expect(tester.widget<FilledButton>(usePin).onPressed, isNotNull);
      await tapVisible(find.text('Cancel'));
      await tapVisible(find.text('Save Changes'));
      final unchanged = await readSaved();
      expect(unchanged.address, legacy.address);
      expect(unchanged.city, legacy.city);
      expect(unchanged.latitude, position.latitude);
      expect(unchanged.longitude, position.longitude);
      expect(unchanged.placeId, legacy.placeId);

      await open(unchanged);
      picker.name = 'Final take.WAV';
      await tapVisible(find.text('Replace Audio'));
      expect(find.descendant(of: title, matching: find.text('Final take')), findsOneWidget);
      await tester.enterText(title, 'Final mix');
      await tapVisible(find.text('Save Changes'));
      expect(service.audioTitle, 'Final mix');
      expect((await readSaved()).mapTrackId, '3'.padLeft(32,'0'));
      await open(await readSaved());
      await tester.enterText(address, 'Stockholmsvägen 14');
      await pumpUiTransitions(tester);
      expect(find.text('Change Map View Pin'), findsNothing);
      await tapVisible(find.text('Save Changes'));
      expect(find.textContaining('Audio needs a map pin. Check the city'), findsOneWidget);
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
      const pasted = 'Askrikevägen 2 A, SE-181 28 Lidingö, Sverige';
      await tester.enterText(address, pasted);
      await tapVisible(find.text('Upload Audio'));
      await tapVisible(find.text('Save Changes'));
      final relocated = await readSaved();
      expect(relocated.mapTrackId, isNotNull);
      expect(relocated.address, pasted);
      expect(relocated.addressWithCity, pasted);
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

      await open(restored);
      const renamed = 'Jazz på ön – "Live"';
      await tester.enterText(eventTitle, renamed);
      await tapVisible(find.text('Save Changes'));
      final edited = (await repo.getUpcomingEvents()).singleWhere((event) => event.id == restored.id);
      expect(edited.title, renamed);
      await open(edited);
      expect(tester.widget<TextFormField>(eventTitle).controller!.text, renamed);
      expect(find.descendant(of: eventTitle, matching: find.text('“')), findsOneWidget);
      expect(find.descendant(of: eventTitle, matching: find.text('”')), findsOneWidget);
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
      final addressField = find.widgetWithText(TextFormField, mapAddressHint);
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

      final address = find.widgetWithText(TextFormField, mapAddressHint);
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
