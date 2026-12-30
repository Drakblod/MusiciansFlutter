import 'support/bounded_ui_pump.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/create_event_page.dart';
import 'package:provider/provider.dart';

class MockFirebaseService extends Fake implements FirebaseService {
  final List<BandMember> mockMembers = [
    BandMember(userId: 'u1', nickname: 'Alice', role: 'Leader', status: 'active'),
    BandMember(userId: 'u2', nickname: 'Bob', role: 'Guitarist', musicalRole: 'Keys', status: 'active'),
    BandMember(userId: 'u3', nickname: 'Charlie', role: 'Drummer', status: 'on_hold'),
  ];

  final List<UserProfile> mockUsers = [
    UserProfile(userId: 'u1', displayName: 'Alice Singer', nickname: 'Alice', instruments: ['Vocals']),
    UserProfile(userId: 'u2', displayName: 'Bob Guitar', nickname: 'Bob', instruments: ['Guitar']),
    UserProfile(userId: 'u3', displayName: 'Charlie Drummer', nickname: 'Charlie', instruments: ['Drums']),
    UserProfile(userId: 'u4', displayName: 'Dave Bass', nickname: 'Dave', instruments: ['Bass'], location: 'Stockholm'),
  ];

  BandEvent? lastSavedEvent;
  final List<SubRequest> savedSubRequests = [];

  @override
  Future<Band?> getBandInfoAsync(String bandId) async => Band(id: bandId, name: 'Test Band');

  @override
  String generateEventId(String bandId) => 'event_123';

  @override
  Future<List<String>> publishSubRequestGroupAsync({
    required String? bandId,
    required String requestGroupId,
    required List<SubRequest> requests,
    String? bandName,
  }) async {
    savedSubRequests.addAll(requests);
    return requests.map((r) => r.id ?? 'sub_id').toList();
  }

  @override
  Future<List<String>> saveSubRequestsBatchAsync(List<SubRequest> requests) async {
    savedSubRequests.addAll(requests);
    return requests.map((r) => r.id ?? 'sub_id').toList();
  }

  @override
  Future<void> updateBandEventAsync(String bandId, String eventId, Map<String, dynamic> editableFields) async {}

  @override
  Future<bool> deleteSubRequestAsync(String creatorId, String subRequestId) async => true;

  @override
  Future<String?> getUserBandRoleAsync(String bandId, String userId) async => 'leader';

  @override
  Future<List<BandMember>> getBandMembersAsync(String bandId) async => mockMembers;

  @override
  Future<List<UserProfile>> getAllUsersAsync() async => mockUsers;

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return mockUsers.firstWhere(
      (u) => u.userId == (userId ?? 'u1'),
      orElse: () => UserProfile(userId: userId ?? 'u1'),
    );
  }

  @override
  Future<List<BandEvent>> getBandEventsListAsync(String bandId) async => [];

  @override
  Stream<List<BandEvent>> subscribeToBandEvents(String bandId) => const Stream.empty();

  @override
  Stream<BandEvent?> subscribeToBandEvent(String bandId, String eventId) => const Stream.empty();

  @override
  Future<String> saveBandEventAsync(
    String bandId, BandEvent event, {bool createEventChat = false}
  ) async {
    lastSavedEvent = event;
    return 'event_123';
  }

  @override
  Future<String> createTemporaryEventRoomAsync({
    required String bandId,
    required String eventId,
    required String roomName,
    required String createdBy,
    List<String> initialMembers = const [],
  }) async {
    return 'room_123';
  }
}

class MockAppState extends Fake with ChangeNotifier implements AppState {
  @override
  String? get activeBandId => 'band_1';
  @override
  String? get activeBandName => 'Test Ensemble';
  final MockFirebaseService mockFirebase = MockFirebaseService();

  @override
  FirebaseService get firebaseService => mockFirebase;

  @override
  UserProfile? get currentUserProfile => UserProfile(userId: 'u1', displayName: 'Alice Singer');

  @override
  String? get currentUserId => 'u1';

  @override
  bool get hasUnreadMessages => false;

  @override
  int get unreadNotificationCount => 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BandEvent Model excludedMemberIds and externalInvitees tests', () {
    test('BandEvent serialization and deserialization preserves excludedMemberIds', () {
      final event = BandEvent(
        id: 'ev_1',
        title: 'Summer Festival',
        description: 'Main festival stage',
        location: 'Stockholm',
        startDateTime: '2026-07-01T18:00:00.000Z',
        endDateTime: '2026-07-01T22:00:00.000Z',
        additionalNotes: 'Bring gear',
        createdBy: 'u1',
        createdAt: 1000,
        updatedAt: 1000,
        requireResponse: true,
        excludedMemberIds: ['u2', 'u3'],
        externalInvitees: {
          'u4': ExternalInvitee(
            userId: 'u4',
            displayName: 'Dave Bass',
            instrument: 'Bass',
            status: 'attending',
            invitedAt: 1000,
          ),
        },
      );

      final json = event.toJson();
      expect(json['excludedMemberIds'], ['u2', 'u3']);
      expect(json['externalInvitees'], isNotNull);
      expect(json['externalInvitees']['u4']['displayName'], 'Dave Bass');

      final deserialized = BandEvent.fromJson(json, 'ev_1');
      expect(deserialized.id, 'ev_1');
      expect(deserialized.excludedMemberIds, ['u2', 'u3']);
      expect(deserialized.externalInvitees.containsKey('u4'), true);
      expect(deserialized.externalInvitees['u4']?.displayName, 'Dave Bass');
      expect(deserialized.externalInvitees['u4']?.status, 'attending');
    });
  });

  group('CreateEventPage Edit Band Members Widget Tests', () {
    late MockAppState appState;

    setUp(() {
      appState = MockAppState();
    });

    testWidgets('Displays expandable Edit Band Members card with members and add guest button', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: CreateEventPage(bandId: 'band_1'),
          ),
        ),
      );

      await pumpUiTransitions(tester);

      expect(find.text('Test Ensemble'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Rehearsal');
      await addBandEventScheduleItem(tester, 'Hall');
      await openBandEventFinalDetails(tester);
      await tester.ensureVisible(find.text('EDIT BAND MEMBERS (& SUBS)'));
      // Check for expandable Edit Band Members card
      expect(find.text('EDIT BAND MEMBERS (& SUBS)'), findsOneWidget);
      expect(find.text('3/3 Included'), findsOneWidget);

      // Tap on the header to expand
      await tester.tap(find.text('EDIT BAND MEMBERS (& SUBS)'));
      await pumpUiTransitions(tester);

      // Now sub-sections should be visible
      expect(find.text('ADD SUB (if needed)'), findsOneWidget);
      expect(find.text('+ Add Sub'), findsOneWidget);
      expect(find.text('BAND MEMBERS FOR THIS EVENT'), findsOneWidget);

      // Members should be listed
      expect(find.text('Alice Singer'), findsOneWidget);
      expect(find.text('Bob Guitar'), findsOneWidget);
      expect(find.text('Keys'), findsOneWidget);
      expect(find.text('Guitar'), findsNothing);
      expect(find.text('Charlie Drummer'), findsOneWidget);
      expect(find.text('ON HOLD'), findsOneWidget);
    });

    testWidgets('Toggling member off excludes them from event and saves excludedMemberIds', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: CreateEventPage(bandId: 'band_1'),
          ),
        ),
      );

      await pumpUiTransitions(tester);

      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Gothic Night');
      await addBandEventScheduleItem(tester, 'Stockholm');
      await openBandEventFinalDetails(tester);
      await tester.ensureVisible(find.text('EDIT BAND MEMBERS (& SUBS)'));
      // Expand card
      await tester.tap(find.text('EDIT BAND MEMBERS (& SUBS)'));
      await pumpUiTransitions(tester);

      // Scroll past the event payment fields so the chat switch is built too.
      await tester.ensureVisible(find.text('Bob Guitar'));
      await tester.drag(find.byType(ListView), const Offset(0, -320));
      await pumpUiTransitions(tester);
      // Find switches - first 3 are members (Alice, Bob, Charlie), 4th is Create Event Chat
      final switches = find.byType(Switch);
      expect(switches, findsNWidgets(4));

      // Toggle Bob (index 1)
      await tester.tap(switches.at(1));
      await pumpUiTransitions(tester);

      expect(find.text('2/3 Included'), findsOneWidget);
      expect(find.text('Excluded'), findsOneWidget);

      await tester.ensureVisible(find.text('Edit schedule'));
      await tester.tap(find.text('Edit schedule'));
      await pumpUiTransitions(tester);
      await openBandEventFinalDetails(tester);
      expect(find.text('2/3 Included'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Publish Event'), 200,
          scrollable: find.byType(Scrollable).first);
      await pumpUiTransitions(tester);

      // Tap Publish Event
      await tester.ensureVisible(find.text('Publish Event'));
      await tester.pump();
      await tester.tap(find.text('Publish Event'));
      await pumpUiTransitions(tester);

      expect(appState.mockFirebase.lastSavedEvent, isNotNull);
      expect(appState.mockFirebase.lastSavedEvent!.title, 'Gothic Night');
      expect(appState.mockFirebase.lastSavedEvent!.excludedMemberIds, contains('u2'));
      expect(appState.mockFirebase.lastSavedEvent!.excludedMemberIds, isNot(contains('u1')));
    });

    testWidgets('Event substitute uses a profile instrument instead of BANDLEADER and preserves the guest badge', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      appState.mockFirebase.mockUsers.removeWhere((user) => user.userId == 'u4');
      appState.mockFirebase.mockUsers.add(UserProfile(
        userId: 'u4', displayName: 'Dave Bass', nickname: 'Dave',
        instruments: ['BANDLEADER', 'Bass'], location: 'Stockholm',
      ));

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: const MaterialApp(
            home: CreateEventPage(bandId: 'band_1'),
          ),
        ),
      );

      await pumpUiTransitions(tester);

      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Special Show');
      await addBandEventScheduleItem(tester, 'Uppsala');
      await openBandEventFinalDetails(tester);
      await tester.ensureVisible(find.text('EDIT BAND MEMBERS (& SUBS)'));
      // Expand card
      await tester.tap(find.text('EDIT BAND MEMBERS (& SUBS)'));
      await pumpUiTransitions(tester);

      // Tap + Add Sub
      await tester.tap(find.text('+ Add Sub'));
      await pumpUiTransitions(tester);

      // Check sheet opened with Dave Bass (u4)
      expect(find.text('Add Sub for this Event'), findsOneWidget);
      expect(find.text('+ Add External / Non-registered Sub'), findsNothing);
      expect(find.text('Dave Bass'), findsOneWidget);
      expect(find.text('+ Add'), findsOneWidget);

      // Tap + Add on Dave Bass
      await tester.tap(find.text('+ Add'));
      await pumpUiTransitions(tester);

      // Close sheet by tapping close icon in bottom sheet
      await tester.tap(find.byIcon(Icons.close).last);
      await pumpUiTransitions(tester);

      // Check that Dave Bass is now rendered as a Sub
      expect(find.text('+1 Sub'), findsOneWidget);
      expect(find.text('Dave Bass'), findsOneWidget);
      expect(find.text('Sub'), findsOneWidget);
      expect(find.text('Bass'), findsOneWidget);
      expect(find.text('BANDLEADER'), findsNothing);
      expect(appState.mockFirebase.lastSavedEvent, isNull);

      // A trip back to the schedule must neither lose nor publish the guest.
      await tester.ensureVisible(find.text('Edit schedule'));
      await tester.tap(find.text('Edit schedule'));
      await pumpUiTransitions(tester);
      await openBandEventFinalDetails(tester);
      expect(find.text('+1 Sub'), findsOneWidget);
      expect(appState.mockFirebase.lastSavedEvent, isNull);

      // Scroll to bottom
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await pumpUiTransitions(tester);

      await tester.ensureVisible(find.text('Publish Event'));
      await tester.pump();
      await tester.tap(find.text('Publish Event'));
      await pumpUiTransitions(tester);

      expect(appState.mockFirebase.lastSavedEvent, isNotNull);
      expect(appState.mockFirebase.lastSavedEvent!.externalInvitees.containsKey('u4'), true);
      expect(appState.mockFirebase.lastSavedEvent!.externalInvitees['u4']?.displayName, 'Dave Bass');
      expect(appState.mockFirebase.lastSavedEvent!.externalInvitees['u4']?.instrument, 'Bass');
      expect(appState.mockFirebase.lastSavedEvent!.externalInvitees['u4']?.subRequestId, isNotNull);
      expect(appState.mockFirebase.lastSavedEvent!.externalInvitees['u4']?.source, 'subRequest');
      expect(appState.mockFirebase.savedSubRequests, isNotEmpty);
      final sub = appState.mockFirebase.savedSubRequests.first;
      expect(sub.targetUserIds, contains('u4'));
      expect(sub.role, 'Substitute');
      expect(sub.requestType, 'Substitute');
      expect(sub.voicePart, 'Bass');
      expect(sub.eventId, 'event_123');
    });

    testWidgets('Event Add Sub rejects a musician whose only skill is BANDLEADER', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      appState.mockFirebase.mockUsers.removeWhere((user) => user.userId == 'u4');
      appState.mockFirebase.mockUsers.add(UserProfile(
        userId: 'u4', displayName: 'Dave Bass', instruments: ['BANDLEADER'],
      ));
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(home: CreateEventPage(bandId: 'band_1')),
      ));
      await pumpUiTransitions(tester);
      await tester.enterText(find.widgetWithText(TextFormField, 'Main Event Name'), 'Band rehearsal');
      await addBandEventScheduleItem(tester, 'Hall');
      await openBandEventFinalDetails(tester);
      await tester.ensureVisible(find.text('EDIT BAND MEMBERS (& SUBS)'));
      await tester.tap(find.text('EDIT BAND MEMBERS (& SUBS)'));
      await pumpUiTransitions(tester);
      await tester.tap(find.text('+ Add Sub'));
      await pumpUiTransitions(tester);
      expect(find.text('Dave Bass'), findsOneWidget);
      await tester.tap(find.text('+ Add'));
      await pumpUiTransitions(tester);
      expect(find.text('This musician needs another skill or instrument to be invited as a substitute.'), findsOneWidget);
      expect(find.text('Added'), findsNothing);
      expect(appState.mockFirebase.savedSubRequests, isEmpty);
    });

    testWidgets('Editing an Event preserves an unlinked legacy BANDLEADER invitee without republishing', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      final date = DateTime.now().add(const Duration(days: 2));
      final legacyInvitee = ExternalInvitee(
        userId: 'u4', displayName: 'Dave Bass', instrument: 'BANDLEADER',
        status: 'pending', source: 'subRequest', invitedAt: 1000,
      );
      final event = BandEvent(
        id: 'legacy_event', title: 'Legacy Event', location: 'Stockholm',
        startDateTime: date.toIso8601String(),
        endDateTime: date.add(const Duration(hours: 2)).toIso8601String(),
        description: '', additionalNotes: '', createdBy: 'u1',
        createdAt: 1000, updatedAt: 1000, requireResponse: true,
        externalInvitees: {'u4': legacyInvitee},
      );
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: MaterialApp(home: CreateEventPage(bandId: 'band_1', existingEvent: event)),
      ));
      await pumpUiTransitions(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await pumpUiTransitions(tester);
      await tester.ensureVisible(find.text('Publish Event'));
      await tester.pump();
      await tester.tap(find.text('Publish Event'));
      await pumpUiTransitions(tester);
      expect(appState.mockFirebase.lastSavedEvent?.externalInvitees['u4']?.toJson(), legacyInvitee.toJson());
      expect(appState.mockFirebase.savedSubRequests, isEmpty);
    });

    testWidgets('Date range is automatically derived from sub-events/rehearsals', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));

      final initialEvent = BandEvent(
        id: 'ev_existing',
        title: 'Festival Weekend',
        description: 'Multi-day music festival',
        location: 'Gothenburg',
        startDateTime: '2026-10-02T00:00:00.000',
        endDateTime: '2026-10-02T23:59:59.000',
        additionalNotes: 'Bring wristbands',
        createdBy: 'u1',
        createdAt: 1000,
        updatedAt: 1000,
        requireResponse: true,
        rehearsals: [
          EventRehearsal(
            id: 'reh_1',
            title: 'Day 1 Gig',
            date: '2026-10-02',
            startTime: '18:00',
            endTime: '20:00',
            location: 'Main Stage',
            type: 'Festival',
          ),
          EventRehearsal(
            id: 'reh_2',
            title: 'Day 2 Gig',
            date: '2026-10-04',
            startTime: '14:00',
            endTime: '16:00',
            location: 'Acoustic Tent',
            type: 'Festival',
          ),
        ],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: appState,
          child: MaterialApp(
            home: CreateEventPage(
              bandId: 'band_1',
              existingEvent: initialEvent,
            ),
          ),
        ),
      );

      await pumpUiTransitions(tester);

      // Main Event schedule card should display the derived date range across the sub-events
      expect(find.text('Festival Weekend'), findsOneWidget);
      expect(find.text('Fri, Oct 2 – Sun, Oct 4, 2026'), findsOneWidget);

      // Save the event
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await pumpUiTransitions(tester);

      await tester.ensureVisible(find.text('Publish Event'));
      await tester.pump();
      await tester.tap(find.text('Publish Event'));
      await pumpUiTransitions(tester);

      expect(appState.mockFirebase.lastSavedEvent, isNotNull);
      expect(appState.mockFirebase.lastSavedEvent!.startDateTime.startsWith('2026-10-02'), isTrue);
      expect(appState.mockFirebase.lastSavedEvent!.endDateTime.startsWith('2026-10-04'), isTrue);
    });
  });
}

