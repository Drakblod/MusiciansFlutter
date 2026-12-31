import 'dart:convert';
import 'dart:io';
import 'tab_label_expectations.dart';
import 'support/bounded_ui_pump.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/views/find_gigs_screen.dart';
import 'package:musicians_flutter/widgets/open_event_address_button.dart';
import 'package:musicians_flutter/widgets/show_sub_request_on_map_button.dart';

class MockFindGigsFirebaseService extends FirebaseService {
  List<SubRequest> storedRequests = [];
  Set<String> appliedIds = {};

  @override
  String? get currentUserId => 'test_musician_1';

  @override
  Stream<List<SubRequest>> watchGigRequests() =>
      Stream.fromFuture(getUserSubRequestFeedAsync());

  @override
  Future<List<SubRequest>> getUserSubRequestFeedAsync() async {
    return storedRequests;
  }

  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async {
    return storedRequests;
  }

  @override
  Future<Set<String>> getUserAppliedSubRequestIdsAsync(String userId) async {
    return appliedIds;
  }
}

class MockFindGigsAppState extends AppState {
  final MockFindGigsFirebaseService mockFirebase;
  UserProfile? testUserProfile;
  String? testUserId;

  MockFindGigsAppState(this.mockFirebase);

  @override
  FirebaseService get firebaseService => mockFirebase;

  @override
  UserProfile? get currentUserProfile => testUserProfile;

  @override
  String? get currentUserId => testUserId ?? 'test_musician_1';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Firebase.initializeApp();
  });

  testWidgets('FindGigsScreen displays Electric Guitar subrequest for Guitarist user', (WidgetTester tester) async {
    final mockFirebase = MockFindGigsFirebaseService();
    final tomorrow = DateTime.now().add(const Duration(days: 2));
    final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

    mockFirebase.storedRequests = [
      SubRequest(
        id: 'sub_1',
        subRequestId: 'sub_1',
        bandName: 'The Rockers',
        voicePart: 'Electric Guitar',
        date: dateStr,
        startTime: '19:00',
        endTime: '22:00',
        location: 'Stockholm',
        isPaid: true,
        payAmount: 2000,
        currency: 'SEK',
      ),
      SubRequest(
        id: 'sub_2',
        subRequestId: 'sub_2',
        bandName: '', // Freelance gig without band name
        eventTitle: 'Studio Session Guitarist',
        voicePart: 'Guitar',
        date: dateStr,
        startTime: '14:00',
        endTime: '18:00',
        location: 'Gothenburg',
        isPaid: true,
        payAmount: 1500,
        currency: 'SEK',
      ),
      SubRequest(
        id: 'sub_3',
        subRequestId: 'sub_3',
        bandName: 'Brass Ensemble',
        voicePart: 'Trumpet',
        date: dateStr,
        startTime: '18:00',
        endTime: '20:00',
        location: 'Malmö',
      ),
    ];

    final appState = MockFindGigsAppState(mockFirebase);
    appState.testUserId = 'test_musician_1';
    appState.testUserProfile = UserProfile(
      userId: 'test_musician_1',
      displayName: 'Alex Guitarist',
      instruments: ['Electric Guitar'],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: FindGigsScreen(),
        ),
      ),
    );

    await pumpUiTransitions(tester);

    // Verify "The Rockers" and "Studio Session Guitarist" are visible
    expect(find.text('The Rockers'), findsOneWidget);
    expect(find.text('Studio Session Guitarist'), findsOneWidget);

    // Verify Trumpet gig is not in the live feed for Electric Guitarist
    expect(find.text('Brass Ensemble'), findsNothing);
  });

  testWidgets('FindGigsScreen displays all gigs if user has no instruments set', (WidgetTester tester) async {
    final mockFirebase = MockFindGigsFirebaseService();
    final tomorrow = DateTime.now().add(const Duration(days: 2));
    final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

    mockFirebase.storedRequests = [
      SubRequest(
        id: 'sub_1',
        subRequestId: 'sub_1',
        bandName: 'The Rockers',
        voicePart: 'Electric Guitar',
        date: dateStr,
        location: 'Stockholm',
      ),
    ];

    final appState = MockFindGigsAppState(mockFirebase);
    appState.testUserId = 'test_musician_2';
    appState.testUserProfile = UserProfile(
      userId: 'test_musician_2',
      displayName: 'New Musician',
      instruments: [],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: FindGigsScreen(),
        ),
      ),
    );

    await pumpUiTransitions(tester);

    expect(find.text('The Rockers'), findsOneWidget);
  });

  testWidgets('FindGigsScreen displays today gig with ISO string for user with mainInstrument', (WidgetTester tester) async {
    final mockFirebase = MockFindGigsFirebaseService();
    final today = DateTime(2026, 12, 31, 12);

    mockFirebase.storedRequests = [
      SubRequest(
        id: 'sub_today',
        subRequestId: 'sub_today',
        bandName: 'Electric Groove',
        voicePart: 'Electric Guitar',
        date: today.toIso8601String(),
        startTime: '20:00',
        endTime: '23:00',
        location: 'Stockholm',
      ),
    ];

    final appState = MockFindGigsAppState(mockFirebase);
    appState.testUserId = 'test_musician_3';
    appState.testUserProfile = UserProfile(
      userId: 'test_musician_3',
      userType: 'Musician',
      mainInstrument: 'Electric Guitar',
      instruments: ['Electric Guitar'],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: MaterialApp(
          home: FindGigsScreen(clock: () => today),
        ),
      ),
    );

    await pumpUiTransitions(tester);

    expect(find.text('Electric Groove'), findsOneWidget);
  });

  testWidgets('FindGigsScreen filters out cancelled and deleted gigs', (WidgetTester tester) async {
    final mockFirebase = MockFindGigsFirebaseService();
    final tomorrow = DateTime.now().add(const Duration(days: 2));
    final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

    mockFirebase.storedRequests = [
      SubRequest(
        id: 'sub_active',
        subRequestId: 'sub_active',
        bandName: 'Active Rockers',
        voicePart: 'Electric Guitar',
        date: dateStr,
        status: 'published',
      ),
      SubRequest(
        id: 'sub_cancelled',
        subRequestId: 'sub_cancelled',
        bandName: 'Cancelled Band',
        voicePart: 'Electric Guitar',
        date: dateStr,
        status: 'cancelled',
      ),
      SubRequest(
        id: 'sub_deleted',
        subRequestId: 'sub_deleted',
        bandName: 'Deleted Band',
        voicePart: 'Electric Guitar',
        date: dateStr,
        status: 'deleted',
      ),
    ];

    final appState = MockFindGigsAppState(mockFirebase);
    appState.testUserId = 'test_musician_4';
    appState.testUserProfile = UserProfile(
      userId: 'test_musician_4',
      displayName: 'Electric Player',
      instruments: ['Electric Guitar'],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: FindGigsScreen(),
        ),
      ),
    );

    await pumpUiTransitions(tester);

    expect(find.text('Active Rockers'), findsOneWidget);
    expect(find.text('Cancelled Band'), findsNothing);
    expect(find.text('Deleted Band'), findsNothing);
  });

  group('FIND-GIGS-01A Specification Verification', () {
    Future<void> showRequests(
      WidgetTester tester,
      List<SubRequest> requests, {
      Set<String> appliedIds = const {},
    }) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = MockFindGigsFirebaseService()
        ..storedRequests = requests
        ..appliedIds = appliedIds;
      final appState = MockFindGigsAppState(service);
      addTearDown(appState.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(home: FindGigsScreen()),
        ),
      );
      await pumpUiTransitions(tester);
    }

    Finder detailText(String text) => find.descendant(
      of: find.byType(BottomSheet),
      matching: find.text(text),
    );

    testWidgets('Find Gigs shows saved event details while Applied keeps the prior display', (
      tester,
    ) async {
      final upcoming = DateTime.now().add(const Duration(days: 2));
      final date = upcoming.toIso8601String();
      final displayedDate = DateFormat('EEE, MMM d').format(upcoming);
      const town = 'Järvsö';
      const fullAddress = 'Turistvägen 3, Järvsö';
      const bandName = 'Same Request Band';
      await showRequests(tester, [
        SubRequest.fromJson({
          'bandName': bandName,
          'eventType': 'Concert',
          'voicePart': 'Trumpet',
          'date': date,
          'location': town,
          'city': town,
          'address': 'Turistvägen 3',
          'time': '19:45',
        }, 'already-applied'),
        SubRequest.fromJson({
          'bandName': 'Other Band',
          'date': date,
        }, 'not-applied'),
      ], appliedIds: {'already-applied'});

      expect(find.text(bandName), findsOneWidget);
      expect(find.text('Other Band'), findsOneWidget);
      expect(find.text(fullAddress), findsOneWidget);
      expect(find.text('$displayedDate · 19.45'), findsOneWidget);
      await tester.tap(find.text(bandName));
      await pumpUiTransitions(tester);
      expect(detailText('Venue / Address: $fullAddress'), findsOneWidget);
      expect(detailText('$displayedDate · 19.45'), findsOneWidget);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await pumpUiTransitions(tester);

      final appliedTab = find.descendant(
        of: find.byType(TabBar),
        matching: find.text('Applied'),
      );
      await tester.ensureVisible(appliedTab);
      await tester.pump();
      await tester.tap(appliedTab);
      await pumpUiTransitions(tester);
      expect(find.text(bandName), findsOneWidget);
      expect(find.text('Other Band'), findsNothing);
      expect(find.text(town), findsOneWidget);
      expect(find.text(displayedDate), findsOneWidget);
      expect(find.text(fullAddress), findsNothing);
      expect(find.textContaining('19.45'), findsNothing);

      await tester.tap(find.text(bandName));
      await pumpUiTransitions(tester);
      expect(detailText(bandName), findsOneWidget);
      expect(detailText(town), findsOneWidget);
      expect(detailText(displayedDate), findsOneWidget);
      expect(detailText(fullAddress), findsNothing);
      expect(find.textContaining('19.45'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Cards and the selected gig detail show the stored event fields', (
      tester,
    ) async {
      const street = 'Östra Långgatan 123';
      const city = 'Sundbyberg, Stockholm County, Sweden';
      const fullAddress = '$street, $city';
      final date = DateTime.now().add(const Duration(days: 2)).toIso8601String();
      await showRequests(tester, [
        SubRequest.fromJson({
          'bandName': 'Same Band',
          'eventType': 'Concert',
          'requestType': 'Substitute',
          'voicePart': 'Trumpet',
          'date': date,
          'startTime': '18:30',
          'endTime': '21:15',
          'location': street,
          'venue': 'Main Stage',
          'city': city,
          'description': 'Use the side entrance.',
        }, 'selected'),
        SubRequest.fromJson({
          'bandName': 'Same Band',
          'eventType': 'Festival',
          'voicePart': 'Piano',
          'date': date,
          'startTime': '12:00',
          'location': 'Turistvägen 3, Järvsö',
        }, 'other'),
      ]);

      expect(find.text('Concert'), findsOneWidget);
      expect(find.textContaining('18.30–21.15'), findsOneWidget);
      final address = find.text(fullAddress);
      expect(address, findsOneWidget);
      expect(find.text('Main Stage'), findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: address, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(find.text('Festival'), findsOneWidget);
      expect(find.text('Turistvägen 3, Järvsö'), findsOneWidget);

      await tester.tap(address);
      await pumpUiTransitions(tester);
      final typeAndRole = detailText('Substitute · Trumpet');
      final eventType = detailText('Concert');
      final place = detailText('Venue / Address: Main Stage · $fullAddress');
      expect(typeAndRole, findsOneWidget);
      expect(eventType, findsOneWidget);
      expect(place, findsOneWidget);
      expect(
        tester.getTopLeft(typeAndRole).dy,
        lessThan(tester.getTopLeft(eventType).dy),
      );
      final mapLink = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(OpenEventAddressButton),
      );
      expect(tester.widget<OpenEventAddressButton>(mapLink).address, street);
      final pinAction = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(ShowSubRequestOnMapButton),
      );
      expect(tester.widget<ShowSubRequestOnMapButton>(pinAction).request.subRequestId, 'selected');
      expect(detailText('Use the side entrance.'), findsOneWidget);
      expect(detailText('Festival'), findsNothing);
      expect(detailText('Turistvägen 3, Järvsö'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Legacy request with only a city omits unsaved event fields', (
      tester,
    ) async {
      await showRequests(tester, [
        SubRequest.fromJson({
          'bandName': 'Legacy Band',
          'city': 'Stockholm, Sweden',
          'time': 'To be confirmed',
        }, 'legacy-city'),
      ]);
      expect(find.text('Stockholm, Sweden'), findsOneWidget);
      expect(find.text('To be confirmed'), findsNothing);
      expect(find.textContaining(RegExp(r'\d{1,2}[.:]\d{2}')), findsNothing);

      await tester.tap(find.text('Legacy Band'));
      await pumpUiTransitions(tester);
      expect(detailText('Substitute'), findsNothing);
      expect(detailText('Musician'), findsNothing);
      expect(detailText('Event Type'), findsNothing);
      expect(detailText('Date & Time'), findsNothing);
      expect(detailText('Venue / Address: Stockholm, Sweden'), findsOneWidget);
      expect(detailText('Open in Google Maps'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Grouped positions keep their own saved addresses', (tester) async {
      final date = DateTime.now().add(const Duration(days: 2)).toIso8601String();
      await showRequests(tester, [
        for (final (sequence, id, role, address) in [
          (1, 'trumpet', 'Trumpet', 'Kungsgatan 66'),
          (2, 'bass', 'Bass', 'Sveavägen 42'),
        ])
          SubRequest.fromJson({
            'bandName': 'Grouped Band',
            'requestGroupId': 'one-publication',
            'eventSequence': sequence,
            'voicePart': role,
            'date': date,
            'location': 'Stockholm',
            'city': 'Stockholm',
            'address': address,
          }, id),
      ]);

      expect(find.text('Grouped Band'), findsOneWidget);
      await tester.tap(find.text('Grouped Band'));
      await pumpUiTransitions(tester);
      expect(detailText('Kungsgatan 66, Stockholm'), findsOneWidget);
      final bassPosition = find.ancestor(
        of: detailText('Bass'),
        matching: find.byType(Column),
      ).first;
      expect(
        find.descendant(
          of: bassPosition,
          matching: find.text('Sveavägen 42, Stockholm'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('Saved legacy times and address are visible without a date', (
      tester,
    ) async {
      await showRequests(tester, [
        SubRequest.fromJson({
          'bandName': 'Evening Band',
          'time': '19:45',
          'location': 'Järvsö',
          'city': 'Järvsö',
          'Address': ' ',
          'address': 'Turistvägen 3',
        }, 'legacy-time'),
        SubRequest.fromJson({
          'bandName': 'Weekend Band',
          'FormattedTimeRange': '15.15 - 17.00',
        }, 'legacy-range'),
        SubRequest.fromJson({
          'bandName': 'Evening Practice',
          'startTime': '17:30',
        }, 'no-date'),
      ]);
      expect(find.text('19.45'), findsOneWidget);
      expect(find.text('Turistvägen 3, Järvsö'), findsOneWidget);
      expect(find.text('15.15–17.00'), findsOneWidget);
      expect(find.text('17.30'), findsOneWidget);

      await tester.tap(find.text('Evening Band'));
      await pumpUiTransitions(tester);
      expect(detailText('19.45'), findsOneWidget);
      expect(detailText('Venue / Address: Turistvägen 3, Järvsö'), findsOneWidget);
      expect(detailText('15.15–17.00'), findsNothing);
    });

    testWidgets('Approximate map pins keep public street addresses in Find Gigs', (tester) async {
      const substituteAddress = 'Torggatan 14, Ljusdal';
      const otherAddress = 'Torggatan 16, Ljusdal';
      await showRequests(tester, [
        for (final (type, address) in [('Substitute', substituteAddress), ('Other', otherAddress)])
          SubRequest.fromJson({
            'bandName': '$type Band',
            'requestType': type,
            'location': address,
            'city': 'Ljusdal',
            'locationPrecision': 'city',
            'mapAddressResolved': true,
            'showOnMapView': true,
            'latitude': 61.8286,
            'longitude': 16.0958,
          }, type),
      ]);

      expect(find.text(substituteAddress), findsOneWidget);
      expect(find.text(otherAddress), findsOneWidget);
      for (final (type, address) in [('Substitute', substituteAddress), ('Other', otherAddress)]) {
        await tester.tap(find.text('$type Band'));
        await pumpUiTransitions(tester);
        expect(find.descendant(of: find.byType(BottomSheet), matching: find.textContaining(address)), findsAtLeastNWidgets(1));
        expect(detailText('Show on Map'), findsOneWidget);
        Navigator.of(tester.element(find.byType(BottomSheet))).pop();
        await pumpUiTransitions(tester);
      }
    });

    testWidgets('City-precision requests keep street addresses out of Find Gigs', (
      tester,
    ) async {
      const privateAddress = 'Sveavägen 42';
      await showRequests(tester, [
        SubRequest.fromJson({
          'bandName': 'City-only Gig',
          'location': 'Stockholm, Sweden',
          'locationPrecision': 'city',
          'address': privateAddress,
        }, 'city-only-gig'),
        SubRequest.fromJson({
          'bandName': 'Recruiting Band',
          'requestType': 'New Member',
          'location': 'Stockholm, Sweden',
          'address': privateAddress,
        }, 'new-member'),
      ]);
      expect(find.text('Stockholm, Sweden'), findsOneWidget);
      expect(find.textContaining(privateAddress), findsNothing);

      await tester.tap(find.text('New Member\nRequests'));
      await pumpUiTransitions(tester);
      expect(find.text('Recruiting Band'), findsOneWidget);
      expect(find.text('Stockholm, Sweden'), findsOneWidget);
      expect(find.textContaining(privateAddress), findsNothing);

      await tester.tap(find.text('Recruiting Band'));
      await pumpUiTransitions(tester);
      expect(detailText('Stockholm, Sweden'), findsOneWidget);
      expect(detailText('Event Type'), findsNothing);
      expect(detailText('Open in Google Maps'), findsNothing);
      expect(find.textContaining(privateAddress), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Both request tabs fit in two lines at 320px with normal and doubled text', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Use the SDK's proportional font offline in place of the Ahem test font.
      await tester.runAsync(() async {
        final config = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync());
        final sdk = Uri.parse(config['flutterRoot'] as String).toFilePath();
        final font = await File('$sdk/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf').readAsBytes();
        await (FontLoader('Inter_700')..addFont(Future.value(ByteData.sublistView(font)))).load();
      });

      final appState = MockFindGigsAppState(MockFindGigsFirebaseService());
      addTearDown(appState.dispose);
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const FindGigsScreen(),
          ),
        ));
        await pumpUiTransitions(tester);

        final viewport = tester.getRect(find.byType(TabBar)).inflate(0.01);
        for (final label in ['Substitute\nRequests', 'New Member\nRequests']) {
          final tabText = find.text(label);
          expect(tabText, findsOneWidget);
          final richText = find.descendant(of: tabText, matching: find.byType(RichText));
          final paragraph = tester.renderObject<RenderParagraph>(richText);
          expect(paragraph.text.style?.fontSize, 13);
          expect(paragraph.textScaler.scale(13), 13 * scale);
          final bounds = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: label.length));
          expect(bounds.map((box) => box.top).toSet(), hasLength(2));
          for (final box in bounds) {
            final topLeft = paragraph.localToGlobal(box.toRect().topLeft);
            final bottomRight = paragraph.localToGlobal(box.toRect().bottomRight);
            expect(viewport.contains(topLeft) && viewport.contains(bottomRight), isTrue,
              reason: '$label at ${scale}x occupies $topLeft–$bottomRight inside $viewport');
          }
        }
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('1. Tabs are exactly Substitute Requests, New Member Requests, and Saved', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final appState = MockFindGigsAppState(mockFirebase);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('Substitute\nRequests'), findsOneWidget);
      expect(find.text('New Member\nRequests'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Available gigs'), findsNothing);
      expect(find.text('Direct Invitations'), findsNothing);
    });

    testWidgets('2 & 3. Substitute and New Member classification and Direct Invitations without duplicates', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_sub_1',
          subRequestId: 'sub_sub_1',
          bandName: 'Rock Band Sub',
          role: 'Substitute',
          voicePart: 'Electric Guitar',
          date: dateStr,
          targetUserIds: ['test_musician_1'], // Direct invite
        ),
        SubRequest(
          id: 'sub_member_1',
          subRequestId: 'sub_member_1',
          bandName: 'Jazz Band Member',
          role: 'New Member',
          voicePart: 'Trumpet',
          date: dateStr,
          targetUserIds: ['test_musician_1'], // Direct invite
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(
        userId: 'test_musician_1',
        instruments: ['Electric Guitar', 'Trumpet'],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // On Substitute Requests tab (first tab)
      expect(find.text('Rock Band Sub'), findsOneWidget);
      expect(find.text('Substitute · Electric Guitar'), findsOneWidget);
      expect(find.text('Jazz Band Member'), findsNothing);
      expect(find.text('Direct Invite'), findsOneWidget);

      // Switch to New Member Requests tab
      await tester.tap(find.text('New Member\nRequests'));
      await pumpUiTransitions(tester);

      expect(find.text('Jazz Band Member'), findsOneWidget);
      expect(find.textContaining('New Band Member ·'), findsOneWidget);
      expect(find.text('Rock Band Sub'), findsNothing);
      expect(find.text('Direct Invite'), findsOneWidget);
    });

    testWidgets('2b. New Member classification is case-insensitive and whitespace-tolerant', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_nm_exact',
          subRequestId: 'sub_nm_exact',
          bandName: 'Band Exact NM',
          role: 'New Member',
          voicePart: 'Bass',
          date: dateStr,
        ),
        SubRequest(
          id: 'sub_nm_lower',
          subRequestId: 'sub_nm_lower',
          bandName: 'Band Lower NM',
          role: 'new member',
          voicePart: 'Keys',
          date: dateStr,
        ),
        SubRequest(
          id: 'sub_nm_spaces',
          subRequestId: 'sub_nm_spaces',
          bandName: 'Band Spaced NM',
          role: '  New Member  ',
          voicePart: 'Drums',
          date: dateStr,
        ),
        SubRequest(
          id: 'sub_normal_sub',
          subRequestId: 'sub_normal_sub',
          bandName: 'Band Standard Sub',
          role: 'Substitute',
          voicePart: 'Guitar',
          date: dateStr,
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(
        userId: 'test_musician_1',
        instruments: [],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // On Substitute Requests tab: only standard sub is present
      expect(find.text('Band Standard Sub'), findsOneWidget);
      expect(find.text('Band Exact NM'), findsNothing);
      expect(find.text('Band Lower NM'), findsNothing);
      expect(find.text('Band Spaced NM'), findsNothing);

      // Switch to New Member Requests tab
      await tester.tap(find.text('New Member\nRequests'));
      await pumpUiTransitions(tester);

      // All 3 variations are classified under New Member Requests
      expect(find.text('Band Exact NM'), findsOneWidget);
      expect(find.text('Band Lower NM'), findsOneWidget);
      expect(find.text('Band Spaced NM'), findsOneWidget);
      expect(find.text('Band Standard Sub'), findsNothing);

      // Verify each shows the New Member Request label
      expect(find.textContaining('New Band Member ·'), findsNWidgets(3));
    });

    testWidgets('4 & 5. Single grouped request does not show 1 event · 1 position and shows Role / Instrument', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_single_grouped',
          subRequestId: 'sub_single_grouped',
          bandName: 'Single Grouped Band',
          role: 'Substitute',
          voicePart: 'Tenor Sax',
          date: dateStr,
          requestGroupId: 'req_grp_single_123',
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(userId: 'test_musician_1', instruments: []);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('Single Grouped Band'), findsOneWidget);
      expect(find.text('Substitute · Tenor Sax'), findsOneWidget);
      expect(find.textContaining('1 event'), findsNothing);
      expect(find.textContaining('1 position'), findsNothing);
    });

    testWidgets('6. Details sheet hides Event #1 for single event but retains numbering for two events', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final dayAfter = DateTime.now().add(const Duration(days: 3));
      final dateStr1 = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";
      final dateStr2 = "${dayAfter.year}-${dayAfter.month.toString().padLeft(2, '0')}-${dayAfter.day.toString().padLeft(2, '0')}";

      // Single event test
      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_single_ev',
          subRequestId: 'sub_single_ev',
          bandName: 'Solo Event Band',
          eventTitle: 'Solo Gig',
          role: 'Substitute',
          voicePart: 'Drums',
          date: dateStr1,
          eventSequence: 1,
          requestGroupId: 'grp_solo',
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(userId: 'test_musician_1', instruments: []);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Solo Event Band'));
      await pumpUiTransitions(tester);

      expect(find.text('Event #1'), findsNothing);

      // Close bottom sheet
      await tester.tapAt(const Offset(20, 20));
      await pumpUiTransitions(tester);

      // Multi-event test
      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_multi_ev_1',
          subRequestId: 'sub_multi_ev_1',
          bandName: 'Duo Event Band',
          eventTitle: 'Gig Part 1',
          role: 'Substitute',
          voicePart: 'Drums',
          date: dateStr1,
          eventSequence: 1,
          requestGroupId: 'grp_duo',
        ),
        SubRequest(
          id: 'sub_multi_ev_2',
          subRequestId: 'sub_multi_ev_2',
          bandName: 'Duo Event Band',
          eventTitle: 'Gig Part 2',
          role: 'Substitute',
          voicePart: 'Bass',
          date: dateStr2,
          eventSequence: 2,
          requestGroupId: 'grp_duo',
        ),
      ];

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(key: ValueKey('duo')),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Duo Event Band'));
      await pumpUiTransitions(tester);

      expect(find.text('Event #1'), findsOneWidget);
      expect(find.text('Event #2'), findsOneWidget);
    });

    testWidgets('7 & 8. Details distinguish unknown, explicitly unpaid and paid requests', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_unknown',
          subRequestId: 'sub_unknown',
          bandName: 'Acoustic Jam',
          role: 'Substitute',
          voicePart: 'Flute',
          date: dateStr,
          isPaid: false,
        ),
        SubRequest.fromJson({
          'bandName': 'Volunteer Band',
          'requestType': 'Substitute',
          'eventType': 'Concert',
          'voicePart': 'Drums',
          'date': dateStr,
          'isPaid': false,
          'explicitlyUnpaid': true,
        }, 'sub_unpaid'),
        SubRequest(
          id: 'sub_paid',
          subRequestId: 'sub_paid',
          bandName: 'Paid Band',
          role: 'Substitute',
          voicePart: 'Piano',
          date: dateStr,
          isPaid: true,
          payAmount: 3500,
          currency: 'SEK',
          payDetails: 'Dinner and drinks provided',
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(userId: 'test_musician_1', instruments: []);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Paid badge appears with formatted currency
      expect(find.textContaining('Paid · 3,500 SEK'), findsOneWidget);

      await tester.tap(find.text('Acoustic Jam'));
      await pumpUiTransitions(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.textContaining('Unpaid'), findsNothing);
      expect(detailText('Payment'), findsNothing);
      expect(detailText('Payment Details'), findsNothing);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Volunteer Band'));
      await pumpUiTransitions(tester);
      expect(detailText('Concert · Unpaid'), findsOneWidget);
      expect(detailText('Payment'), findsNothing);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Paid Band'));
      await pumpUiTransitions(tester);
      expect(detailText('Paid'), findsOneWidget);
      expect(detailText('3,500 SEK'), findsOneWidget);

      expect(find.text('Payment Details'), findsOneWidget);
      expect(find.text('Dinner and drinks provided'), findsOneWidget);
    });

    testWidgets('9. Page renders at 320 px width without overflow', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockFirebase = MockFindGigsFirebaseService();
      final tomorrow = DateTime.now().add(const Duration(days: 2));
      final dateStr = "${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}";

      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_tight_1',
          subRequestId: 'sub_tight_1',
          bandName: 'Very Long Band Name For Testing Overflow',
          role: 'Substitute',
          voicePart: 'Electric Guitar, Synthesizer, Backing Vocals',
          date: dateStr,
          isPaid: true,
          payAmount: 5000,
          currency: 'SEK',
          targetUserIds: ['test_musician_1'],
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(userId: 'test_musician_1', instruments: []);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expectVisibleTabLabels(tester, ['Substitute\nRequests', 'New Member\nRequests', 'Applied', 'Saved']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('10. Nearest upcoming request remains sorted first', (WidgetTester tester) async {
      final mockFirebase = MockFindGigsFirebaseService();
      final inTenDays = DateTime.now().add(const Duration(days: 10));
      final inTwoDays = DateTime.now().add(const Duration(days: 2));
      final dateTenDays = "${inTenDays.year}-${inTenDays.month.toString().padLeft(2, '0')}-${inTenDays.day.toString().padLeft(2, '0')}";
      final dateTwoDays = "${inTwoDays.year}-${inTwoDays.month.toString().padLeft(2, '0')}-${inTwoDays.day.toString().padLeft(2, '0')}";

      // Feed returns later gig first
      mockFirebase.storedRequests = [
        SubRequest(
          id: 'sub_later',
          subRequestId: 'sub_later',
          bandName: 'Later Gig Band',
          role: 'Substitute',
          voicePart: 'Guitar',
          date: dateTenDays,
        ),
        SubRequest(
          id: 'sub_earlier',
          subRequestId: 'sub_earlier',
          bandName: 'Earlier Gig Band',
          role: 'Substitute',
          voicePart: 'Guitar',
          date: dateTwoDays,
        ),
      ];

      final appState = MockFindGigsAppState(mockFirebase);
      appState.testUserId = 'test_musician_1';
      appState.testUserProfile = UserProfile(userId: 'test_musician_1', instruments: []);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: FindGigsScreen(),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      final earlierOffset = tester.getTopLeft(find.text('Earlier Gig Band'));
      final laterOffset = tester.getTopLeft(find.text('Later Gig Band'));

      // Earlier gig must appear above later gig
      expect(earlierOffset.dy, lessThan(laterOffset.dy));
    });
  });
}
