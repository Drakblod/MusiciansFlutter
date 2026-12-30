import 'support/bounded_ui_pump.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

import 'package:musicians_flutter/utils/description_labels.dart';
import 'package:musicians_flutter/theme/app_theme.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/collab_session.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/message.dart';
import 'package:musicians_flutter/models/event_room.dart';
import 'package:musicians_flutter/views/home_screen.dart';
import 'package:musicians_flutter/views/create_event_page.dart';
import 'package:musicians_flutter/views/create_session_screen.dart';
import 'package:musicians_flutter/views/band_room_chat_screen.dart';
import 'package:musicians_flutter/widgets/open_event_address_button.dart';
import 'package:musicians_flutter/controllers/global_create_event_launcher.dart';

class MockCreate01FirebaseService extends FirebaseService {
  @override
  bool get isLoggedIn => true;
  @override
  String? get currentUserId => 'user_create01';
  @override
  Future<void> initializePushNotifications() async {}
  @override
  Future<Map<String, int>> getButtonClicksAsync(String uid) async => {};

  Map<String, String> userBands = {'band_1': 'Rock Band'};
  Map<String, String> userRoles = {'band_1': 'Leader'};
  List<BandEvent> savedBandEvents = [];
  Map<String, BandEvent> storedBandEvents = {};
  List<CollabSession> savedCollabSessions = [];
  int saveBandEventCalls = 0;
  int createSessionCalls = 0;
  final List<String> eventRoomEventIds = [];
  bool loseNextSaveReply = false;

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async {
    return userBands;
  }

  @override
  Future<String?> getUserBandRoleAsync(String bandId, String userId) async {
    return userRoles[bandId];
  }

  @override
  Future<Band?> getBandInfoAsync(String bandId) async {
    return Band(
      id: bandId,
      name: userBands[bandId] ?? 'Test Band',
      userRole: userRoles[bandId] ?? 'Leader',
      membersBand: {for (final m in await getBandMembersAsync(bandId)) m.userId!: m},
    );
  }

  @override
  Future<List<BandMember>> getBandMembersAsync(String bandId) async {
    return [
      BandMember(userId: 'user_create01', role: userRoles[bandId] ?? 'Leader'),
    ];
  }

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return UserProfile(userId: userId ?? 'user_create01', displayName: 'Test Leader', email: 'test@example.com');
  }

  @override
  Future<Map<String, Map<String, String>>> getBandFilesAsync(String bandId) async {
    return {};
  }

  @override
  Stream<List<Message>> subscribeToBandMessages(String bandId) {
    return Stream.value([]);
  }

  @override
  Stream<List<BandEvent>> subscribeToBandEvents(String bandId) {
    return Stream.value([]);
  }

  @override
  Stream<List<EventRoom>> subscribeToBandEventRooms(String bandId) {
    return Stream.value([]);
  }

  @override
  Stream<List<Map<String, dynamic>>> subscribeToGigsNews(String bandId) {
    return Stream.value([]);
  }

  @override
  Future<String> saveBandEventAsync(
    String bandId, BandEvent event, {bool createEventChat = false}
  ) async {
    saveBandEventCalls++;
    savedBandEvents.add(event);
    final eventId = event.id ?? 'evt_${savedBandEvents.length}';
    final key = '$bandId/$eventId';
    if (createEventChat && !storedBandEvents.containsKey(key)) {
      eventRoomEventIds.add(eventId);
    }
    storedBandEvents[key] = event;
    if (loseNextSaveReply) {
      loseNextSaveReply = false;
      throw TimeoutException('The event was saved but the reply was lost.');
    }
    return eventId;
  }

  @override
  Future<String> createBandEventAsync(
    String bandId, BandEvent event, {bool createEventChat = false}
  ) async {
    return await saveBandEventAsync(bandId, event, createEventChat: createEventChat);
  }

  @override
  Future<void> saveCollabSessionAsync(CollabSession session) async {
    createSessionCalls++;
    savedCollabSessions.add(session);
  }

  @override
  Future<String> createTemporaryEventRoomAsync({
    required String bandId,
    required String eventId,
    required String roomName,
    required String createdBy,
    List<String> initialMembers = const [],
  }) async {
    throw StateError('Create Event must request chat within the save.');
  }
}

class MockAppStateForCreate01Test extends AppState {
  final MockCreate01FirebaseService mockFirebase = MockCreate01FirebaseService();

  @override
  FirebaseService get firebaseService => mockFirebase;

  @override
  UserProfile? get currentUserProfile => UserProfile(
        userId: 'user_create01',
        displayName: 'Test Leader',
        email: 'leader@example.com',
      );

  @override
  String? get currentUserId => 'user_create01';
}

Widget createTestWrapper({
  required AppState appState,
  Widget? child,
}) {
  return ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(
      routes: {
        '/': (context) => Scaffold(body: child ?? const HomeScreen()),
        '/create-session': (context) => const CreateSessionScreen(),
        '/band-room': (context) => const Scaffold(body: Text('Band Room Screen')),
      },
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Firebase.initializeApp();
  });

  testWidgets('preallocated IDs keep each timeline in the callable with or without a room',
      (tester) async {
    const channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
      StandardMessageCodec(),
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <Map>[];
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      final request = (message as List).single as Map;
      expect(request['functionName'], 'mutateBandEvent');
      calls.add(request['parameters'] as Map);
      return [{'success': true, 'eventId': 'reserved'}];
    });
    addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(channel, null));
    final service = FirebaseService();
    for (final timeline in [BandEvent.stagedRsvpTimeline, ...BandEvent.shortTimelines.values]) {
      final event = BandEvent.fromJson({
        'title': 'Test', 'requireResponse': true, 'rsvpTimeline': timeline,
        'startDateTime': '2030-01-02T18:00:00',
      }, 'reserved');
      for (final room in [true, false]) {
        await service.saveBandEventAsync('band_1', event, createEventChat: room);
        expect(calls.last['eventId'], 'reserved');
        expect(calls.last['event']['rsvpTimeline'], timeline);
        expect(calls.last['createEventChat'] == true, room);
      }
    }
  });

  testWidgets('Band event payment reaches the callable on create, edit and removal',
      (tester) async {
    const channel = BasicMessageChannel<Object?>(
      'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
      StandardMessageCodec(),
    );
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <Map>[];
    messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
      final request = (message as List).single as Map;
      expect(request['functionName'], 'mutateBandEvent');
      expect(request['region'], 'europe-west1');
      final payload = request['parameters'] as Map;
      expect(payload['action'], 'save');
      expect(payload['bandId'], 'band_1');
      expect(payload['eventId'], 'event-payment');
      calls.add(payload['event'] as Map);
      return [{'success': true, 'eventId': 'event-payment'}];
    });
    addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(channel, null));

    final service = FirebaseService();
    BandEvent event(Map<String, Object>? payment) => BandEvent.fromJson({
      'title': 'Two concerts',
      'createdBy': 'leader',
      'startDateTime': '2030-01-02T18:00:00',
      'rehearsals': [
        {'id': 'first', 'date': '2030-01-02'},
        {'id': 'second', 'date': '2030-01-03'},
      ],
      if (payment != null) 'payment': payment,
    }, 'event-payment');

    const original = {'amount': 1500, 'currency': 'SEK', 'details': 'Travel included'};
    const edited = {'amount': 1800, 'currency': 'SEK'};
    await service.createBandEventAsync('band_1', event(original));
    await service.saveBandEventAsync('band_1', event(edited));
    await service.saveBandEventAsync('band_1', event(null));
    expect(calls, hasLength(3));
    expect(calls[0]['payment'], original);
    expect(calls[1]['payment'], edited);
    expect(calls[2].containsKey('payment'), isTrue);
    expect(calls[2]['payment'], isNull);
    for (final call in calls) {
      final parts = call['rehearsals'] as List;
      expect(parts, hasLength(2));
      expect(parts.where((part) => (part as Map).containsKey('payment')), isEmpty);
    }
  });

  group('CREATE-01 — Global Launcher & Event Types Tests', () {
    test('8. BandEvent.standardEventTypes has exact required active choices and order', () {
      expect(BandEvent.standardEventTypes, equals([
        'Rehearsal',
        'Concert',
        'Tour',
        'Festival',
        'Club Gig',
        'Show',
        'Private Event',
        'Other',
      ]));
      expect(BandEvent.standardEventTypes.contains('Recording Session'), isFalse);
      expect(BandEvent.standardEventTypes.contains('Meeting'), isFalse);
    });

    testWidgets('1, 2, 3, 4. Launcher displays exact titles and descriptions', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(appState: appState));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      unawaited(GlobalCreateEventLauncher.showLauncherSheet(
        tester.element(find.byType(HomeScreen)),
        appState,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. Create Event title
      expect(find.text('Create Event'), findsWidgets);
      // 2. Exact description
      expect(find.text('Create rehearsal, gig, tour, show...'), findsOneWidget);
      // 3. Create Session title, not Collab Session
      expect(find.text('Create Session'), findsOneWidget);
      expect(find.text('Collab Session'), findsNothing);
      // 4. Exact description
      expect(find.text('Create songwriting session, jam, recording, workshop...'), findsOneWidget);
    });

    testWidgets('5. Create Event requires band selection and opens Band Event form', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      appState.mockFirebase.userBands = {'b1': 'My Rockers'};
      appState.mockFirebase.userRoles = {'b1': 'Leader'};

      await tester.pumpWidget(createTestWrapper(appState: appState));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final homeContext = tester.element(find.byType(HomeScreen));
      unawaited(GlobalCreateEventLauncher.handleCreateBandEvent(homeContext, appState));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(CreateEventPage), findsOneWidget);
      expect(appState.activeBandId, equals('b1'));
    });

    testWidgets('6. Create Session opens CreateSessionScreen without band conversion', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(appState: appState));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      unawaited(GlobalCreateEventLauncher.showLauncherSheet(
        tester.element(find.byType(HomeScreen)),
        appState,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Create Session'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(CreateSessionScreen), findsOneWidget);
      expect(find.byType(CreateEventPage), findsNothing);
    });

    testWidgets('7. Create Event page displays "CREATE EVENT", not "Create New Event"', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('CREATE EVENT'), findsOneWidget);
      expect(find.text('Create New Event'), findsNothing);
      expect(find.text('CREATE NEW EVENT'), findsNothing);
    });

    testWidgets('Create Event shows the target band and quotes the name visually', (tester) async {
      final appState = MockAppStateForCreate01Test();
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      appState.mockFirebase.userBands['band_2'] = 'Second Band';
      appState.mockFirebase.userRoles['band_2'] = 'Leader';
      await appState.refreshBandMemberships();
      appState.selectBand('band_1', 'Rock Band');
      expect(appState.activeBandId, 'band_1');
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: Theme(data: AppTheme.darkTheme, child: const CreateEventPage(bandId: 'band_2')),
      ));
      await pumpUiTransitions(tester);
      expect(find.text('Second Band'), findsOneWidget);
      expect(find.text('Rock Band'), findsNothing);
      final field = find.widgetWithText(TextFormField, 'Main Event Name');
      void checkQuotes(String name) {
        final editable = tester.state<EditableTextState>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        ).renderEditable;
        final boxes = editable.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: name.length));
        final start = editable.localToGlobal(boxes.first.toRect().topLeft).dx;
        final end = editable.localToGlobal(boxes.last.toRect().topRight).dx;
        expect(start - tester.getTopRight(find.text('“')).dx, inInclusiveRange(-0.1, 1.0));
        expect(tester.getTopLeft(find.text('”')).dx - end, inInclusiveRange(-0.1, 3.0));
        expect(tester.widget<TextFormField>(field).controller!.text, name);
      }
      for (final name in ['Gig', 'An exceptionally long name for a tour across Sweden', 'Summer Tour']) {
        await tester.enterText(field, name);
        await pumpUiTransitions(tester);
        if (name.length <= 11) checkQuotes(name);
        expect(tester.getTopRight(find.text('”')).dx, lessThanOrEqualTo(tester.getTopRight(field).dx));
        expect(tester.takeException(), isNull);
      }
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpUiTransitions(tester);
      for (final quote in ['“', '”']) {
        final node = tester.element(find.descendant(of: field, matching: find.text(quote)));
        expect(DefaultTextStyle.of(node).style.color, Colors.white);
      }
      checkQuotes('Summer Tour');
      await tester.enterText(field, '');
      await tester.pump();
      expect(find.text('“'), findsNothing);
      expect(find.text('”'), findsNothing);
    });

    testWidgets('8, 9, 10. Create Event has removed Event Type dropdown and Multiple Events toggle, with hint Single or Multiple Event(s) Main Name', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Label Main Event Name is present
      expect(find.widgetWithText(TextFormField, 'Main Event Name'), findsOneWidget);
      // Hint text is Single or Multiple Event(s) Main Name
      expect(find.text('Single or Multiple Event(s) Main Name'), findsOneWidget);

      // The first event opens inline.
      expect(find.text('Event Type'), findsOneWidget);
      expect(find.text('EVENT SETTINGS'), findsNothing);
      expect(find.byKey(const ValueKey('partDescription')), findsNothing);
      expect(find.text('Use for single or multiple events, tour, season planning, etc.'), findsOneWidget);
      expect(find.text('Name of Event 1 (Optional)'), findsOneWidget);
      expect(find.textContaining('Invitations are sent'), findsNothing);
      expect(find.textContaining('Choose a date or time'), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Specify Event Type'), findsNothing);

      // Create Multiple Events is completely removed
      expect(find.text('Create Multiple Events'), findsNothing);
      expect(find.text('Publish Event'), findsNothing);
      expect(find.text(finalDetailsLabel), findsOneWidget);
      expect(find.text('Add Another Event Part'), findsOneWidget);
      expect(find.text('Event Description / Details'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Main Event Name')).dy,
          lessThan(tester.getTopLeft(find.text('Event Description / Details')).dy));
      expect(tester.getTopLeft(find.text('Event Description / Details')).dy,
          lessThan(tester.getTopLeft(find.text('EVENT SCHEDULE')).dy));
    });

    testWidgets('A new part opens empty without map or duplicate actions and Cancel discards a draft', (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);
      Future<void> tap(String label) async {
        final target = find.text(label);
        await pumpUiTransitions(tester);
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await pumpUiTransitions(tester);
      }
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Two nights');
      final venue = find.widgetWithText(TextFormField, 'Venue (optional)');
      await tester.enterText(venue, 'Hall A');
      final address = find.widgetWithText(TextFormField, 'Address (optional)');
      await tester.enterText(address, 'Askrikevägen 2, Lidingö');
      await pumpUiTransitions(tester);
      expect(find.text('Create Event Chat'), findsNothing);
      expect(find.text('Publish Event'), findsNothing);

      expect(tester.getTopLeft(find.text('Add Another Event Part')).dy,
          lessThan(tester.getTopLeft(find.text(finalDetailsLabel)).dy));
      expect(find.text('Duplicate Event'), findsNothing);
      expect(find.text('Show in Map View'), findsNothing);
      expect(find.text('Set Map View Pin'), findsNothing);
      await tap('Add Another Event Part');
      expect(find.text('Main Event Name'), findsNothing);
      expect(find.byKey(const ValueKey('mainDescription')), findsNothing);
      expect(find.text('Show in Map View'), findsNothing);
      expect(find.byTooltip('Duplicate Event'), findsNothing);
      expect(tester.widget<TextFormField>(venue).controller!.text, isEmpty);
      expect(tester.widget<TextFormField>(address).controller!.text, isEmpty);
      await tester.enterText(venue, 'Hall B');
      await tap('Add Another Event Part');
      await tester.enterText(venue, 'Discard this');
      await tap('Cancel');
      expect(find.text('2 Events'), findsOneWidget);
      await openBandEventFinalDetails(tester);
      expect(appState.mockFirebase.saveBandEventCalls, 0);
      await tap('Publish Event');
      final items = appState.mockFirebase.savedBandEvents.single.rehearsals;
      expect(items.map((item) => item.venue), ['Hall A', 'Hall B']);
      expect(items.first.id, isNot(items.last.id));
      expect(items.first.latitude, isNull);
      expect(items.last.latitude, isNull);
      expect(items.last.longitude, isNull);
      expect(items.last.location, isEmpty);
      final first = DateTime.parse(items.first.date);
      expect(DateTime.parse(items.last.date), DateTime(first.year, first.month, first.day + 1));
      expect(items.last.startTime, items.first.startTime);
      expect(items.last.endTime, items.first.endTime);
      expect(tester.takeException(), isNull);
    });

    Future<void> tapPartAction(WidgetTester tester, Finder target) async {
      await pumpUiTransitions(tester);
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pump();
      await tester.tap(target);
      await pumpUiTransitions(tester);
    }

    testWidgets('Event 1 and Event 2 keep their own titles through editing and publishing', (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);
      Finder part(int index) => find.widgetWithText(TextFormField, 'Name of Event $index (Optional)');
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Summer Tour');
      await tester.enterText(part(1), 'Soundcheck');
      await tapPartAction(tester, find.text('Add Another Event Part'));
      expect(tester.widget<TextFormField>(part(2)).controller!.text, isEmpty);
      await tester.enterText(part(2), 'Concert');
      await tapPartAction(tester, find.byTooltip('Edit event part'));
      expect(tester.widget<TextFormField>(part(1)).controller!.text, 'Soundcheck');
      await tester.enterText(part(1), 'Opening rehearsal');
      await tapPartAction(tester, find.text('Save Changes'));
      expect(tester.widget<TextFormField>(part(2)).controller!.text, 'Concert');
      await openBandEventFinalDetails(tester);
      await tapPartAction(tester, find.text('Publish Event'));
      final saved = state.mockFirebase.savedBandEvents.single;
      expect(saved.title, 'Summer Tour');
      expect(saved.rehearsals.map((part) => part.title), ['Opening rehearsal', 'Concert']);
      expect(tester.takeException(), isNull);
    });

    Future<MockAppStateForCreate01Test> startSecondPart(WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);
      final address = find.widgetWithText(TextFormField, 'Address (optional)');
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Two shows');
      await tester.enterText(address, 'Torget 1, Solna');
      await pumpUiTransitions(tester);
      await tapPartAction(tester, find.text('Add Another Event Part'));
      return state;
    }

    testWidgets('Publishing while editing never adds an untouched next part', (tester) async {
      final state = await startSecondPart(tester);
      await tapPartAction(tester, find.byTooltip('Edit event part'));
      await tester.enterText(find.byKey(const ValueKey('partDescription')), 'Opening set');
      await tapPartAction(tester, find.text(finalDetailsLabel));
      expect(state.mockFirebase.savedBandEvents, isEmpty);
      expect(find.textContaining('Enter event details or confirm'), findsOneWidget);
      // Let the validation snackbar clear the button before retrying.
      await tester.pump(const Duration(seconds: 4));
      await pumpUiTransitions(tester);
      expect(find.byType(SnackBar), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Stage B');
      await tapPartAction(tester, find.byTooltip('Edit event part'));
      await openBandEventFinalDetails(tester);
      await tapPartAction(tester, find.text('Publish Event'));
      final parts = state.mockFirebase.savedBandEvents.single.rehearsals;
      expect(parts, hasLength(2));
      expect(parts.first.description, 'Opening set');
      expect(parts.last.venue, 'Stage B');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Edit and cancel an earlier part without losing the open draft at 360 px', (tester) async {
      final state = await startSecondPart(tester);
      final address = find.widgetWithText(TextFormField, 'Address (optional)');
      final description = find.byKey(const ValueKey('partDescription'));
      expect(tester.getBottomLeft(description).dy,
          lessThan(tester.getTopLeft(find.byIcon(Icons.calendar_today_outlined).last).dy));
      final tile = find.widgetWithText(ExpansionTile, 'Payment (optional)');
      expect(tile, findsNothing);
      for (final label in ['EVENT SETTINGS', 'RSVP Deadlines', 'Create Event Chat']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text('EVENT 1'), findsOneWidget);
      expect(find.text('EVENT 2'), findsOneWidget);
      await tester.enterText(description, 'Evening set');
      await tester.enterText(address, 'Kungsgatan 63, Stockholm');
      await pumpUiTransitions(tester);

      await tapPartAction(tester, find.byTooltip('Edit event part'));
      expect(tester.widget<TextFormField>(address).controller!.text, 'Torget 1, Solna');
      await tester.enterText(description, 'Opening set');
      await tester.enterText(address, 'Askrikevägen 2, Lidingö');
      await tapPartAction(tester, find.text('Save Changes'));
      expect(tester.widget<TextFormField>(description).controller!.text, 'Evening set');
      expect(tester.widget<TextFormField>(address).controller!.text, 'Kungsgatan 63, Stockholm');
      await tapPartAction(tester, find.byTooltip('Edit event part'));
      await tester.enterText(description, 'Discard this change');
      await tapPartAction(tester, find.text('Cancel'));
      expect(tester.widget<TextFormField>(description).controller!.text, 'Evening set');
      await openBandEventFinalDetails(tester);
      expect(find.text('EVENT SETTINGS'), findsOneWidget);
      expect(tester.getSize(tile).height, inInclusiveRange(48, 60));
      expect(tester.widget<Text>(find.text('Payment (optional)')).style!.fontSize,
          tester.widget<Text>(find.text('RSVP Deadlines')).style!.fontSize);
      await tapPartAction(tester, find.text('Publish Event'));
      final parts = state.mockFirebase.savedBandEvents.single.rehearsals;
      expect(parts.map((part) => part.description), ['Opening set', 'Evening set']);
      expect(parts.map((part) => part.location), ['Askrikevägen 2, Lidingö', 'Kungsgatan 63, Stockholm']);
      expect(parts.map((part) => part.city), everyElement(isNull));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Editing the first part preserves both addresses without creating map pins', (tester) async {
      final state = await startSecondPart(tester);
      final address = find.widgetWithText(TextFormField, 'Address (optional)');
      await tester.enterText(address, 'Kungsgatan 63, Stockholm');
      await pumpUiTransitions(tester);
      expect(find.textContaining('Tap Done'), findsNothing);
      expect(find.text('Done'), findsNothing);
      expect(find.byTooltip('Edit event part'), findsOneWidget);
      await openBandEventFinalDetails(tester);
      await tapPartAction(tester, find.text('Edit schedule'));
      expect(find.byTooltip('Edit event part'), findsNWidgets(2));
      await tapPartAction(tester, find.byTooltip('Edit event part').first);
      expect(tester.widget<TextFormField>(address).controller!.text, 'Torget 1, Solna');
      await tester.enterText(address, 'Askrikevägen 2 A, Lidingö');
      await pumpUiTransitions(tester);
      await tapPartAction(tester, find.text('Save Changes'));
      await openBandEventFinalDetails(tester);
      await tapPartAction(tester, find.text('Publish Event'));
      final saved = state.mockFirebase.savedBandEvents.single;
      final parts = BandEvent.fromJson(saved.toJson(), saved.id!).rehearsals;
      expect(parts.map((p) => p.city), everyElement(isNull));
      expect(parts.map((p) => p.location), ['Askrikevägen 2 A, Lidingö', 'Kungsgatan 63, Stockholm']);
      expect(parts.map((p) => p.latitude), everyElement(isNull));
      expect(parts.map((p) => p.longitude), everyElement(isNull));
      expect(parts.map((p) => p.locationStatus), everyElement('unresolved'));
      expect(parts.first.id, isNot(parts.last.id));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Editing a previously pinned event preserves only unchanged legacy coordinates', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      Future<void> open([BandEvent? event]) async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(createTestWrapper(
          appState: state,
          child: CreateEventPage(bandId: 'band_1', existingEvent: event),
        ));
        await pumpUiTransitions(tester);
      }
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await pumpUiTransitions(tester);
      }
      final address = find.widgetWithText(TextFormField, 'Address (optional)');
      final date = DateTime.now().add(const Duration(days: 6)).toIso8601String().split('T').first;
      final original = BandEvent.fromJson({
        'title': 'Two nights',
        'startDateTime': '${date}T19:00:00',
        'endDateTime': '${date}T21:00:00',
        'rehearsals': [
          for (final id in ['first', 'second'])
            {'id': id, 'date': date, 'startTime': '19:00', 'endTime': '21:00',
              'location': 'Agavägen 29, Lidingö', 'latitude': 59.343, 'longitude': 18.158,
              'locationPrecision': 'exact', 'locationStatus': 'resolved'},
        ],
      }, 'older');
      await open(original);
      await tap(find.byTooltip('Edit event part').first);
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Stage A');
      await tap(find.text('Save Changes'));
      await tap(find.byTooltip('Edit event part').last);
      await tester.enterText(address, 'Kungsgatan 63, Stockholm');
      await tap(find.text('Save Changes'));
      await tap(find.text('Publish Event'));
      final parts = state.mockFirebase.savedBandEvents.single.rehearsals;
      expect(parts.map((p) => p.id), ['first', 'second']);
      expect(parts.first.latitude, 59.343);
      expect(parts.first.longitude, 18.158);
      expect(parts.last.location, 'Kungsgatan 63, Stockholm');
      expect(parts.last.latitude, isNull);
      expect(parts.last.longitude, isNull);
      expect(parts.last.locationStatus, 'unresolved');
    });

    testWidgets('Editing an old manager copy does not replace an unseen pin with a city', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      final date = DateTime.now().add(const Duration(days: 6)).toIso8601String().split('T').first;
      final event = BandEvent.fromJson({
        'title': 'Older event',
        'startDateTime': '${date}T19:00:00',
        'endDateTime': '${date}T21:00:00',
        'rehearsals': [
          {'id': 'first', 'date': date, 'startTime': '19:00', 'endTime': '21:00',
            'location': 'Askrikevägen 2, Lidingö'},
        ],
      }, 'older');
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: CreateEventPage(bandId: 'band_1', existingEvent: event),
      ));
      await pumpUiTransitions(tester);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await pumpUiTransitions(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Stage A');
      await tester.tap(find.text('Save Changes'));
      await pumpUiTransitions(tester);
      await tester.tap(find.text('Publish Event'));
      await pumpUiTransitions(tester);
      final part = state.mockFirebase.savedBandEvents.single.rehearsals.single.toJson();
      expect(part['venue'], 'Stage A');
      expect(part.containsKey('latitude'), isFalse);
      expect(part.containsKey('locationStatus'), isFalse);
    });

    testWidgets('A single date keeps its own distinct description and saved reminder timeline', (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      final now = DateTime.now();
      final date = now.add(const Duration(days: 6)).toIso8601String().split('T').first;
      final event = BandEvent.fromJson({
        'title': 'Single date', 'description': 'Shared plans',
        'startDateTime': '${date}T19:00:00', 'endDateTime': '${date}T21:00:00',
        'createdAt': now.millisecondsSinceEpoch,
        'requireResponse': true, 'rsvpTimeline': BandEvent.stagedRsvpTimeline,
        'rsvpDeadline': now.add(const Duration(hours: 84)).millisecondsSinceEpoch,
        'rehearsals': [
          {'id': 'first', 'date': date, 'startTime': '19:00', 'endTime': '21:00',
           'description': 'Sound check at 18:00'},
        ],
      }, 'older');
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: CreateEventPage(bandId: 'band_1', existingEvent: event),
      ));
      await pumpUiTransitions(tester);
      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      await tapPartAction(tester, find.byTooltip('Edit event part'));
      final part = find.byKey(const ValueKey('partDescription'));
      expect(find.text('Event Description / Details'), findsNWidgets(2));
      expect(find.text('Applies to the whole event'), findsOneWidget);
      expect(find.text('Applies to this part only'), findsOneWidget);
      expect(tester.widget<TextFormField>(part).controller!.text, 'Sound check at 18:00');
      await tester.enterText(find.byKey(const ValueKey('mainDescription')), 'New plans');
      await tapPartAction(tester, find.text('Publish Event'));
      final saved = state.mockFirebase.savedBandEvents.single;
      expect(saved.description, 'New plans');
      expect(saved.rehearsals.single.description, 'Sound check at 18:00');
      expect(saved.rsvpDeadline, event.rsvpDeadline);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Adding a second date preserves the existing part and independent main description', (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      final date = DateTime.now().add(const Duration(days: 6)).toIso8601String().split('T').first;
      final event = BandEvent.fromJson({
        'title': 'Two dates', 'description': 'First show',
        'startDateTime': '${date}T19:00:00', 'endDateTime': '${date}T21:00:00',
        'rehearsals': [
          {'id': 'first', 'date': date, 'startTime': '19:00', 'endTime': '21:00',
           'description': 'First show', 'location': 'Askrikevägen 2, Lidingö'},
        ],
      }, 'older');
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: CreateEventPage(bandId: 'band_1', existingEvent: event),
      ));
      await pumpUiTransitions(tester);
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await pumpUiTransitions(tester);
      }
      final main = find.byKey(const ValueKey('mainDescription'));
      expect(tester.widget<TextFormField>(main).controller!.text, 'First show');
      expect(find.byKey(const ValueKey('partDescription')), findsNothing);
      await tester.enterText(main, 'Both shows');
      await pumpUiTransitions(tester);
      await tap('Add Another Event Part');
      expect(find.byKey(const ValueKey('mainDescription')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('partDescription')), 'Second show');
      final address = find.widgetWithText(TextFormField, 'Address (optional)');
      await tester.enterText(address, 'Kungsgatan 63');
      await tester.pump();
      expect(find.textContaining('Enter the full city name'), findsNothing);
      await tester.enterText(address, 'Kungsgatan 63, Stockholmstad');
      await tester.pump();
      expect(find.textContaining('Enter the full city name'), findsNothing);
      await pumpUiTransitions(tester);
      await tap('Publish Event');
      final saved = state.mockFirebase.savedBandEvents.single;
      final result = BandEvent.fromJson(saved.toJson(), saved.id!);
      expect(result.description, 'Both shows');
      expect(result.rehearsals.map((p) => p.description), ['First show', 'Second show']);
      expect(result.rehearsals.last.location, 'Kungsgatan 63, Stockholmstad');
      expect(result.rehearsals.last.city, isNull);
      expect(result.rehearsals.last.latitude, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('11. New events need a name and an inline entry, without a separate confirmation', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The settings step requires a name and a valid first part.
      await tester.tap(find.text(finalDetailsLabel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Please enter an event title'), findsOneWidget);
      expect(appState.mockFirebase.savedBandEvents.isEmpty, isTrue);

      // Fill the name, but leave the schedule empty.
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Club gig – Summer Tour');
      await tester.tap(find.text(finalDetailsLabel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Enter event details or confirm'), findsOneWidget);
      expect(appState.mockFirebase.savedBandEvents.isEmpty, isTrue);

      await tester.enterText(find.byKey(const ValueKey('mainDescription')), 'Solo show');
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Fasching');
      await pumpUiTransitions(tester);
      await tester.pump(const Duration(seconds: 4));
      await openBandEventFinalDetails(tester);
      expect(appState.mockFirebase.saveBandEventCalls, 0);
      final publish = find.text('Publish Event');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await pumpUiTransitions(tester);
      final saved = appState.mockFirebase.savedBandEvents.single;
      expect(saved.title, 'Club gig – Summer Tour');
      expect(saved.description, 'Solo show');
      expect(saved.rehearsals.single.description, 'Solo show');
      expect(saved.rehearsals.single.venue, 'Fasching');
      expect(saved.rehearsals.single.location, isEmpty);
      expect(saved.rehearsals.single.title, isEmpty);
      expect(saved.venue, 'Fasching');
      expect(saved.location, isEmpty);
      expect(saved.latitude, isNull);
      expect(saved.longitude, isNull);
      expect(appState.mockFirebase.eventRoomEventIds, [saved.id]);
    });

    testWidgets('Retry after a lost save reply reuses the event and its chat', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final appState = MockAppStateForCreate01Test();
      final service = appState.mockFirebase..loseNextSaveReply = true;
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Main Event Name'), 'Retry rehearsal',
      );
      await addBandEventScheduleItem(tester, 'Demo Hall');
      await addBandEventScheduleItem(tester, 'Second hall');
      await openBandEventFinalDetails(tester);
      final publish = find.text('Publish Event');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await pumpUiTransitions(tester);

      expect(find.textContaining('Failed to create event:'), findsOneWidget);
      final firstSave = service.storedBandEvents.values.single;
      expect(firstSave.rehearsals, hasLength(2));
      expect(service.eventRoomEventIds, [firstSave.id]);

      await tester.tap(publish);
      await pumpUiTransitions(tester);
      expect(service.savedBandEvents.map((event) => event.id), [firstSave.id, firstSave.id]);
      expect(service.storedBandEvents.values.single.id, firstSave.id);
      expect(service.storedBandEvents.values.single.rsvpDeadline, firstSave.rsvpDeadline);
      expect(service.eventRoomEventIds, [firstSave.id]);
    });

    testWidgets('12, 13. Add Another saves locally and Final details replaces Done', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Done'), findsNothing);

      // Enter session details
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Studio A');
      await tester.enterText(find.byKey(const ValueKey('mainDescription')), 'Warmup rehearsal');

      expect(find.text('Done'), findsNothing);
      await tapPartAction(tester, find.text('Add Another Event Part'));
      expect(find.text('Done'), findsNothing);
      await tapPartAction(tester, find.text('Cancel'));

      // Session card is visible
      expect(find.text('EVENT 1'), findsNothing);
      expect(find.text('EVENT'), findsOneWidget);
      expect(find.text('@ Studio A'), findsOneWidget);
      expect(find.text('Warmup rehearsal'), findsOneWidget);
      expect(find.byKey(const ValueKey('partDescription')), findsNothing);
      expect(find.text('1 Event'), findsOneWidget);
      expect(appState.mockFirebase.savedBandEvents, isEmpty);

      // Edit session
      await tester.tap(find.byIcon(Icons.edit_outlined).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Save Changes'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Studio B (Updated)');
      await tester.tap(find.text('Save Changes'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('@ Studio B (Updated)'), findsOneWidget);

      // Add a second session
      await tester.tap(find.text('Add Another Event Part'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Studio C');
      expect(find.text('Open in Google Maps'), findsNothing);
      await tapPartAction(tester, find.text(finalDetailsLabel));
      expect(find.text('Please enter an event title'), findsOneWidget);
      expect(find.text('Studio C'), findsOneWidget);
      expect(find.text('Publish Event'), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Studio sessions');
      await pumpUiTransitions(tester);
      await openBandEventFinalDetails(tester);
      expect(appState.mockFirebase.savedBandEvents, isEmpty);
      await tapPartAction(tester, find.text('Edit schedule'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('2 Events'), findsOneWidget);

      // Remove second session
      await tester.tap(find.byIcon(Icons.delete_outline).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('1 Event'), findsOneWidget);
    });

    testWidgets('14, 15, 16. Existing legacy events open safely, display correctly, and preserve legacy eventType', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final legacyEvent = BandEvent(
        id: 'legacy_evt_1',
        title: 'Legacy Recording Day',
        description: 'Album track 1',
        eventType: 'Recording Session',
        location: 'Studio X',
        startDateTime: '2026-09-01T10:00:00.000Z',
        endDateTime: '2026-09-01T18:00:00.000Z',
        additionalNotes: 'Legacy note',
        createdBy: 'user_create01',
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        requireResponse: true,
        reminderIntervalHours: 24,
      );

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingEvent: legacyEvent,
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Does not crash and displays title
      expect(find.byType(CreateEventPage), findsOneWidget);
      expect(find.text('Legacy Recording Day'), findsWidgets);

      // Saving preserves legacy value
      await tester.tap(find.text('Publish Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(appState.mockFirebase.savedBandEvents.length, equals(1));
      expect(appState.mockFirebase.savedBandEvents.first.eventType, equals('Recording Session'));
      expect(appState.mockFirebase.savedBandEvents.first.location, legacyEvent.location);
      expect(appState.mockFirebase.savedBandEvents.first.description, legacyEvent.description);
      expect(appState.mockFirebase.savedBandEvents.first.startDateTime, legacyEvent.startDateTime);
      expect(appState.mockFirebase.savedBandEvents.first.endDateTime, legacyEvent.endDateTime);
      expect(appState.mockFirebase.savedBandEvents.first.rehearsals, isEmpty);
    });

    testWidgets('17, 18. New event shows the 48-hour default and concise preset labels', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Rehearsal');
      await addBandEventScheduleItem(tester, 'Demo Hall');
      await openBandEventFinalDetails(tester);
      // Dropdown selected is 48 hours preset
      expect(find.text('48 hours'), findsOneWidget);
      final options = tester.widget<DropdownButton<int>>(
        find.byType(DropdownButton<int>),
      ).items!;
      expect(options.map((item) => item.value), [-1, 2880, 1440, 720, 120, 60, 40, 20, 0]);
      expect(options.map((item) => (item.child as Text).data), [
        'Set your own time', '48 hours', '24 hours', '12 hours',
        '2 hours', '1 hour', '40 minutes', '20 minutes', 'No automatic reminder',
      ]);
      expect(find.text('RSVP Reminder Manual'), findsOneWidget);
      expect(find.textContaining('After publication:'), findsNothing);
      expect(find.text('Payment settings apply to the entire event (all parts combined).'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Additional Notes (Optional)'), findsNothing);

      // Custom-hours input is not visible by default
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);
    });

    testWidgets('RSVP reminder help opens on a narrow screen and preserves the selected preset', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);

      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Rehearsal');
      await addBandEventScheduleItem(tester, 'Demo Hall');
      await openBandEventFinalDetails(tester);
      expect(find.textContaining('84 hours · RSVP closes'), findsNothing);
      expect(tester.takeException(), isNull);
      final reminderHelp = find.text('RSVP Reminder Manual');
      await tester.scrollUntilVisible(
        reminderHelp.hitTestable(),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await pumpUiTransitions(tester);
      await tester.tap(reminderHelp.hitTestable());
      await pumpUiTransitions(tester);

      final dialog = find.byType(AlertDialog);
      Finder withinDialog(String text) =>
          find.descendant(of: dialog, matching: find.textContaining(text));
      expect(dialog, findsOneWidget);
      expect(withinDialog('RSVP Reminder Manual'), findsOneWidget);
      expect(withinDialog('start when you publish'), findsOneWidget);
      expect(withinDialog('at least one date'), findsOneWidget);
      expect(withinDialog('Reminders after 10 and 15 minutes. RSVP closes after 20 minutes.'), findsOneWidget);
      expect(withinDialog('Reminders after 20 and 30 minutes. RSVP closes after 40 minutes.'), findsOneWidget);
      expect(withinDialog('Reminders after 48 and 72 hours. RSVP closes after 84 hours.'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await pumpUiTransitions(tester);
      expect(dialog, findsNothing);
      expect(tester.widget<DropdownButton<int>>(find.byType(DropdownButton<int>)).value, 2880);
      expect(appState.mockFirebase.savedBandEvents, isEmpty);
      expect(tester.takeException(), isNull);
    });

    Future<void> selectWindow(WidgetTester tester, Finder option) async {
      await tapPartAction(tester, find.byType(DropdownButtonFormField<int>));
      await tester.tap(option.last);
      await pumpUiTransitions(tester);
    }

    testWidgets('Hiding event settings while adding a part preserves payment and custom RSVP', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Two shows');
      await addBandEventScheduleItem(tester, 'Studio A');
      await openBandEventFinalDetails(tester);
      await tapPartAction(tester, find.text('Payment (optional)'));
      await tester.enterText(find.widgetWithText(TextField, 'Amount (SEK)'), '1250');
      await selectWindow(tester, find.text('Set your own time'));
      final hours = find.widgetWithText(TextFormField, 'Set hours here');
      await tester.enterText(hours, '36');
      await tapPartAction(tester, find.text('Edit schedule'));
      await tapPartAction(tester, find.text('Add Another Event Part'));
      expect(find.text('EVENT SETTINGS'), findsNothing);
      expect(hours, findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Studio B');
      await openBandEventFinalDetails(tester);
      expect(tester.widget<TextFormField>(hours).controller!.text, '36');
      await tapPartAction(tester, find.text('Publish Event'));
      final saved = state.mockFirebase.savedBandEvents.single;
      expect(saved.rehearsals, hasLength(2));
      expect(saved.rehearsals.last.venue, 'Studio B');
      expect(saved.payment?.amount, 1250);
      expect(saved.reminderIntervalHours, 36);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Returning to custom RSVP hours shows the deadline that is published', (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await pumpUiTransitions(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Club gig');
      await addBandEventScheduleItem(tester, 'Studio A');
      await openBandEventFinalDetails(tester);

      await selectWindow(tester, find.text('Set your own time'));
      final field = find.widgetWithText(TextFormField, 'Set hours here');
      await tester.enterText(field, '36');
      await tester.pump();
      expect(find.text('RSVP closes 36 hours after publication.'), findsOneWidget);
      await selectWindow(tester, find.text('48 hours'));
      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      await selectWindow(tester, find.text('Set your own time'));
      expect(tester.widget<TextFormField>(field).controller!.text, '36');
      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      expect(find.text('RSVP closes 36 hours after publication.'), findsOneWidget);
      await selectWindow(tester, find.text('No automatic reminder'));
      expect(find.text('No automatic RSVP deadline.'), findsOneWidget);
      await selectWindow(tester, find.text('Set your own time'));
      expect(tester.widget<TextFormField>(field).controller!.text, '36');
      expect(find.text('RSVP closes 36 hours after publication.'), findsOneWidget);

      await tapPartAction(tester, find.text('Publish Event'));
      final saved = state.mockFirebase.savedBandEvents.single;
      expect(saved.rsvpTimeline, isNull);
      expect(saved.reminderIntervalHours, 36);
      expect(saved.rsvpDeadline, saved.createdAt + const Duration(hours: 36).inMilliseconds);
    });

    testWidgets('19, 20. RSVP validation: custom mode empty/invalid blocks save, valid positive hours calculates deadline', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Enter basic event info
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Test Rehearsal');
      await addBandEventScheduleItem(tester, 'Berlin');
      await openBandEventFinalDetails(tester);

      // Switch to custom mode "Set your own time"
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Set your own time').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, 'Set hours here'), '48');
      await tester.pump();
      expect(find.text('RSVP closes 48 hours after publication.'), findsOneWidget);
      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField, 'Set hours here'), '');
      await tester.pump();
      expect(find.text('RSVP closes 48 hours after publication.'), findsNothing);

      // 1. Missing custom hours blocks submission
      await tester.tap(find.text('Publish Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Please enter response window in hours'), findsOneWidget);
      expect(appState.mockFirebase.savedBandEvents.isEmpty, isTrue);

      // 2. Non-positive integer (0 or negative) in custom mode blocks submission
      await tester.enterText(find.widgetWithText(TextFormField, 'Set hours here'), '0');
      await tester.tap(find.text('Publish Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Please enter a valid positive number'), findsOneWidget);
      expect(appState.mockFirebase.savedBandEvents.isEmpty, isTrue);

      // 3. Valid custom hours persist and calculate deadline from publishedAt
      await tester.enterText(find.widgetWithText(TextFormField, 'Set hours here'), '36');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final beforePublish = DateTime.now().millisecondsSinceEpoch;
      await tester.tap(find.text('Publish Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(appState.mockFirebase.savedBandEvents.length, equals(1));
      final saved = appState.mockFirebase.savedBandEvents.first;
      expect(saved.reminderIntervalHours, equals(36));
      expect(saved.rsvpDeadline, isNotNull);
      final expectedDeadlineApprox = beforePublish + (36 * 3600 * 1000);
      expect((saved.rsvpDeadline! - expectedDeadlineApprox).abs() < 5000, isTrue);
    });

    for (final (label, minutes) in [('2 hours', 120), ('1 hour', 60), ('40 minutes', 40), ('20 minutes', 20)]) {
      testWidgets('RSVP preset $label saves its exact response deadline', (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final appState = MockAppStateForCreate01Test();
        await tester.pumpWidget(createTestWrapper(
          appState: appState,
          child: const CreateEventPage(bandId: 'band_1'),
        ));
        await pumpUiTransitions(tester);
        await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Short RSVP test');
        await addBandEventScheduleItem(tester, 'Berlin');
        await openBandEventFinalDetails(tester);
        final dropdown = find.byType(DropdownButtonFormField<int>);
        await tester.ensureVisible(dropdown);
        await tester.tap(dropdown);
        await pumpUiTransitions(tester);
        await tester.tap(find.text(label).last);
        await pumpUiTransitions(tester);
        expect(find.textContaining('RSVP closes $label after publication.'), findsOneWidget);
        if (minutes < 60) {
          expect(find.textContaining('Reminders after'), findsNothing);
        }
        expect(find.textContaining('72 hours · Final reminder'), findsNothing);
        final publish = find.text('Publish Event');
        await tester.ensureVisible(publish);
        await tester.tap(publish);
        await pumpUiTransitions(tester);

        final saved = appState.mockFirebase.savedBandEvents.single;
        expect(saved.rsvpDeadline, saved.createdAt! + Duration(minutes: minutes).inMilliseconds);
        expect(saved.reminderIntervalHours, minutes % 60 == 0 ? minutes ~/ 60 : null);
        expect(saved.rsvpTimeline, BandEvent.shortTimelines[minutes]);
      });
    }

    testWidgets('Editing a minute-precision event preserves its saved deadline', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final appState = MockAppStateForCreate01Test();
      final publishedAt = DateTime.now().subtract(const Duration(minutes: 5));
      final deadline = publishedAt.add(const Duration(minutes: 15)).millisecondsSinceEpoch;
      final futureDate = publishedAt.add(const Duration(days: 3)).toIso8601String();
      final existing = BandEvent.fromJson({
        'title': 'Short RSVP test', 'eventType': 'Concert',
        'createdAt': publishedAt.millisecondsSinceEpoch,
        'startDateTime': futureDate, 'endDateTime': futureDate,
        'requireResponse': true, 'rsvpDeadline': deadline,
        'rehearsals': [{'id': 'show', 'date': futureDate, 'startTime': '19:00', 'endTime': '21:00'}],
      }, 'short-rsvp');
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(bandId: 'band_1', existingEvent: existing),
      ));
      await pumpUiTransitions(tester);
      expect(find.textContaining('Keep saved deadline'), findsOneWidget);
      expect(find.textContaining('RSVP closes on '), findsOneWidget);
      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      await selectWindow(tester, find.text('Set your own time'));
      expect(find.textContaining('RSVP closes on '), findsNothing);
      final custom = find.widgetWithText(TextFormField, 'Set hours here');
      await tester.enterText(custom, '1');
      await tester.pump();
      await selectWindow(tester, find.textContaining('Keep saved deadline'));
      expect(find.textContaining('RSVP closes on '), findsOneWidget);
      await selectWindow(tester, find.text('Set your own time'));
      expect(tester.widget<TextFormField>(custom).controller!.text, '1');
      expect(find.text('RSVP closes 1 hour after publication.'), findsOneWidget);
      await selectWindow(tester, find.textContaining('Keep saved deadline'));
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Updated title');
      final publish = find.text('Publish Event');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await pumpUiTransitions(tester);

      final saved = appState.mockFirebase.savedBandEvents.single;
      expect(saved.title, 'Updated title');
      expect(saved.rsvpDeadline, deadline);
      expect(saved.reminderIntervalHours, isNull);
    });

    testWidgets('RSVP preset option: predefined 48 hours', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Preset 48 Event');
      await addBandEventScheduleItem(tester, 'Paris');
      await openBandEventFinalDetails(tester);

      // Select predefined 48 hours
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('48 hours').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Custom text field should be hidden
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);

      await tester.tap(find.text('Publish Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(appState.mockFirebase.savedBandEvents.length, equals(1));
      final saved = appState.mockFirebase.savedBandEvents.first;
      expect(saved.rsvpTimeline, BandEvent.stagedRsvpTimeline);
      expect(saved.reminderIntervalHours, isNull);
      expect(saved.rsvpDeadline, saved.createdAt! + const Duration(hours: 84).inMilliseconds);
    });

    testWidgets('RSVP preset option: No automatic reminder', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'No Reminder Event');
      await addBandEventScheduleItem(tester, 'Rome');
      await openBandEventFinalDetails(tester);

      // Select No automatic reminder
      await tester.tap(find.byType(DropdownButtonFormField<int>));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('No automatic reminder').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);

      await tester.tap(find.text('Publish Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(appState.mockFirebase.savedBandEvents.length, equals(1));
      expect(appState.mockFirebase.savedBandEvents.first.reminderIntervalHours, equals(0));
      expect(appState.mockFirebase.savedBandEvents.first.rsvpDeadline, isNull);
    });

    testWidgets('21a. Existing 48h event opens with predefined 48h option selected', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final existing48Event = BandEvent(
        id: 'evt_48h',
        title: 'Gig with 48h RSVP',
        description: 'Concert description',
        eventType: 'Concert',
        location: 'London',
        startDateTime: '2026-09-10T20:00:00.000Z',
        endDateTime: '2026-09-10T23:00:00.000Z',
        additionalNotes: '',
        createdBy: 'user_create01',
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        requireResponse: true,
        reminderIntervalHours: 48,
      );

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingGroupEvents: [existing48Event],
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('RSVP closes 48 hours after publication.'), findsOneWidget);
      expect(find.textContaining('72 hours · Final reminder'), findsNothing);
      // Predefined 48h selected, custom input hidden
      expect(find.text('48 hours'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);
    });

    testWidgets('21b. Existing custom 36h event opens with custom mode and 36 displayed', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final existing36Event = BandEvent(
        id: 'evt_36h',
        title: 'Gig with 36h custom RSVP',
        description: 'Concert description',
        eventType: 'Concert',
        location: 'London',
        startDateTime: '2026-09-10T20:00:00.000Z',
        endDateTime: '2026-09-10T23:00:00.000Z',
        additionalNotes: '',
        createdBy: 'user_create01',
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        requireResponse: true,
        reminderIntervalHours: 36,
      );

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingGroupEvents: [existing36Event],
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Custom 'Set your own time' selected, custom input visible with 36
      expect(find.text('Set your own time'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsOneWidget);
      final customField = tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'Set hours here'));
      expect(customField.controller?.text, equals('36'));
    });

    testWidgets('21c. Existing event with explicit 0 selects No automatic reminder', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final existing0Event = BandEvent(
        id: 'evt_0h',
        title: 'Event with no automatic reminders',
        description: 'Explicit 0',
        eventType: 'Rehearsal',
        location: 'Studio A',
        startDateTime: '2026-09-10T20:00:00.000Z',
        endDateTime: '2026-09-10T23:00:00.000Z',
        additionalNotes: '',
        createdBy: 'user_create01',
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        requireResponse: true,
        reminderIntervalHours: 0,
      );

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingGroupEvents: [existing0Event],
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('No automatic RSVP deadline.'), findsOneWidget);
      // Explicit 0 selects No automatic reminder, custom field hidden
      expect(find.text('No automatic reminder'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);
      expect(appState.mockFirebase.saveBandEventCalls, equals(0)); // Opening does not mutate Firebase
    });

    testWidgets('21d. Legacy event with null reminderIntervalHours falls back to 48 hours', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final legacyNullEvent = BandEvent(
        id: 'evt_null_hours',
        title: 'Legacy Event with null interval',
        description: 'Null hours',
        eventType: 'Concert',
        location: 'Copenhagen',
        startDateTime: '2026-09-10T20:00:00.000Z',
        endDateTime: '2026-09-10T23:00:00.000Z',
        additionalNotes: '',
        createdBy: 'user_create01',
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        requireResponse: true,
        reminderIntervalHours: null,
      );

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingGroupEvents: [legacyNullEvent],
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // null interval falls back to 48 hours, NOT No automatic reminder
      expect(find.text('48 hours'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);
      expect(appState.mockFirebase.saveBandEventCalls, equals(0)); // Opening does not mutate Firebase
    });

    testWidgets('21e. Legacy event deserialized from JSON without reminderIntervalHours key falls back to 48 hours', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Raw legacy JSON without reminderIntervalHours key
      final legacyRawJson = {
        'title': 'Ancient Gig',
        'description': 'Before EVT-06 was implemented',
        'eventType': 'Concert',
        'location': 'Stockholm',
        'startDateTime': '2026-09-10T20:00:00.000Z',
        'endDateTime': '2026-09-10T23:00:00.000Z',
        'additionalNotes': '',
        'createdBy': 'user_create01',
        'createdAt': 1700000000000,
        'updatedAt': 1700000000000,
        'requireResponse': true,
      };

      final parsedLegacyEvent = BandEvent.fromJson(legacyRawJson, 'evt_ancient_1');
      expect(parsedLegacyEvent.reminderIntervalHours, isNull);

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingGroupEvents: [parsedLegacyEvent],
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Falls back to verified historical 48 hours
      expect(find.text('48 hours'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Set hours here'), findsNothing);
      expect(appState.mockFirebase.saveBandEventCalls, equals(0)); // No accidental write on load
    });

    test('21f. BandEvent serialization preserves reminderIntervalHours across null, 0, 48, 36', () {
      final evt0 = BandEvent(
        title: 'Event 0',
        description: '',
        eventType: 'Rehearsal',
        location: '',
        startDateTime: '',
        endDateTime: '',
        additionalNotes: '',
        createdBy: 'u1',
        createdAt: 100,
        updatedAt: 100,
        requireResponse: true,
        reminderIntervalHours: 0,
      );
      expect(evt0.toJson()['reminderIntervalHours'], equals(0));

      final evt36 = BandEvent(
        title: 'Event 36',
        description: '',
        eventType: 'Rehearsal',
        location: '',
        startDateTime: '',
        endDateTime: '',
        additionalNotes: '',
        createdBy: 'u1',
        createdAt: 100,
        updatedAt: 100,
        requireResponse: true,
        reminderIntervalHours: 36,
      );
      expect(evt36.toJson()['reminderIntervalHours'], equals(36));

      final evtNull = BandEvent(
        title: 'Event Null',
        description: '',
        eventType: 'Rehearsal',
        location: '',
        startDateTime: '',
        endDateTime: '',
        additionalNotes: '',
        createdBy: 'u1',
        createdAt: 100,
        updatedAt: 100,
        requireResponse: true,
        reminderIntervalHours: null,
      );
      expect(evtNull.toJson()['reminderIntervalHours'], isNull);
    });

    testWidgets('22, 23. Created Band Event and Session write to respective service contracts', (WidgetTester tester) async {
      final appState = MockAppStateForCreate01Test();

      final bandEvent = BandEvent(
        title: 'New Band Event',
        description: 'Test band event',
        eventType: 'Concert',
        location: 'Oslo',
        startDateTime: '2026-09-15T20:00:00.000Z',
        endDateTime: '2026-09-15T23:00:00.000Z',
        additionalNotes: '',
        createdBy: 'user_create01',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        requireResponse: true,
      );

      final eventId = await appState.firebaseService.saveBandEventAsync('band_1', bandEvent);
      expect(eventId, isNotEmpty);
      expect(appState.mockFirebase.saveBandEventCalls, equals(1));
      expect(appState.mockFirebase.savedBandEvents.first.title, equals('New Band Event'));

      final collabSession = CollabSession(
        title: 'Songwriting Collab',
        description: 'Write track 2',
        sessionType: 'In person',
        sessionCategory: 'Songwriting',
        isDateFlexible: true,
        creatorId: 'user_create01',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        genres: ['Rock'],
        location: 'Gothenburg',
      );

      await appState.firebaseService.saveCollabSessionAsync(collabSession);
      expect(appState.mockFirebase.createSessionCalls, equals(1));
      expect(appState.mockFirebase.savedCollabSessions.first.title, equals('Songwriting Collab'));
    });

    testWidgets('24, 25. BandRoom "Create Event" button opens creation page with clean taxonomy', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      appState.selectBand('band_1', 'Rock Band');

      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const BandRoomChatScreen(),
      ));
      await pumpUiTransitions(tester);

      // Switch to Events tab
      await tester.tap(find.text('Events'));
      await pumpUiTransitions(tester);

      expect(find.text('Create Event'), findsWidgets);
      expect(find.text('Create New Event'), findsNothing);
    });

    testWidgets('26. SIMPLE-EVENT-01: Publishing event saves exactly ONE BandEvent with attached rehearsals array and creates 1 chat room', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final nameField = find.widgetWithText(TextFormField, 'Main Event Name');
      await tester.enterText(nameField, 'Club gig – Summer Tour');

      // Add Session 1
      const address = 'Askrikevägen 2, Lidingö';
      final venueField = find.widgetWithText(TextFormField, 'Venue (optional)');
      final addressField = find.widgetWithText(TextFormField, 'Address (optional)');
      expect(tester.getTopLeft(venueField).dy, lessThan(tester.getTopLeft(addressField).dy));
      expect(find.text('Name of Venue'), findsOneWidget);
      expect(find.text(mapAddressHint), findsOneWidget);
      expect(find.text('Single or Multiple Event(s) Description'), findsOneWidget);
      await tester.enterText(venueField, 'Studio A');
      await tester.enterText(addressField, address);
      await tester.pump();
      expect(find.text('Open in Google Maps'), findsOneWidget);
      expect(tester.widget<OpenEventAddressButton>(
        find.byType(OpenEventAddressButton),
      ).address, address);
      await tester.enterText(find.byKey(const ValueKey('mainDescription')), 'Summer tour');

      // Add Session 2
      await tester.tap(find.text('Add Another Event Part'));
      await pumpUiTransitions(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Venue (optional)'), 'Studio 21');
      await tester.pump();
      expect(find.text('Open in Google Maps'), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('partDescription')), 'Dress rehearsal');
      await openBandEventFinalDetails(tester);
      await pumpUiTransitions(tester);

      await tester.ensureVisible(find.text('Payment (optional)'));
      await tester.tap(find.text('Payment (optional)'));
      await pumpUiTransitions(tester);
      final amount = find.widgetWithText(TextField, 'Amount (SEK)');
      final terms = find.widgetWithText(TextField, 'Payment Details (optional)');
      expect(amount, findsOneWidget);
      await tester.ensureVisible(terms);
      await tester.enterText(terms, '  Travel included  ');
      final publishBtn = find.text('Publish Event');
      await tester.ensureVisible(publishBtn);
      await tester.tap(publishBtn);
      await pumpUiTransitions(tester);
      expect(appState.mockFirebase.saveBandEventCalls, 0);
      expect(find.textContaining('Enter a positive amount'), findsOneWidget);
      await tester.ensureVisible(amount);
      await tester.enterText(amount, '1500');
      await tester.ensureVisible(publishBtn);
      await tester.tap(publishBtn);
      await pumpUiTransitions(tester);

      expect(find.text('Use this pin'), findsNothing);
      // Exactly ONE BandEvent saved
      expect(appState.mockFirebase.saveBandEventCalls, equals(1));
      final savedEvent = appState.mockFirebase.savedBandEvents.first;
      expect(savedEvent.title, equals('Club gig – Summer Tour'));
      expect(savedEvent.location, address);
      expect(savedEvent.venue, 'Studio A');
      expect(savedEvent.description, equals('Summer tour'));
      expect(savedEvent.rehearsals.length, equals(2));
      expect(appState.mockFirebase.eventRoomEventIds, [savedEvent.id]);
      final reloaded = BandEvent.fromJson(savedEvent.toJson(), savedEvent.id!);
      expect(reloaded.payment?.amount, 1500);
      expect(reloaded.payment?.details, 'Travel included');
      for (final part in reloaded.rehearsals) {
        expect(part.toJson().containsKey('payment'), isFalse);
      }
      expect(reloaded.rehearsals[0].location, address);
      expect(reloaded.rehearsals[0].venue, 'Studio A');
      expect(reloaded.rehearsals[0].latitude, isNull);
      expect(reloaded.rehearsals[0].longitude, isNull);
      expect(reloaded.rehearsals[0].locationPrecision, isNull);
      expect(reloaded.rehearsals[0].city, isNull);
      expect(savedEvent.rehearsals[0].description, isEmpty);
      expect(reloaded.rehearsals[1].location, isEmpty);
      expect(reloaded.rehearsals[1].latitude, isNull);
      expect(reloaded.rehearsals[1].longitude, isNull);
      expect(reloaded.rehearsals[1].venue, 'Studio 21');
      expect(savedEvent.rehearsals[1].description, equals('Dress rehearsal'));
    });

    testWidgets('27. SIMPLE-EVENT-01: Existing event with rehearsals loads into form and allows saving modifications', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final existingEvent = BandEvent(
        id: 'evt_existing_1',
        payment: const BandEventPayment(amount: 2000, details: 'Travel excluded'),
        title: 'Headline Show',
        description: 'Main show description',
        eventType: 'Concert',
        location: 'Madison Square Garden',
        startDateTime: '2026-12-01T20:00:00.000Z',
        endDateTime: '2026-12-01T23:00:00.000Z',
        additionalNotes: 'Check in early',
        createdBy: 'user_create01',
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        requireResponse: true,
        reminderIntervalHours: 48,
        rehearsals: [
          EventRehearsal(
            id: 'reh_existing_1',
            date: '2026-11-28',
            startTime: '18:00',
            endTime: '20:00',
            location: 'Sound Stage 1',
            latitude: 59.342,
            longitude: 18.076,
            locationPrecision: 'exact',
            description: 'Full band rehearsal',
            type: 'Rehearsal',
          ),
        ],
      );

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: CreateEventPage(
          bandId: 'band_1',
          existingEvent: existingEvent,
        ),
      ));
      await pumpUiTransitions(tester);

      expect(find.text('Headline Show'), findsWidgets);
      expect(find.text('2000'), findsOneWidget);
      expect(find.text('Travel excluded'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount (SEK)'), '2500');
      await tester.enterText(find.widgetWithText(TextField, 'Payment Details (optional)'), '');
      expect(find.text('Madison Square Garden'), findsNothing);
      expect(find.text('EVENT 1'), findsNothing);
      expect(find.text('EVENT'), findsOneWidget);
      expect(find.text('@ Sound Stage 1'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.edit_outlined));
      await pumpUiTransitions(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Address (optional)'), ' Sound Stage 1 ',
      );
      await tester.tap(find.text('Save Changes'));
      await pumpUiTransitions(tester);

      // Save changes
      final publishBtn = find.text('Publish Event');
      await tester.ensureVisible(publishBtn);
      await tester.tap(publishBtn);
      await pumpUiTransitions(tester);

      expect(appState.mockFirebase.saveBandEventCalls, equals(1));
      final saved = appState.mockFirebase.savedBandEvents.first;
      expect(saved.id, equals('evt_existing_1'));
      expect(saved.payment?.toJson(), {'amount': 2500, 'currency': 'SEK'});
      expect(saved.location, existingEvent.location);
      expect(saved.description, existingEvent.description);
      expect(saved.eventType, existingEvent.eventType);
      expect(saved.rehearsals.length, equals(1));
      expect(saved.rehearsals.first.location, equals('Sound Stage 1'));
      expect(saved.rehearsals.first.latitude, 59.342);
      expect(saved.rehearsals.first.longitude, 18.076);
      expect(saved.rehearsals.first.locationPrecision, 'exact');
    });

    testWidgets('Clearing both event payment fields removes the amount and terms',
        (tester) async {
      tester.view.physicalSize = const Size(430, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final state = MockAppStateForCreate01Test();
      final event = BandEvent.fromJson({
        'title': 'Festival',
        'eventType': 'Concert',
        'startDateTime': '2030-01-02T18:00:00',
        'endDateTime': '2030-01-02T21:00:00',
        'rehearsals': [
          {'id':'first', 'date':'2030-01-02', 'startTime':'18:00', 'endTime':'21:00', 'venue':'Hall'},
        ],
        'payment': {'amount': 1500, 'currency': 'SEK', 'details': 'Travel included'},
      }, 'event-paid');
      await tester.pumpWidget(createTestWrapper(
        appState: state,
        child: CreateEventPage(bandId: 'band_1', existingEvent: event),
      ));
      await pumpUiTransitions(tester);
      expect(find.text('1500'), findsOneWidget);
      expect(find.text('Travel included'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount (SEK)'), '');
      await tester.enterText(find.widgetWithText(TextField, 'Payment Details (optional)'), '');
      await tester.ensureVisible(find.text('Publish Event'));
      await tester.tap(find.text('Publish Event'));
      await pumpUiTransitions(tester);
      final saved = state.mockFirebase.savedBandEvents.single;
      expect(saved.id, 'event-paid');
      expect(saved.payment, isNull);
      expect(saved.toJson().containsKey('payment'), isFalse);
    });

    testWidgets('28. SIMPLE-EVENT-01: Responsive test at 320 px width ensures no layout overflow', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final appState = MockAppStateForCreate01Test();
      await tester.pumpWidget(createTestWrapper(
        appState: appState,
        child: const CreateEventPage(bandId: 'band_1'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      expect(find.text('CREATE EVENT'), findsOneWidget);

      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (details) {
        errors.add(details);
      };

      try {
        await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Rehearsal');
        await addBandEventScheduleItem(tester, 'Narrow Hall');
        await openBandEventFinalDetails(tester);
        await tester.scrollUntilVisible(
          find.text('Publish Event'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpUiTransitions(tester);
      } finally {
        FlutterError.onError = oldHandler;
      }

      expect(errors, isEmpty);
      expect(find.text('Publish Event'), findsOneWidget);
    });
  });
}
