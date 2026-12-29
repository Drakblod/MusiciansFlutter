import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/widgets/rsvp_reminder_dialog.dart';

class MockRsvpFirebaseService extends FirebaseService {
  String? lastBandId;
  String? lastEventId;
  String? lastUserId;
  String? lastStatus;
  String? lastComment;
  String? lastScheduleItemId;
  int mainResponseWrites = 0;

  @override
  Future<void> updateEventResponseAsync(
    String bandId,
    String eventId,
    String userId,
    String status, {
    String? comment,
  }) async {
    mainResponseWrites++;
    lastBandId = bandId;
    lastEventId = eventId;
    lastUserId = userId;
    lastStatus = status;
    lastComment = comment;
  }

  @override
  Future<void> updateScheduleItemResponseAsync(
    String bandId,
    String eventId,
    String scheduleItemId,
    String userId,
    String status, {
    String? uncertainReason,
  }) async {
    lastBandId = bandId;
    lastEventId = eventId;
    lastScheduleItemId = scheduleItemId;
    lastUserId = userId;
    lastStatus = status;
    lastComment = uncertainReason;
  }
}

class MockRsvpAppState extends AppState {
  final MockRsvpFirebaseService mockFirebase;

  MockRsvpAppState(this.mockFirebase);

  @override
  FirebaseService get firebaseService => mockFirebase;

  @override
  String? get currentUserId => 'user_me';

  @override
  UserProfile? get currentUserProfile => UserProfile(
        userId: 'user_me',
        displayName: 'Test User',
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

  BandEvent createTestEvent({
    String id = 'evt_100',
    String title = 'Summer Festival Gig',
    String location = 'Stockholm Stage',
    String description = 'Main festival stage performance',
    String startDateTime = '2026-09-20T19:00:00Z',
    String endDateTime = '2026-09-20T22:00:00Z',
    List<EventRehearsal> rehearsals = const [],
    Map<String, EventResponse> responses = const {},
    int? rsvpDeadline,
    DateTime? publishedAt,
    BandEventPayment? payment,
  }) {
    return BandEvent(
      id: id,
      title: title,
      description: description,
      eventType: 'Concert',
      payment: payment,
      location: location,
      startDateTime: startDateTime,
      endDateTime: endDateTime,
      additionalNotes: '',
      createdBy: 'leader_1',
      createdAt: publishedAt?.millisecondsSinceEpoch ??
          DateTime.now().millisecondsSinceEpoch - (2 * 3600 * 1000),
      rsvpTimeline: publishedAt == null ? null : BandEvent.stagedRsvpTimeline,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      requireResponse: true,
      rsvpDeadline: rsvpDeadline,
      rehearsals: rehearsals,
      responses: responses,
    );
  }

  Widget createTestWidget({
    required BandEvent event,
    required MockRsvpFirebaseService mockFirebase,
    String bandId = 'band_1',
    String currentUserId = 'user_me',
    VoidCallback? onResponded,
    DateTime Function()? clock,
  }) {
    return ChangeNotifierProvider<AppState>(
      create: (_) => MockRsvpAppState(mockFirebase),
      child: MaterialApp(
        home: Scaffold(
          body: RsvpReminderDialog(
            event: event,
            bandId: bandId,
            bandName: 'Demo Band',
            currentUserId: currentUserId,
            onResponded: onResponded,
            clock: clock,
          ),
        ),
      ),
    );
  }

  group('RsvpReminderDialog Tests', () {
    final gig = EventRehearsal(
      id: 'gig',
      date: '2026-12-08',
      startTime: '19:00',
      endTime: '21:00',
      venue: 'Concert Hall',
      location: 'Hall Street 12',
      description: 'Bring the printed score.',
    );
    final soundcheck = EventRehearsal(
      id: 'soundcheck',
      date: '2026-12-08',
      startTime: '17:30',
      endTime: '18:30',
      venue: 'Rehearsal Studio',
    );
    final encore = EventRehearsal(
      id: 'encore',
      date: '2026-12-10',
      startTime: '17:30',
      endTime: '20:00',
      location: 'Other Street 34',
    );

    for (final (scenario, schedule, expected) in [
      ('one item', [gig], 'December 8, 2026, 19:00–21:00'),
      ('two items on the same day', [gig, soundcheck], 'December 8, 2026'),
      ('two items on different days', [encore, gig], 'December 8–10, 2026'),
      ('legacy midnight', <EventRehearsal>[], 'Tuesday 8 December, 00:00'),
    ]) {
      testWidgets('Schedule or direct RSVP overview: $scenario', (tester) async {
        final firebase = MockRsvpFirebaseService();
        await tester.pumpWidget(createTestWidget(
          event: createTestEvent(
            startDateTime: '2026-12-08T00:00:00',
            endDateTime: '',
            rehearsals: schedule,
            rsvpDeadline: DateTime(2026, 12, 7).millisecondsSinceEpoch,
          ),
          mockFirebase: firebase,
          clock: () => DateTime(2026, 12, 6),
        ));
        await tester.pumpAndSettle();

        void expectOverview() {
          expect(find.text(expected), findsOneWidget);
          expect(find.text('Summer Festival Gig'), findsOneWidget);
          expect(find.text('Main festival stage performance'), findsNothing);
          expect(find.textContaining('Venue / Address:'), findsNothing);
          if (schedule.length > 1) {
            expect(find.text('Demo Band'), findsOneWidget);
            expect(find.textContaining('Hall Street 12'), findsNothing);
            expect(find.textContaining('Other Street 34'), findsNothing);
            expect(find.textContaining('Rehearsal Studio'), findsNothing);
            expect(find.text('Event Description / Details'), findsNothing);
            expect(find.byWidgetPredicate((widget) {
              if (widget is! Text || widget.data == null) return false;
              final label = widget.data!;
              return !label.startsWith('Recorded:') &&
                  RegExp(r'00:00|19:00|17:30').hasMatch(label);
            }), findsNothing);
          } else {
            final place = schedule.isEmpty
                ? 'Stockholm Stage'
                : 'Concert Hall · Hall Street 12';
            expect(find.text(place), findsOneWidget);
          }
        }

        expectOverview();
        expect(find.text('RSVP RECEIPT'), findsNothing);
        if (schedule.length > 1) {
          expect(find.text('View Schedule'), findsOneWidget);
          expect(find.text('YES'), findsNothing);
          expect(find.text('NO'), findsNothing);
          expect(find.text('UNCERTAIN'), findsNothing);
          expect(firebase.lastStatus, isNull);
          return;
        }
        expect(find.text('View Schedule'), findsNothing);
        await tester.tap(find.text('YES'));
        await tester.pumpAndSettle();

        expect(firebase.lastStatus, 'Yes');
        expect(firebase.lastEventId, 'evt_100');
        expect(firebase.lastUserId, 'user_me');
        expect(firebase.lastScheduleItemId, schedule.firstOrNull?.id);
        expect(firebase.mainResponseWrites, schedule.isEmpty ? 1 : 0);
        expect(find.text('RSVP RECEIPT'), findsOneWidget);
        expectOverview();
      });
    }

    testWidgets('A narrow reminder previews each date with its own details without responding',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final firebase = MockRsvpFirebaseService();
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(rehearsals: [
          encore.copyWith(title: 'Encore', description: 'Bring the keyboard.'),
          gig.copyWith(title: 'Main show'),
          soundcheck,
        ]),
        mockFirebase: firebase,
      ));
      await tester.pumpAndSettle();
      expect(find.text('December 8–10, 2026'), findsOneWidget);
      expect(find.text('View Schedule'), findsOneWidget);
      expect(find.text('Bring the keyboard.'), findsNothing);
      await tester.tap(find.text('Show event details'));
      await tester.pumpAndSettle();

      final reminder = find.byType(RsvpReminderDialog);
      final lines = tester.widgetList<Text>(
        find.descendant(of: reminder, matching: find.byType(Text)),
      ).map((text) => text.data).toList();
      final start = lines.indexOf('Event 1');
      expect(start, greaterThanOrEqualTo(0));
      expect(lines.skip(start), [
        'Event 1',
        'Rehearsal',
        'Tuesday, December 8, 2026 • 17:30 - 18:30',
        'Rehearsal Studio',
        'Event 2 · Main show',
        'Rehearsal',
        'Tuesday, December 8, 2026 • 19:00 - 21:00',
        'Concert Hall · Hall Street 12',
        'Bring the printed score.',
        'Event 3 · Encore',
        'Rehearsal',
        'Thursday, December 10, 2026 • 17:30 - 20:00',
        'Other Street 34',
        'Bring the keyboard.',
      ]);
      expect(find.text('Main festival stage performance'), findsNothing);
      expect(find.text('Stockholm Stage'), findsNothing);
      expect(find.text('YES'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Bring the keyboard.'));
      await tester.pumpAndSettle();
      expect(find.text('Bring the keyboard.').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Hide event details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hide event details'));
      await tester.pumpAndSettle();
      expect(find.text('Bring the keyboard.'), findsNothing);
      expect(find.text('View Schedule'), findsOneWidget);
      expect(firebase.lastStatus, isNull);
    });

    testWidgets('Legacy reminder shows saved times, venue and expandable description',
        (tester) async {
      final firebase = MockRsvpFirebaseService();
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(
          startDateTime: '2026-12-08T19:00:00',
          endDateTime: '2026-12-08T21:00:00',
        ),
        mockFirebase: firebase,
      ));
      await tester.pumpAndSettle();
      expect(find.text('December 8, 2026, 19:00–21:00'), findsOneWidget);
      expect(find.text('Stockholm Stage'), findsOneWidget);
      await tester.tap(find.text('Event Description / Details'));
      await tester.pumpAndSettle();
      expect(find.text('Main festival stage performance'), findsOneWidget);
      expect(firebase.lastStatus, isNull);
    });

    testWidgets('A reminder expands only the description for the current performance', (tester) async {
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(rehearsals: [gig]),
        mockFirebase: MockRsvpFirebaseService(),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Bring the printed score.'), findsNothing);
      await tester.tap(find.text('Event Description / Details'));
      await tester.pumpAndSettle();
      expect(find.text('Bring the printed score.'), findsOneWidget);
      expect(find.text('Main festival stage performance'), findsNothing);
      await tester.tap(find.text('Hide description'));
      await tester.pumpAndSettle();
      expect(find.text('Bring the printed score.'), findsNothing);
    });

    testWidgets('A single performance can show a venue without a street address',
        (tester) async {
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(rehearsals: [soundcheck]),
        mockFirebase: MockRsvpFirebaseService(),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Rehearsal Studio'), findsOneWidget);
      expect(find.text('December 8, 2026, 17:30–18:30'), findsOneWidget);
    });

    testWidgets('An open reminder switches to the expired label at its deadline', (tester) async {
      final deadline = DateTime.utc(2026, 9, 18, 12);
      var now = deadline.subtract(const Duration(milliseconds: 1));
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(rsvpDeadline: deadline.millisecondsSinceEpoch),
        mockFirebase: MockRsvpFirebaseService(),
        clock: () => now,
      ));
      expect(find.textContaining('Less than 1 min', findRichText: true), findsOneWidget);
      expect(find.text('Response deadline passed'), findsNothing);

      now = deadline;
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Response deadline passed'), findsOneWidget);
      expect(find.textContaining('Time left', findRichText: true), findsNothing);

      now = deadline.add(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('Response deadline passed'), findsOneWidget);
    });

    testWidgets('Invitation shows the band, part type, optional payment and expandable details', (tester) async {
      final published = DateTime.utc(2027, 1, 1);
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(
          publishedAt: published,
          rehearsals: [gig.copyWith(type: 'Concert')],
          payment: const BandEventPayment(amount: 1500, details: 'After soundcheck'),
        ),
        mockFirebase: MockRsvpFirebaseService(),
        clock: () => published,
      ));
      await tester.pumpAndSettle();
      for (final label in ['EVENT REQUEST', 'Demo Band', 'Concert',
        'Payment: 1,500 SEK\nAfter soundcheck', 'YES', 'NO', 'UNCERTAIN']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Bring the printed score.'), findsNothing);
      await tester.ensureVisible(find.text('Event Description / Details'));
      await tester.tap(find.text('Event Description / Details'));
      await tester.pumpAndSettle();
      expect(find.text('Bring the printed score.'), findsOneWidget);
    });

    testWidgets('An open dialog changes stage at the boundary between minute ticks', (tester) async {
      final published = DateTime.utc(2027, 1, 1);
      final boundary = published.add(const Duration(hours: 72));
      var now = boundary.subtract(const Duration(seconds: 9));
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(publishedAt: published),
        mockFirebase: MockRsvpFirebaseService(),
        clock: () => now,
      ));
      expect(find.text('EVENT REQUEST REMINDER'), findsOneWidget);
      now = boundary;
      await tester.pump(const Duration(seconds: 9));
      expect(find.text('EVENT REQUEST - FINAL REMINDER'), findsOneWidget);
      expect(find.text('RSVP closes in: 12h', findRichText: true), findsOneWidget);
    });

    testWidgets('Staged RSVP countdown and copy follow the publication clock', (tester) async {
      final published = DateTime.utc(2027, 1, 1);
      var now = published.add(const Duration(hours: 47, minutes: 59));
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(publishedAt: published),
        mockFirebase: MockRsvpFirebaseService(),
        clock: () => now,
      ));
      expect(find.text('First reminder in 1m'), findsOneWidget);
      expect(find.text('EVENT REQUEST'), findsOneWidget);
      expect(find.text('Please respond before the first reminder.'), findsOneWidget);

      now = published.add(const Duration(hours: 48));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('EVENT REQUEST REMINDER'), findsOneWidget);
      expect(find.text('Please respond before the final reminder.'), findsOneWidget);
      expect(find.text('Final reminder in 24h'), findsOneWidget);
      expect(find.text('RSVP closes in: 36h', findRichText: true), findsOneWidget);

      now = published.add(const Duration(hours: 50, minutes: 17));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('Final reminder in 21h 43m'), findsOneWidget);
      expect(find.textContaining('within 24 hours'), findsNothing);

      now = published.add(const Duration(hours: 72, minutes: 17));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('EVENT REQUEST - FINAL REMINDER'), findsOneWidget);
      expect(find.textContaining('reserves the right to look for a substitute.'), findsOneWidget);
      expect(find.text('RSVP closes in: 11h 43m', findRichText: true), findsOneWidget);

      now = published.add(const Duration(hours: 78));
      await tester.pump(const Duration(minutes: 1));
      expect(find.textContaining('before RSVP closes'), findsOneWidget);
      expect(find.textContaining('within 12 hours'), findsNothing);
      expect(find.text('RSVP closes in: 6h', findRichText: true), findsOneWidget);

      now = published.add(const Duration(hours: 83, minutes: 59, seconds: 59));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('RSVP closes in: Less than 1 min', findRichText: true), findsOneWidget);

      now = published.add(const Duration(hours: 84));
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('Response deadline passed'), findsOneWidget);
      expect(find.textContaining('FINAL REMINDER'), findsNothing);
    });

    testWidgets('Countdown displays the remaining hours and minutes and refreshes',
        (tester) async {
      final deadline = DateTime.utc(2026, 9, 18, 12);
      var now = deadline.subtract(const Duration(hours: 1, minutes: 32));
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(rsvpDeadline: deadline.millisecondsSinceEpoch),
        mockFirebase: MockRsvpFirebaseService(),
        clock: () => now,
      ));
      final countdown = find.text(
        'Time left for your answer: 1h 32m',
        findRichText: true,
      );
      expect(countdown, findsOneWidget);
      expect(find.textContaining('REMINDER(24h)', findRichText: true), findsNothing);
      now = now.add(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(countdown, findsNothing);
      expect(find.textContaining('1h 31m', findRichText: true), findsOneWidget);
    });

    testWidgets('Countdown steps from one hour through 30 and 15 minutes', (tester) async {
      final deadline = DateTime.utc(2026, 9, 18, 12);
      var now = deadline.subtract(const Duration(hours: 1));
      await tester.pumpWidget(createTestWidget(
        event: createTestEvent(rsvpDeadline: deadline.millisecondsSinceEpoch),
        mockFirebase: MockRsvpFirebaseService(),
        clock: () => now,
      ));
      Finder remaining(String value) => find.text(
        'Time left for your answer: $value', findRichText: true,
      );
      expect(remaining('1h'), findsOneWidget);
      now = deadline.subtract(const Duration(minutes: 30));
      await tester.pump(const Duration(minutes: 30));
      expect(remaining('30m'), findsOneWidget);
      now = deadline.subtract(const Duration(minutes: 15));
      await tester.pump(const Duration(minutes: 15));
      expect(remaining('15m'), findsOneWidget);
      now = deadline;
      await tester.pump(const Duration(minutes: 15));
      expect(find.text('Response deadline passed'), findsOneWidget);
    });

    testWidgets('1. Renders initial prompt with title, options, and MUSICIANS header', (tester) async {
      final mockFb = MockRsvpFirebaseService();
      final event = createTestEvent();

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pumpAndSettle();

      expect(find.text('MUSICIANS'), findsOneWidget);
      expect(find.text('Summer Festival Gig'), findsOneWidget);
      expect(find.text('YES'), findsOneWidget);
      expect(find.text('NO'), findsOneWidget);
      expect(find.text('UNCERTAIN'), findsOneWidget);
      expect(find.text('(0)'), findsNothing);
      expect(find.text('RSVP RECEIPT'), findsNothing);
    });

    testWidgets('2. Clicking YES submits response and displays receipt card', (tester) async {
      final mockFb = MockRsvpFirebaseService();
      final event = createTestEvent();
      bool respondedCallbackCalled = false;

      await tester.pumpWidget(createTestWidget(
        event: event,
        mockFirebase: mockFb,
        onResponded: () => respondedCallbackCalled = true,
      ));
      await tester.pumpAndSettle();

      // Tap YES
      await tester.tap(find.text('YES'));
      await tester.pumpAndSettle();

      expect(mockFb.lastStatus, equals('Yes'));
      expect(mockFb.lastEventId, equals('evt_100'));
      expect(mockFb.lastUserId, equals('user_me'));
      expect(respondedCallbackCalled, isTrue);

      // Verify Receipt UI
      expect(find.text('RSVP RECEIPT'), findsOneWidget);
      expect(find.text('ATTENDING (YES)'), findsOneWidget);
      expect(find.text('Your attendance has been confirmed.'), findsOneWidget);
      expect(find.text('DONE'), findsOneWidget);
      expect(find.text('Change response'), findsOneWidget);
    });

    testWidgets('3. Clicking NO submits response and displays receipt card', (tester) async {
      final mockFb = MockRsvpFirebaseService();
      final event = createTestEvent();

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pumpAndSettle();

      // Tap NO
      await tester.tap(find.text('NO'));
      await tester.pumpAndSettle();

      expect(mockFb.lastStatus, equals('No'));
      expect(find.text('RSVP RECEIPT'), findsOneWidget);
      expect(find.text('NOT ATTENDING (NO)'), findsOneWidget);
      expect(find.text('Your decline has been recorded.'), findsOneWidget);
      expect(find.text('DONE'), findsOneWidget);
    });

    testWidgets('4. Clicking UNCERTAIN reveals note input and allows custom note submission with receipt', (tester) async {
      final mockFb = MockRsvpFirebaseService();
      final event = createTestEvent();

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pumpAndSettle();

      // Tap UNCERTAIN button
      await tester.tap(find.text('UNCERTAIN'));
      await tester.pumpAndSettle();

      // Should now show the custom note input section
      expect(find.text('Reason / Note for bandleader:'), findsOneWidget);
      expect(find.text('CONFIRM UNCERTAIN'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      // Enter custom note
      await tester.enterText(find.byType(TextField), 'Checking flight schedule, might be 15 mins late');
      await tester.pumpAndSettle();

      // Confirm Uncertain
      await tester.tap(find.text('CONFIRM UNCERTAIN'));
      await tester.pumpAndSettle();

      expect(mockFb.lastStatus, equals('Uncertain'));
      expect(mockFb.lastComment, equals('Checking flight schedule, might be 15 mins late'));

      // Verify receipt shows UNCERTAIN and custom note quote box
      expect(find.text('RSVP RECEIPT'), findsOneWidget);
      expect(find.text('UNCERTAIN'), findsOneWidget);
      expect(find.text('Note to bandleader:'), findsOneWidget);
      expect(find.text('"Checking flight schedule, might be 15 mins late"'), findsOneWidget);
      expect(find.text('DONE'), findsOneWidget);
    });

    testWidgets('5. Clicking Change response returns back to the prompt view', (tester) async {
      final mockFb = MockRsvpFirebaseService();
      final event = createTestEvent();

      await tester.pumpWidget(createTestWidget(event: event, mockFirebase: mockFb));
      await tester.pumpAndSettle();

      // Tap YES to get to receipt
      await tester.tap(find.text('YES'));
      await tester.pumpAndSettle();
      expect(find.text('RSVP RECEIPT'), findsOneWidget);

      // Tap "Change response"
      await tester.tap(find.text('Change response'));
      await tester.pumpAndSettle();

      // Should be back to prompt with YES/NO/UNCERTAIN buttons
      expect(find.text('YES'), findsOneWidget);
      expect(find.text('NO'), findsOneWidget);
      expect(find.text('UNCERTAIN'), findsOneWidget);
      expect(find.text('RSVP RECEIPT'), findsNothing);
    });
  });
}
