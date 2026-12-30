import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/map_event_item.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/event_details_page.dart';
import 'package:musicians_flutter/views/event_results_page.dart';
import 'package:musicians_flutter/views/manage_events_screen.dart';
import 'package:musicians_flutter/widgets/compact_recipient_details.dart';
import 'package:musicians_flutter/widgets/map_pin_details_card.dart';

import 'support/bounded_ui_pump.dart' show pumpUiTransitions;

class MockEventDetailsFirebaseService extends FirebaseService {
  BandEvent? mockEvent;
  Band? mockBand;
  List<BandMember> mockMembers = [];
  Map<String, UserProfile> mockProfiles = {};
  String? ownBandMusicalRole;
  final lockedEvents = <(String, String)>[];
  final deletedEvents = <(String, String)>[];

  @override
  Future<String?> getOwnBandMusicalRoleAsync(String bandId) async =>
      ownBandMusicalRole;

  @override
  Future<void> lockBandEventAsync(String bandId, String eventId) async {
    lockedEvents.add((bandId, eventId));
  }

  @override
  Future<void> deleteBandEventAsync(String bandId, String eventId) async {
    deletedEvents.add((bandId, eventId));
  }

  @override
  Stream<BandEvent?> subscribeToBandEvent(String bandId, String eventId) {
    return Stream.value(mockEvent);
  }

  @override
  Stream<BandEvent?> subscribeToManagerBandEvent(String bandId, String eventId) =>
      Stream.value(mockEvent);

  @override
  Future<Band?> getBandInfoAsync(String bandId) async {
    return mockBand;
  }

  @override
  Future<Band?> getPublicBandProfileAsync(String bandId) async => mockBand;

  @override
  Future<bool> canManageBandEventAsync(String bandId) async => mockMembers.any(
      (member) => member.role == 'Leader' || member.role == 'Admin');

  @override
  Future<BandEvent?> getManagerBandEventOnceAsync(String bandId, String eventId) async => mockEvent;

  @override
  Future<List<BandEvent>> getManagerBandEventsListAsync(String bandId) async =>
      mockEvent == null ? [] : [mockEvent!];

  @override
  Future<List<BandMember>> getBandMembersAsync(String bandId) async {
    return mockMembers;
  }

  @override
  Future<List<BandEvent>> getBandEventsListAsync(String bandId) async {
    return mockEvent != null ? [mockEvent!] : [];
  }

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return mockProfiles[userId] ?? UserProfile(userId: userId ?? 'u1', displayName: 'User $userId');
  }

  @override
  Future<void> updateEventResponseAsync(
    String bandId,
    String eventId,
    String userId,
    String status, {
    String? comment,
  }) async {}

  @override
  Future<Map<String, dynamic>> triggerEventReminderAsync(
    String bandId,
    String eventId,
    String reminderType,
  ) async {
    lastTriggerReminderType = reminderType;
    return {
      'status': 'completed',
      'successCount': 3,
      'failureCount': 0,
      'attemptedCount': 3,
    };
  }

  String? lastTriggerReminderType;
}

class PersistedEventFirebaseService extends MockEventDetailsFirebaseService {
  @override
  Future<void> lockBandEventAsync(String bandId, String eventId) async {
    await super.lockBandEventAsync(bandId, eventId);
    mockEvent = BandEvent.fromJson({
      ...mockEvent!.toJson(),
      'isLocked': true,
    }, eventId);
  }

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async =>
      {'band_1': 'QA Band'};

  @override
  Future<String?> getUserBandRoleAsync(String bandId, String userId) async =>
      'Leader';

  @override
  Stream<List<BandEvent>> subscribeToBandEvents(String bandId) =>
      Stream.value([mockEvent!]);
}

class MockEventDetailsAppState extends AppState {
  final MockEventDetailsFirebaseService mockFirebase;
  final String? testUserId;

  MockEventDetailsAppState(this.mockFirebase, {this.testUserId = 'user_1'});

  @override
  FirebaseService get firebaseService => mockFirebase;

  @override
  String? get currentUserId => testUserId;

  @override
  UserProfile? get currentUserProfile => UserProfile(
        userId: testUserId ?? 'user_1',
        displayName: 'Alex',
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  BandEvent createTestBandEvent({
    required String title,
    String createdBy = 'leader_1',
    String location = 'Main Stage',
    String venue = '',
    String description = 'Event description',
    Map<String, EventResponse> responses = const {},
  }) {
    return BandEvent(
      id: 'evt_1',
      title: title,
      description: description,
      eventType: 'Concert',
      location: location,
      venue: venue,
      startDateTime: '2027-09-16T19:00:00Z',
      endDateTime: '2027-09-16T21:00:00Z',
      additionalNotes: '',
      createdBy: createdBy,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      requireResponse: true,
      responses: responses,
    );
  }

  Widget createTestWidget({
    required BandEvent event,
    required MockEventDetailsFirebaseService mockFirebase,
    String role = 'Member',
    String currentUserId = 'user_1',
    DateTime Function()? clock,
    String? reminderNotice,
    String noticeType = 'event_reminder',
  }) {
    mockFirebase.mockEvent = event;
    mockFirebase.mockMembers = [
      BandMember(userId: currentUserId, role: role, nickname: 'Alex'),
    ];

    return ChangeNotifierProvider<AppState>(
      create: (_) => MockEventDetailsAppState(mockFirebase, testUserId: currentUserId),
      child: MaterialApp(
        home: EventDetailsPage(
          bandId: 'band_1',
          eventId: event.id ?? 'evt_1',
          initialEvent: event,
          notificationType: reminderNotice == null ? null : noticeType,
          notificationNotice: reminderNotice,
          clock: clock,
        ),
      ),
    );
  }

  for (final minutes in [20, 40, 84 * 60]) {
    testWidgets('Open invitation follows live RSVP stages and closes at $minutes minutes', (tester) async {
      final start = DateTime.utc(2027, 1, 1);
      final first = minutes == 20 ? 10 : minutes == 40 ? 20 : 48 * 60;
      final last = minutes == 20 ? 15 : minutes == 40 ? 30 : 72 * 60;
      final atFirst = start.add(Duration(minutes: first));
      final atLast = start.add(Duration(minutes: last));
      final close = start.add(Duration(minutes: minutes));
      var now = atFirst.subtract(const Duration(seconds: 9));
      final event = BandEvent.fromJson({
        'title': 'Two sets', 'startDateTime': '2027-01-08T19:00:00Z',
        'endDateTime': '2027-01-09T21:00:00Z',
        'createdAt': start.millisecondsSinceEpoch, 'requireResponse': true,
        'rsvpTimeline': BandEvent.shortTimelines[minutes] ?? BandEvent.stagedRsvpTimeline,
        'rehearsals': [
          {'id':'first', 'date':'2027-01-08', 'startTime':'19:00', 'endTime':'21:00'},
          {'id':'second', 'date':'2027-01-09', 'startTime':'19:00', 'endTime':'21:00'},
        ],
        'ScheduleResponses': {
          'first': {'user_1': {'status':'YES', 'timestamp':start.toIso8601String()}},
        },
      }, 'evt_1');
      await tester.pumpWidget(createTestWidget(
        event: event, mockFirebase: MockEventDetailsFirebaseService(), clock: () => now,
        noticeType: 'event_invite', reminderNotice: 'First reminder in less than 1 min.',
      ));
      await tester.pump();
      expect(find.textContaining('First reminder in less than 1 min.'), findsOneWidget);
      now = atFirst;
      await tester.pump(const Duration(seconds: 9));
      final untilLast = minutes > 40 ? '24h' : '${last-first}m';
      expect(find.textContaining('Final reminder in $untilLast.'), findsOneWidget);
      expect(find.textContaining('First reminder in'), findsNothing);
      now = atFirst.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      final remaining = minutes > 40 ? '35h 59m' : '${minutes-first-1}m';
      expect(find.textContaining('RSVP closes in $remaining.'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      now = atLast;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.textContaining('Final reminder in'), findsNothing);
      expect(find.textContaining('look for a substitute'), findsOneWidget);
      now = close;
      await tester.pump(const Duration(minutes: 1));
      expect(find.textContaining('look for a substitute'), findsNothing);
      expect(find.text('Response deadline passed'), findsOneWidget);
    });
  }

  for (final pending in [true, false]) {
    testWidgets('Reminder notice depends on remaining scheduled answers (pending: $pending)', (tester) async {
      final published = DateTime.utc(2027, 1, 1);
      const notice = 'Please respond before the final reminder. Final reminder in 23h. RSVP closes in 35h.';
      final event = BandEvent.fromJson({
        'title': 'Two sets',
        'startDateTime': '2027-01-08T19:00:00Z',
        'endDateTime': '2027-01-09T21:00:00Z',
        'createdAt': published.millisecondsSinceEpoch,
        'requireResponse': true,
        'rsvpTimeline': BandEvent.stagedRsvpTimeline,
        'rehearsals': [
          {'id':'set1', 'date':'2027-01-08', 'startTime':'19:00', 'endTime':'21:00'},
          {'id':'set2', 'date':'2027-01-09', 'startTime':'19:00', 'endTime':'21:00'},
        ],
        'ScheduleResponses': {
          'set1': {'user_1': {'status':'YES', 'timestamp':published.toIso8601String()}},
          if (!pending) 'set2': {'user_1': {'status':'Uncertain', 'timestamp':published.toIso8601String()}},
        },
      }, 'evt_1');
      await tester.pumpWidget(createTestWidget(
        event: event, mockFirebase: MockEventDetailsFirebaseService(),
        clock: () => published.add(const Duration(hours: 49)), reminderNotice: notice,
      ));
      await tester.pump();
      expect(find.text(notice), pending ? findsOneWidget : findsNothing);
    });
  }

  for (final (creator, second, showMyRsvp) in [
    ('user_1', 'YES', false),
    ('user_1', 'Uncertain', true),
    ('user_1', null, true),
    ('other', 'YES', true),
  ]) {
    testWidgets('Manager My RSVP for creator $creator and last answer $second', (tester) async {
      tester.view.physicalSize = const Size(430, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime.utc(2027, 1, 1);
      final event = BandEvent.fromJson({
        'title': 'Two dates',
        'createdBy': creator,
        'startDateTime': '2027-01-08T19:00:00Z',
        'endDateTime': '2027-01-09T21:00:00Z',
        'createdAt': now.millisecondsSinceEpoch,
        'requireResponse': true,
        'rehearsals': [
          {'id':'first', 'date':'2027-01-08', 'startTime':'19:00', 'endTime':'21:00'},
          {'id':'second', 'date':'2027-01-09', 'startTime':'19:00', 'endTime':'21:00'},
        ],
        'Responses': {'user_1': {'status':'YES', 'timestamp':now.toIso8601String()}},
        'ScheduleResponses': {
          'first': {'user_1': {'status':'YES', 'timestamp':now.toIso8601String()}},
          if (second != null) 'second': {'user_1': {'status':second, 'timestamp':now.toIso8601String()}},
        },
      }, 'evt_1');
      await tester.pumpWidget(createTestWidget(
        event: event, mockFirebase: MockEventDetailsFirebaseService(), role: 'Leader', clock: () => now,
      ));
      await pumpUiTransitions(tester);
      expect(find.text('My RSVP'), showMyRsvp ? findsOneWidget : findsNothing);
      expect(find.text('RSVP RESULTS'), findsOneWidget);
      expect(find.text('Finalize Event'), findsOneWidget);
      expect(find.text('Edit Event(s)'), findsOneWidget);
    });
  }

  testWidgets('Admin switches between one result card per part and My RSVP at 320 px', (tester) async {
    tester.view.physicalSize = const Size(320, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final now = DateTime.utc(2030, 1, 1);
    final event = BandEvent.fromJson({
      'title': 'Winter concert',
      'createdBy': 'other',
      'startDateTime': '2030-01-08T10:00:00Z',
      'endDateTime': '2030-01-08T22:00:00Z',
      'createdAt': now.millisecondsSinceEpoch,
      'requireResponse': true,
      'rehearsals': [
        {'id': 'show', 'date': '2030-01-08', 'type': 'Concert', 'startTime': '19:00', 'endTime': '22:00'},
        {'id': 'practice', 'title': 'Rehearsal 1', 'type': 'Rehearsal',
         'date': '2030-01-08', 'startTime': '10:00', 'endTime': '12:00',
         'venue': 'West Hall', 'location': 'West Street 7', 'description': 'Bring scores.'},
      ],
      'ScheduleResponses': {
        'practice': {'user_1': {'status': 'YES', 'timestamp': now.toIso8601String()}},
      },
    }, 'evt_1');
    await tester.pumpWidget(createTestWidget(
      event: event, mockFirebase: MockEventDetailsFirebaseService(), role: 'Admin', clock: () => now,
    ));
    await pumpUiTransitions(tester);

    Future<void> tap(String label) async {
      final target = find.text(label);
      // The header can be outside the ListView cache after expanding a group.
      if (target.evaluate().isEmpty) {
        await tester.scrollUntilVisible(target, -180, scrollable: find.byType(Scrollable).first);
      }
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pump();
      await tester.tap(target);
      await pumpUiTransitions(tester);
    }

    expect(find.textContaining(RegExp(r'^EVENT \d+')), findsNothing);
    expect(find.text('Rehearsal 1'), findsOneWidget);
    expect(find.text('Rehearsal'), findsOneWidget);
    expect(find.text('Concert'), findsOneWidget);
    expect(find.text('West Hall · West Street 7'), findsOneWidget);
    expect(find.text('Event Description / Details'), findsOneWidget);
    expect(find.text('Bring scores.'), findsNothing);
    expect(tester.getTopLeft(find.textContaining('10:00 - 12:00')).dy,
        lessThan(tester.getTopLeft(find.textContaining('19:00 - 22:00')).dy));
    await tap('Event Description / Details');
    await tap('YES (1)');
    expect(find.text('Bring scores.'), findsOneWidget);
    expect(find.text('YES Respondents (1)'), findsOneWidget);
    await tap('My RSVP');
    expect(find.text('YES Respondents (1)'), findsNothing);
    expect(find.text('Rehearsal 1'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('show')), matching: find.text('Save RSVP')),
        findsOneWidget);
    await tap('Back to RSVP Results');
    expect(find.text('Save RSVP'), findsNothing);
    expect(find.text('YES Respondents (1)'), findsOneWidget);
    expect(find.text('Bring scores.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scenario in ['member', 'leader', 'answered', 'removed']) {
    testWidgets('Map preview to Band Room keeps the selected date ($scenario)', (tester) async {
      tester.view.physicalSize = const Size(360, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      String date(int day) =>
          now.add(Duration(days: day)).toIso8601String().split('T').first;
      final leader = scenario == 'leader';
      final uid = leader ? 'leader_1' : 'user_1';
      final reply = {uid: {'status': 'YES', 'timestamp': now.toIso8601String()}};
      final service = MockEventDetailsFirebaseService()
        ..mockMembers = [BandMember(userId: uid, role: leader ? 'Leader' : 'Member')]
        ..mockEvent = BandEvent.fromJson({
          'title': 'Winter stage',
          'createdBy': 'leader_1',
          'startDateTime': '${date(7)}T19:00:00',
          'endDateTime': '${date(8)}T15:30:00',
          'requireResponse': true,
          'rehearsals': [
            {'id': 'west', 'title': 'Opening', 'date': date(7), 'startTime': '19:00'},
            if (scenario != 'removed')
              {'id': 'east', 'title': 'Finale', 'date': date(8), 'startTime': '14:00'},
          ],
          'ScheduleResponses': {
            if (leader) 'west': reply,
            if (leader || scenario == 'answered') 'east': reply,
          },
        }, 'evt_1');
      final state = MockEventDetailsAppState(service, testUserId: uid);
      final pin = MapEventItem(
        mapItemId: 'event:private:band_1:evt_1:east',
        eventId: 'evt_1', bandId: 'band_1', bandName: 'Test Band',
        source: 'band_event', title: 'Winter stage', schedulePartId: 'east',
        schedulePartTitle: 'Finale', eventType: 'Concert', date: date(8),
        startTime: '14:00', endTime: '15:30', venue: 'East Hall',
        location: 'East Road 12', description: 'Bring the blue folder.',
      );
      await tester.pumpWidget(ChangeNotifierProvider<AppState>(
        create: (_) => state,
        child: MaterialApp(home: Scaffold(
          body: MapPinDetailsCard(gig: pin.toSubRequest(), appState: state),
        )),
      ));
      await tester.pumpAndSettle();
      void checkPreview() {
        expect(find.text('Winter stage: Finale'), findsOneWidget);
        expect(find.textContaining('East Hall'), findsOneWidget);
        expect(find.textContaining('East Road 12'), findsOneWidget);
        expect(find.text('Bring the blue folder.'), findsOneWidget);
        expect(find.textContaining('14:00'), findsOneWidget);
        expect(find.textContaining('15:30'), findsOneWidget);
        expect(find.textContaining('RSVP'), findsNothing);
        expect(find.byType(Dialog), findsNothing);
      }
      checkPreview();
      await tester.tap(find.text('View Event Details'));
      await tester.pumpAndSettle();
      checkPreview();
      await tester.tap(find.text('Open in Band Room'));
      await pumpUiTransitions(tester);
      expect(find.byType(EventDetailsPage), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
      if (scenario == 'member') {
        expect(find.descendant(
          of: find.byKey(const ValueKey('east')), matching: find.text('Save RSVP'),
        ), findsOneWidget);
      } else {
        expect(find.text('Save RSVP'), findsNothing);
      }
      if (leader) {
        expect(find.text('YES'), findsNothing);
        expect(find.text('RSVP RESULTS'), findsOneWidget);
        expect(find.text('View RSVP Results'), findsNothing);
        expect(find.byType(EventResultsPage), findsOneWidget);
        expect(find.textContaining('RSVP needed'), findsNothing);
      } else {
        expect(find.text('RSVP needed'), findsWidgets);
      }
    });
  }

  group('EventDetailsPage RSVP Display Tests', () {
    testWidgets('A staged direct RSVP displays the saved reply at closure', (tester) async {
      final published = DateTime.utc(2027, 1, 1);
      final deadline = published.add(const Duration(hours: 84));
      var now = deadline.subtract(const Duration(milliseconds: 1));
      final event = BandEvent.fromJson({
        'title': 'Single performance',
        'startDateTime': '2027-01-08T19:00:00Z',
        'endDateTime': '2027-01-08T21:00:00Z',
        'createdAt': published.millisecondsSinceEpoch,
        'requireResponse': true,
        'rsvpTimeline': BandEvent.stagedRsvpTimeline,
        'Responses': {
          'user_1': {'status':'YES', 'timestamp':published.toIso8601String()},
        },
      }, 'evt_1');
      await tester.pumpWidget(createTestWidget(
        event: event, mockFirebase: MockEventDetailsFirebaseService(), clock: () => now,
      ));
      await tester.pump();
      await tester.tap(find.text('NO'));
      await tester.pump();

      now = deadline;
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Response deadline passed'), findsOneWidget);
      expect(find.text('YES'), findsOneWidget);
      expect(find.text('NO'), findsNothing);
      expect(find.text('Save RSVP'), findsNothing);
    });

    testWidgets('One answered date stays visible when staged RSVP closes for both dates', (tester) async {
      final published = DateTime.utc(2027, 1, 1);
      final deadline = published.add(const Duration(hours: 84));
      var now = deadline.subtract(const Duration(milliseconds: 1));
      final event = BandEvent.fromJson({
        'title': 'Two dates',
        'startDateTime': '2027-01-08T19:00:00Z',
        'endDateTime': '2027-01-09T21:00:00Z',
        'createdAt': published.millisecondsSinceEpoch,
        'requireResponse': true,
        'rsvpTimeline': BandEvent.stagedRsvpTimeline,
        'rehearsals': [
          {'id':'first_show', 'title':'Opening', 'date':'2027-01-08', 'startTime':'19:00'},
          {'id':'last_show', 'title':'Closing', 'date':'2027-01-09', 'startTime':'19:00'},
        ],
        'ScheduleResponses': {
          'first_show': {'user_1': {'status':'YES', 'timestamp':published.toIso8601String()}},
        },
      }, 'evt_1');
      await tester.pumpWidget(createTestWidget(
        event: event, mockFirebase: MockEventDetailsFirebaseService(), clock: () => now,
      ));
      // Load the stream before advancing the controlled clock.
      await tester.pump();
      expect(find.text('RSVP needed'), findsOneWidget);
      expect(find.text('Response deadline passed'), findsNothing);

      now = deadline;
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Response deadline passed'), findsOneWidget);
      expect(find.text('RSVP needed'), findsNothing);
      expect(find.text('Save RSVP'), findsNothing);
      expect(find.text('YES'), findsWidgets);
    });

    testWidgets('1. Reflects Yes response when status is "Yes" in responses', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      final event = createTestBandEvent(
        title: 'Torsdagskul',
        responses: {
          'user_1': EventResponse(
            status: 'Yes',
            timestamp: DateTime.now(),
          ),
        },
      );

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('”Torsdagskul”'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'CustomTopBar' && (w as dynamic).title == 'Event Details',
        ),
        findsOneWidget,
      );
      expect(find.text('EVENT DETAILS'), findsNothing);
      expect(find.text('YOUR RESPONSE'), findsOneWidget);
      expect(find.text('YES'), findsOneWidget);

      // Verify that YES button is rendered with success styling (selected)
      final yesContainer = tester.widget<Container>(
        find.ancestor(
          of: find.text('YES'),
          matching: find.byType(Container),
        ).first,
      );
      final boxDecoration = yesContainer.decoration as BoxDecoration;
      final borderColor = (boxDecoration.border as Border).top.color;
      // AppTheme.success is selected border color
      expect(borderColor, equals(const Color(0xFF2ECC71)));
    });

    testWidgets('2. Reflects Uncertain response and displays comment', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      final event = createTestBandEvent(
        title: 'Torsdagskul',
        responses: {
          'user_1': EventResponse(
            status: 'Uncertain',
            comment: 'Might be late',
            timestamp: DateTime.now(),
          ),
        },
      );

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('WHY ARE YOU UNCERTAIN? (mandatory)'), findsOneWidget);
      expect(find.text('Might be late'), findsOneWidget);
    });

    testWidgets('3. Reminder Settings buttons are removed from Event Overview', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final mockFb = MockEventDetailsFirebaseService();
      final event = createTestBandEvent(title: 'Stockholm Gig');

      await tester.pumpWidget(createTestWidget(
        event: event,
        mockFirebase: mockFb,
        role: 'Leader',
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('REMINDER SETTINGS'), findsNothing);
      expect(find.text('Trigger 24h Reminder'), findsNothing);
      expect(find.text('Trigger 48h Reminder'), findsNothing);
      expect(find.text('Trigger 72h Reminder'), findsNothing);
      expect(find.text('Trigger Final Reminder'), findsNothing);
    });

    testWidgets('4. Legacy event displays the full details in order', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      mockFb.mockBand = Band(id: 'band_1', name: 'The Rolling Beats');
      final event = createTestBandEvent(
        title: 'Summer Tour Kickoff',
        location: 'Arena Road 12',
        venue: 'Central Arena',
        description: 'Important rehearsal before summer gig.',
      );

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('EVENT SCHEDULE ('), findsNothing);
      expect(find.textContaining('for ALL parts'), findsNothing);
      expect(find.text('Open in Google Maps'), findsOneWidget);
      final fields = [
        find.text('The Rolling Beats'),
        find.text('”Summer Tour Kickoff”'),
        find.text('Event Type: Concert'),
        find.textContaining('Date & Time:'),
        find.text('Central Arena · Arena Road 12'),
        find.text('Event Description / Details'),
        find.text('Important rehearsal before summer gig.'),
      ];
      for (final field in fields) {
        expect(field, findsOneWidget);
      }
      for (var index = 1; index < fields.length; index++) {
        expect(tester.getTopLeft(fields[index]).dy,
            greaterThan(tester.getTopLeft(fields[index - 1]).dy));
      }
    });

    testWidgets('5. Header falls back to "Band" if band name is missing or empty', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      mockFb.mockBand = null;
      final event = createTestBandEvent(title: 'Local Jam');

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Band'), findsOneWidget);
      expect(find.text('”Local Jam”'), findsOneWidget);
    });

    testWidgets('6. Attendance breakdown is completely removed from Event Details', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      final event = createTestBandEvent(
        title: 'Album Recording',
        responses: {
          'user_1': EventResponse(status: 'Yes', timestamp: DateTime.now()),
          'user_2': EventResponse(status: 'No', timestamp: DateTime.now()),
          'user_3': EventResponse(status: 'Uncertain', comment: 'Flu', timestamp: DateTime.now()),
        },
      );

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pump(const Duration(milliseconds: 300));

      // Attendance breakdown heading and pills must not exist
      expect(find.text('ATTENDANCE RESPONSES'), findsNothing);
      expect(find.textContaining('YES ('), findsNothing);
      expect(find.textContaining('NO ('), findsNothing);
      expect(find.textContaining('UNCERTAIN ('), findsNothing);
      expect(find.textContaining('NO ANSWER ('), findsNothing);
    });

    testWidgets('7. Non-creator cannot see Event Creator Actions or View RSVP Results', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      final event = createTestBandEvent(
        title: 'Private Event',
        createdBy: 'actual_creator_456',
      );

      await tester.pumpWidget(createTestWidget(
        event: event,
        mockFirebase: mockFb,
        currentUserId: 'different_user_123',
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('EVENT CREATOR ACTIONS'), findsNothing);
      expect(find.text('View RSVP Results'), findsNothing);
      expect(find.text('Edit Event(s)'), findsNothing);
      expect(find.text('Finalize Event'), findsNothing);
      expect(find.text('Find Substitute(s)'), findsNothing);
      expect(find.text('Delete Event'), findsNothing);
    });

    testWidgets('8. Current Leader can open RSVP Results and still finalize the exact event', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final mockFb = MockEventDetailsFirebaseService();
      final event = createTestBandEvent(
        title: 'Festival Headliner',
        createdBy: 'creator_789',
      );

      await tester.pumpWidget(createTestWidget(
        event: event,
        mockFirebase: mockFb,
        currentUserId: 'creator_789',
        role: 'Leader',
      ));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('BAND MANAGER ACTIONS'), findsOneWidget);
      expect(find.text('View RSVP Results'), findsNothing);
      expect(find.text('RSVP RESULTS'), findsOneWidget);
      expect(find.text('Save RSVP'), findsNothing);
      expect(find.text('Edit Event(s)'), findsOneWidget);
      expect(find.text('Finalize Event'), findsOneWidget);
      expect(find.text('Find Substitute(s)'), findsOneWidget);

      await pumpUiTransitions(tester);
      final results = tester.widget<EventResultsPage>(find.byType(EventResultsPage));
      expect(results.embedded, isTrue);
      expect(results.eventId, event.id);
      expect(find.textContaining('YES ('), findsOneWidget);
      await tester.ensureVisible(find.text('My RSVP'));
      await tester.tap(find.text('My RSVP'));
      await tester.pump();
      expect(find.text('Save RSVP'), findsOneWidget);
      await tester.tap(find.text('My RSVP'));
      await tester.pump();
      expect(find.text('Save RSVP'), findsNothing);
      final finalize = find.text('Finalize Event');
      final delete = find.text('Delete Event');
      expect(tester.getTopLeft(delete).dy, greaterThan(tester.getBottomLeft(finalize).dy));
      await tester.ensureVisible(finalize);
      await tester.tap(finalize);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Finalize Event?'), findsOneWidget);
      expect(mockFb.lockedEvents, isEmpty);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Finalize Event'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(mockFb.lockedEvents, [('band_1', 'evt_1')]);
      expect(find.text('Create Event Chat?'), findsOneWidget);
      await tester.tap(find.text('No thanks'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Event finalized. RSVPs are locked.'), findsOneWidget);

      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pump(const Duration(milliseconds: 350));
      final confirmDelete = find.byType(AlertDialog);
      expect(find.descendant(of: confirmDelete, matching: delete), findsOneWidget);
      expect(mockFb.deletedEvents, isEmpty);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(mockFb.deletedEvents, isEmpty);
      await tester.tap(delete);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(mockFb.deletedEvents, [('band_1', 'evt_1')]);
    });

    for (final scenario in ['single-date', 'multi-date', 'legacy']) {
      testWidgets(
        'Finalizing and reopening a $scenario '
        'event shows its saved details in both views',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final isMultiDate = scenario == 'multi-date';
          final isLegacy = scenario == 'legacy';
          final start = DateTime.now().add(const Duration(days: 10));
          final end = start.add(const Duration(days: 1, hours: 2));
          final first = EventRehearsal(
            id: 'first-show',
            title: isMultiDate ? 'Opening concert' : 'Festival Series',
            date: start.toIso8601String(),
            startTime: '19:00',
            endTime: '21:00',
            type: 'Concert',
            venue: 'West Hall',
            location: 'West Street 7',
            description: 'First-show sound check',
          );
          final second = EventRehearsal(
            id: 'second-show',
            title: 'Closing concert',
            date: end.toIso8601String(),
            startTime: '17:00',
            endTime: '19:00',
            type: 'Concert',
            venue: 'East Hall',
            location: 'East Road 12',
            description: 'Second-show stage instructions',
          );
          final event = BandEvent(
            id: 'evt_1',
            title: 'Festival Series',
            payment: isLegacy ? null : BandEventPayment(
              amount: 1500, details: isMultiDate ? 'Travel included' : '',
            ),
            createdBy: 'user_1',
            createdAt: 0,
            updatedAt: 0,
            startDateTime: start.toIso8601String(),
            endDateTime: end.toIso8601String(),
            eventType: 'Concert',
            additionalNotes: '',
            requireResponse: true,
            venue: isLegacy ? '' : (isMultiDate ? 'Festival Grounds' : first.venue),
            location: isLegacy ? '' : (isMultiDate ? 'Festival Avenue 1' : first.location),
            description: isLegacy ? 'Saved legacy description' : (isMultiDate
                ? 'Information for the whole festival'
                : first.description),
            rehearsals: [if (isMultiDate) second, if (!isLegacy) first],
          );
          final service = PersistedEventFirebaseService()
            ..ownBandMusicalRole = 'Bandleader';
          Future<void> pumpRoute() async {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 350));
          }
          await tester.pumpWidget(createTestWidget(
            event: event,
            mockFirebase: service,
            role: 'Leader',
          ));
          await pumpRoute();
          final finalize = find.text('Finalize Event');
          await tester.ensureVisible(finalize);
          await tester.tap(finalize);
          await pumpRoute();
          await tester.tap(find.widgetWithText(ElevatedButton, 'Finalize Event'));
          await pumpRoute();
          await tester.tap(find.text('No thanks'));
          await pumpRoute();

          expect(service.lockedEvents, [('band_1', 'evt_1')]);
          expect(service.mockEvent!.isLocked, isTrue);
          expect(service.mockEvent!.rehearsals.map((item) => item.toJson()),
              event.rehearsals.map((item) => item.toJson()));

          Future<void> expectDetails({required bool onEventDetails}) async {
            expect(find.text('Payment: 1,500 SEK (for all parts of this event)'),
                isLegacy ? findsNothing : findsOneWidget);
            expect(find.text('Payment Details'), isMultiDate ? findsOneWidget : findsNothing);
            Future<void> expectOccurrence(EventRehearsal item, EventRehearsal other) async {
              final card = onEventDetails
                  ? find.byKey(ValueKey<(String, Object?)>(('result', item.id)))
                  : find.byKey(ValueKey(item.id));
              expect(card, findsOneWidget);
              expect(find.textContaining(RegExp(r'^EVENT \d+')), findsNothing);
              expect(find.descendant(of: card, matching: find.text('Bandleader')), findsNothing);
              expect(find.descendant(of: card, matching: find.text(item.type)), findsOneWidget);
              if (item.title != event.title) expect(find.text(item.title), findsOneWidget);
              expect(find.textContaining('${item.startTime} - ${item.endTime}'), findsOneWidget);
              expect(find.text(item.description), findsNothing);
              final toggle = find.descendant(of: card, matching: find.text('Event Description / Details'));
              await tester.ensureVisible(toggle);
              await tester.pump();
              await tester.tap(toggle);
              await pumpRoute();
              for (final value in [
                '${item.venue} · ${item.location}',
                item.description,
              ]) {
                expect(find.descendant(of: card, matching: find.text(value)), findsOneWidget);
                expect(find.text(value), findsOneWidget);
              }
              for (final value in [other.venue, other.location, other.description]) {
                expect(find.descendant(of: card, matching: find.textContaining(value)), findsNothing);
              }
            }

            if (isLegacy) {
              expect(find.text('Saved legacy description'), findsOneWidget);
              expect(find.textContaining(RegExp(r'^(Venue|Address):')), findsNothing);
              return;
            }
            if (isMultiDate) {
              expect(find.text('Festival Grounds · Festival Avenue 1'), findsOneWidget);
              expect(find.text('Information for the whole festival'), findsOneWidget);
              await expectOccurrence(second, first);
            }
            await expectOccurrence(first, second);
          }

          // Dispose the first route and reopen from the saved list, as on reload.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpWidget(ChangeNotifierProvider<AppState>(
            create: (_) => MockEventDetailsAppState(service),
            child: const MaterialApp(home: ManageEventsScreen()),
          ));
          await pumpRoute();
          await tester.tap(find.text('UPCOMING (Finalized)'));
          await pumpRoute();

          await tester.tap(find.text('”Festival Series”'));
          await pumpRoute();
          expect(find.byType(EventResultsPage), findsOneWidget);
          await expectDetails(onEventDetails: false);
          Navigator.of(tester.element(find.byType(EventResultsPage))).pop();
          await pumpRoute();

          await tester.tap(find.text('Event Details'));
          // The embedded results mount after the manager check and load their
          // own authorized event, roster and profiles.
          await pumpUiTransitions(tester);
          expect(find.byType(EventResultsPage), findsOneWidget);
          expect(find.text('Event Finalized'), findsOneWidget);
          expect(find.text('Edit Event(s)'), findsNothing);
          expect(find.text('Edit Event Series'), findsNothing);
          expect(find.text('Re-open RSVPs / Unlock'), findsOneWidget);
          expect(find.text('Find Substitute(s)'), findsNothing);
          await expectDetails(onEventDetails: true);
          if (isMultiDate) {
            expect(find.text('Travel included'), findsNothing);
            await tester.ensureVisible(find.text('Payment Details'));
            await tester.tap(find.text('Payment Details'));
            await pumpRoute();
            expect(find.text('Travel included'), findsOneWidget);
            await tester.tap(find.text('Close'));
            await pumpRoute();
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('9. 320 px screen width renders without overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final mockFb = MockEventDetailsFirebaseService();
      mockFb.mockBand = Band(id: 'band_1', name: 'Very Long Symphonic Orchestra Band Name');
      final event = createTestBandEvent(
        title: 'Massive Summer Festival Rehearsal Series Kickoff',
        location: 'Extremely Long Venue Location Address, Sweden',
        description: 'Detailed description with many words to test wrapping.',
        createdBy: 'creator_789',
      );

      await tester.pumpWidget(createTestWidget(
        event: event,
        mockFirebase: mockFb,
        currentUserId: 'creator_789',
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('10. Multi-part events: no EVENT SCHEDULE badge in overview header, schedule part cards render and function', (tester) async {
      final mockFb = MockEventDetailsFirebaseService();
      mockFb.mockBand = Band(id: 'band_1', name: 'Multi Band');
      mockFb.ownBandMusicalRole = 'Trumpet';
      final event = BandEvent(
        id: 'evt_multi',
        title: 'Tour 2026',
        description: 'Multi event series',
        eventType: 'Concert',
        location: 'Venue A',
        startDateTime: '2026-09-16T19:00:00Z',
        endDateTime: '2026-09-16T21:00:00Z',
        additionalNotes: '',
        createdBy: 'leader_1',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        requireResponse: true,
        rehearsals: [
          EventRehearsal(
            id: 'reh_1',
            date: '2026-09-17',
            startTime: '18:00',
            endTime: '20:00',
            location: 'Testgatan 12, Stockholm',
            venue: 'Venue B',
            description: 'Bring a stand.',
            type: 'Rehearsal',
            title: 'Rehearsal 1',
          ),
          EventRehearsal(
            id: 'reh_2',
            date: '2026-09-18',
            startTime: '19:00',
            endTime: '22:00',
            location: 'Demovägen 34, Uppsala',
            venue: 'Venue C',
            description: 'Use the side door.',
            type: 'Gig',
            title: 'Live Gig',
          ),
        ],
      );

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pump(const Duration(milliseconds: 300));

      // Header overview has Band name and quoted title
      expect(find.text('Multi Band'), findsOneWidget);
      expect(find.text('”Tour 2026”'), findsOneWidget);

      // No Event Type and no EVENT SCHEDULE badge in overview header
      expect(find.textContaining('EVENT SCHEDULE ('), findsNothing);

      // Schedule cards still render further down
      expect(find.text('EVENT 1'), findsNothing);
      expect(find.text('EVENT 1 · Rehearsal 1'), findsOneWidget);
      expect(find.text('EVENT 2'), findsNothing);
      expect(find.text('EVENT 2 · Live Gig'), findsOneWidget);
      expect(find.text('Rehearsal'), findsOneWidget);
      expect(find.text('Thursday, September 17, 2026 • 18:00 - 20:00'),
          findsOneWidget);
      expect(find.text('Friday, September 18, 2026 • 19:00 - 22:00'),
          findsOneWidget);
      expect(find.textContaining('Event Type:'), findsNothing);
      expect(find.textContaining('Date & Time:'), findsNothing);
      final details = tester.widgetList<CompactRecipientDetails>(
        find.byType(CompactRecipientDetails),
      ).toList();
      expect(details.map((item) => item.roleOrInstrument), everyElement(isNull));
      expect(details.map((item) => item.venueAddress), [
        'Venue B · Testgatan 12, Stockholm',
        'Venue C · Demovägen 34, Uppsala',
      ]);
      expect(details.map((item) => item.description), [
        'Bring a stand.',
        'Use the side door.',
      ]);
      expect(details.every((item) => item.paymentStatus == null && item.payment == null), isTrue);
      expect(find.text('Multi event series'), findsNothing);
    });
  });
}
