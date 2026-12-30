import 'dart:async';

import 'tab_label_expectations.dart';
import 'support/bounded_ui_pump.dart';
import 'package:musicians_flutter/utils/band_membership_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/message.dart';
import 'package:musicians_flutter/models/event_room.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/band_room_chat_screen.dart';
import 'package:musicians_flutter/views/create_event_page.dart';
import 'package:musicians_flutter/views/event_details_page.dart';
import 'package:musicians_flutter/views/event_results_page.dart';
import 'package:musicians_flutter/views/manage_events_screen.dart';
import 'package:musicians_flutter/widgets/open_event_address_button.dart';
import 'package:musicians_flutter/widgets/rsvp_reminder_dialog.dart';

class MockGigsInfoFirebaseService extends FirebaseService {
  @override
  Future<Band?> getPublicBandProfileAsync(String bandId) => getBandInfoAsync(bandId);
  @override
  Future<UserProfile?> getPublicUserProfileAsync(String uid) => getUserProfileAsync(uid);

  @override
  Future<Map<String, int>> getButtonClicksAsync(String userId) async => {};

  @override
  Future<BandEvent?> getManagerBandEventOnceAsync(String bandId, String eventId) async => await subscribeToBandEvent(bandId, eventId).first;
  @override
  Future<List<BandEvent>> getManagerBandEventsListAsync(String bandId) => getBandEventsListAsync(bandId);
  @override
  Stream<BandEvent?> subscribeToManagerBandEvent(String bandId, String eventId) => subscribeToBandEvent(bandId, eventId);
  @override
  Future<bool> canManageBandEventAsync(String bandId) async => BandMembershipPolicy.canStaff(await getBandInfoAsync(bandId), currentUserId);

  @override
  bool get isLoggedIn => true;
  @override
  String? get currentUserId => userId;
  @override
  Future<void> initializePushNotifications() async {}

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async => {'band_feed_test': 'Rock Band'};

  @override
  Future<String?> getUserBandRoleAsync(String bandId, String userId) async => role;

  String userId = 'leader_1';
  String role = 'Leader';
  BandEvent? testEvent;
  List<BandEvent> testEventsList = [];
  List<BandMember> testMembers = [];
  Map<String, Map<String, String>> testFiles = {};
  List<Map<String, dynamic>> testPosts = [];
  final postedNews = <Map<String, dynamic>>[];
  final deletedNews = <(String, String)>[];
  final List<Map<String, String>> updatedResponses = [];
  StreamController<List<BandEvent>>? eventUpdates;
  bool denyRsvpWrite = false;
  Completer<void>? publishReply;
  Completer<void>? scheduleRsvpReply;

  @override
  String generateEventId(String bandId) => 'new-event';

  @override
  Future<String> saveBandEventAsync(
    String bandId, BandEvent event, {bool createEventChat = false}
  ) async {
    testEventsList = [event];
    eventUpdates?.add(testEventsList);
    await publishReply?.future;
    return event.id!;
  }

  @override
  Stream<List<Message>> subscribeToBandMessages(String bandId) {
    return Stream.value([]);
  }

  @override
  Stream<List<BandEvent>> subscribeToBandEvents(String bandId) async* {
    yield testEventsList.isNotEmpty ? testEventsList : [if (testEvent != null) testEvent!];
    final updates = eventUpdates;
    if (updates != null) yield* updates.stream;
  }

  @override
  Stream<BandEvent?> subscribeToBandEvent(String bandId, String eventId) =>
      subscribeToBandEvents(bandId).map(
        (events) => events.where((event) => event.id == eventId).firstOrNull,
      );

  @override
  Future<void> updateEventResponseAsync(
    String bandId,
    String eventId,
    String userId,
    String status, {
    String? comment,
  }) async {
    if (denyRsvpWrite) throw StateError('write denied');
    updatedResponses.add({
      'bandId': bandId,
      'eventId': eventId,
      'userId': userId,
      'response': status,
    });
    final updates = eventUpdates;
    if (updates != null) {
      testEventsList = [
        for (final event in testEventsList)
          if (event.id == eventId)
            BandEvent.fromJson({
              ...event.toJson(),
              'Responses': {
                ...event.toJson()['Responses'] as Map,
                userId: EventResponse(status: status, timestamp: DateTime.now()).toJson(),
              },
            }, eventId)
          else
            event,
      ];
      updates.add(testEventsList);
    }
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
    await scheduleRsvpReply?.future;
    testEventsList = [
      for (final event in testEventsList)
        if (event.id == eventId && bandId == 'band_feed_test')
          BandEvent.fromJson({
            ...event.toJson(),
            'ScheduleResponses': {
              ...?event.toJson()['ScheduleResponses'] as Map?,
              scheduleItemId: {
                for (final entry in
                    (event.scheduleResponses[scheduleItemId] ?? {}).entries)
                  entry.key: entry.value.toJson(),
                userId: EventResponse(
                  status: status,
                  timestamp: DateTime.now(),
                  uncertainReason: uncertainReason,
                ).toJson(),
              },
            },
          }, eventId)
        else
          event,
    ];
    eventUpdates?.add(testEventsList);
  }

  @override
  Stream<List<EventRoom>> subscribeToBandEventRooms(String bandId) {
    return Stream.value([]);
  }

  @override
  Stream<List<Map<String, dynamic>>> subscribeToGigsNews(String bandId) {
    return Stream.value(testPosts);
  }

  @override
  Future<void> postGigsNewsAsync(String bandId, Map<String, dynamic> data) async {
    postedNews.add({'bandId': bandId, ...data});
  }

  @override
  Future<void> deleteGigsNewsAsync(String bandId, String postId) async {
    deletedNews.add((bandId, postId));
  }

  @override
  Future<Band?> getBandInfoAsync(String bandId) async {
    return Band(
      id: bandId,
      name: 'Rock Band',
      membersBand: {userId: BandMember(userId: userId, role: role)},
      description: 'Test Band',
    );
  }

  @override
  Future<Map<String, Map<String, String>>> getBandFilesAsync(String bandId) async {
    return testFiles;
  }

  @override
  Future<List<BandMember>> getBandMembersAsync(String bandId) async {
    return testMembers;
  }

  @override
  Future<List<BandEvent>> getBandEventsListAsync(String bandId) async {
    return testEventsList.isNotEmpty ? testEventsList : [if (testEvent != null) testEvent!];
  }

  @override
  Future<Map<String, SubstituteAssignment>> getSubstituteAssignmentsAsync(
    String bandId,
    String eventId,
  ) async {
    return {};
  }

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return UserProfile(userId: userId ?? 'u1', displayName: 'Musician $userId');
  }
}

class MockGigsInfoAppState extends AppState {
  final MockGigsInfoFirebaseService mockFirebase;

  MockGigsInfoAppState(this.mockFirebase);

  @override
  FirebaseService get firebaseService => mockFirebase;

  @override
  String? get activeBandId => 'band_feed_test';

  @override
  String? get activeBandName => 'Rock Band';

  @override
  String? get currentUserId => mockFirebase.currentUserId;

  @override
  UserProfile? get currentUserProfile => UserProfile(
        userId: mockFirebase.currentUserId,
        displayName: 'Leader Musician',
      );
}

Future<void> initializeBandRoomTestFirebase() async {
  setupFirebaseCoreMocks();
  await Firebase.initializeApp();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeBandRoomTestFirebase);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  for (final offset in [-1, 0, 1]) {
    testWidgets('Band Room reminder at $offset ms from the RSVP deadline', (tester) async {
      final deadline = DateTime.utc(2027, 1, 1, 12);
      final now = deadline.add(Duration(milliseconds: offset));
      final service = MockGigsInfoFirebaseService()
        ..testEvent = _event(now, 'deadline_event', 'Upcoming concert', 1,
          rsvpDeadline: deadline.millisecondsSinceEpoch);

      await _mountBandRoom(tester, service, clock: () => now);

      expect(find.byType(RsvpReminderDialog), offset < 0 ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('A creator can publish without a prompt over the form and explicitly RSVP in Event Details',
      (tester) async {
    final service = MockGigsInfoFirebaseService()
      ..eventUpdates = StreamController<List<BandEvent>>.broadcast()
      ..publishReply = Completer<void>();
    addTearDown(service.eventUpdates!.close);
    await _mountBandRoom(tester, service);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    await _tapBandRoom(tester, find.text('Create Event'));
    expect(find.byType(CreateEventPage), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Main Event Name'), 'Creator RSVP',
    );
    await addBandEventScheduleItem(tester, 'Demo Hall');
    await openBandEventFinalDetails(tester);
    await _tapBandRoom(tester, find.text('Publish Event'));

    expect(service.testEventsList.single.createdBy, service.userId);
    expect(find.byType(CreateEventPage), findsOneWidget);
    expect(find.byType(RsvpReminderDialog), findsNothing);
    expect(service.testEventsList.single.responses, isEmpty);
    expect(service.testEventsList.single.scheduleResponses, isEmpty);

    service.publishReply!.complete();
    await pumpUiTransitions(tester);
    expect(find.byType(CreateEventPage), findsNothing);
    await _dismissReminder(tester);
    expect(service.updatedResponses, isEmpty);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Chat'));
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    await _tapBandRoom(tester, find.text('Event Details'));
    await _tapBandRoom(tester, find.text('My RSVP'));
    expect(find.text('RSVP needed'), findsOneWidget);
    await _tapBandRoom(tester, find.text('YES'));
    await _tapBandRoom(tester, find.text('Save RSVP'));
    final event = service.testEventsList.single;
    expect(event.responses, isEmpty);
    expect(event.scheduleResponses[event.rehearsals.single.id]?[service.userId]?.status, 'Yes');
  });

  testWidgets('Pending RSVP for another creator waits until Band Room is visible',
      (tester) async {
    final service = MockGigsInfoFirebaseService()
      ..eventUpdates = StreamController<List<BandEvent>>.broadcast();
    addTearDown(service.eventUpdates!.close);
    await _mountBandRoom(tester, service);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    await _tapBandRoom(tester, find.text('Create Event'));
    final event = _event(DateTime.now(), 'other-event', 'Other rehearsal', 2,
      createdBy: 'other_leader');
    service.testEventsList = [event];
    service.eventUpdates!.add([event]);
    await pumpUiTransitions(tester);
    final form = find.byType(CreateEventPage);
    expect(form, findsOneWidget);
    expect(find.byType(RsvpReminderDialog), findsNothing);
    Navigator.of(tester.element(form)).pop();
    await pumpUiTransitions(tester);
    expect(find.byType(RsvpReminderDialog), findsOneWidget);
    expect(find.text('Other rehearsal'), findsOneWidget);
    expect(service.updatedResponses, isEmpty);
  });

  testWidgets('Files tab and upload picker relabel the legacy audio category', (tester) async {
    tester.view.physicalSize = const Size(1080, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = MockGigsInfoFirebaseService()
      ..testFiles = {
        'audio': {'FileName': 'rehearsal.aiff', 'Category': 'MP3s'},
      };
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>(
        create: (_) => MockGigsInfoAppState(service),
        child: const MaterialApp(home: BandRoomChatScreen()),
      ),
    );
    await pumpUiTransitions(tester);
    await tester.tap(find.text('Files'));
    await pumpUiTransitions(tester);
    expect(find.text('MP3, WAV, AIFF… (1)'), findsOneWidget);
    expect(find.text('rehearsal.aiff'), findsOneWidget);
    expect(find.text('MP3s (1)'), findsNothing);

    await tester.tap(find.text('Upload a File'));
    await pumpUiTransitions(tester);
    expect(find.text('MP3, WAV, AIFF…'), findsOneWidget);
    expect(find.text('MP3s / Audio'), findsNothing);
  });

  testWidgets('Events opens manager RSVP results for the exact event', (tester) async {
    final now = DateTime.now();
    final service = MockGigsInfoFirebaseService()
      ..testMembers = [
        BandMember(userId: 'leader_1', nickname: 'Leader', role: 'Leader'),
        BandMember(userId: 'u2', nickname: 'Bassist', role: 'Member'),
        BandMember(userId: 'u3', nickname: 'Drummer', role: 'Member'),
      ]
      ..testEvent = _event(now, 'event_1', 'Summer Fest Gig', 3, responses: {
        'u3': EventResponse(status: 'YES', timestamp: now),
        'u2': EventResponse(status: 'declined', timestamp: now),
      });

    await _mountBandRoom(tester, service);
    tester.view.physicalSize = const Size(320, 2400);
    await tester.pump();
    expectVisibleTabLabels(tester, ['Chat', 'Files', 'Events', 'News', 'Members']);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1200, 2400);
    await tester.pump();

    await _dismissReminder(tester);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    expect(find.byType(ManageEventsScreen), findsOneWidget);
    expect(find.text('”Summer Fest Gig”'), findsOneWidget);
    expect(find.text('Main Stage'), findsOneWidget);
    expect(find.text('Concert'), findsOneWidget);

    expect(find.text('RSVPs'), findsNothing);
    await _tapBandRoom(tester, find.text('Event Details'));
    final results = tester.widget<EventResultsPage>(find.byType(EventResultsPage));
    expect(results.bandId, 'band_feed_test');
    expect(results.eventId, 'event_1');
    expect(results.embedded, isTrue);
    expect(find.text('RSVP RESULTS'), findsOneWidget);
    expect(find.textContaining('YES (1)'), findsOneWidget);
    expect(find.textContaining('NO (1)'), findsOneWidget);
    expect(find.textContaining('UNCERTAIN (0)'), findsOneWidget);
    expect(find.textContaining('NO ANSWER (1)'), findsOneWidget);
  });

  testWidgets('News shows posts directly, keeps linked gigs and preserves post actions', (tester) async {
    final now = DateTime.now();
    final service = MockGigsInfoFirebaseService()
      ..testMembers = [
        BandMember(userId: 'leader_1', nickname: 'Leader', role: 'Leader'),
      ]
      ..testEvent = _event(now, 'gig_event', 'Summer Fest Gig', 3, requireResponse: false)
      ..testPosts = [
        {
          'id': 'regular_post',
          'title': 'Rehearsal update',
          'content': 'Rehearsal moved to Studio B.',
          'timestamp': 1000,
        },
        {
          'id': 'linked_gig',
          'type': 'Gig',
          'title': 'Sub needed for Summer Fest',
          'content': 'Looking for a bass substitute.',
          'eventId': 'gig_event',
          'timestamp': 2000,
        },
      ];
    await _mountBandRoom(tester, service);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'News'));

    expect(find.text('Rehearsal update'), findsOneWidget);
    expect(find.text('Rehearsal moved to Studio B.'), findsOneWidget);
    expect(find.text('Sub needed for Summer Fest'), findsOneWidget);
    expect(find.text('Looking for a bass substitute.'), findsOneWidget);
    expect(find.text('GIG'), findsOneWidget);
    expect(find.text('NEWS'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Sub needed for Summer Fest')).dy,
      lessThan(tester.getTopLeft(find.text('Rehearsal update')).dy),
    );
    expect(find.textContaining('”Summer Fest Gig”'), findsNothing);
    expect(find.text('Other'), findsNothing);
    expect(find.text('Events'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Events'), findsOneWidget);
    expect(find.textContaining('New Events', findRichText: true), findsNothing);
    expect(find.text('Upcoming (Finalized)'), findsNothing);
    expect(find.text('Past Events'), findsNothing);
    expect(find.text('No posts or updates found.'), findsNothing);

    await _tapBandRoom(tester, find.text('Create Post / Update'));
    expect(find.text('POST GIG / NEWS'), findsOneWidget);
    expect(find.text('News Update'), findsOneWidget);
    expect(find.text('Gig / Event'), findsOneWidget);
    expect(find.text('Gig / Booking'), findsNothing);
    await _tapBandRoom(tester, find.text('Gig / Event'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'e.g. Rehearsal Update or Gig Event'),
      'Venue update',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Provide all the details for the members...'),
      'Use the stage entrance.',
    );
    await _tapBandRoom(tester, find.text('Post'));
    expect(service.postedNews, [{
      'bandId': 'band_feed_test',
      'title': 'Venue update',
      'content': 'Use the stage entrance.',
      'type': 'Gig',
      'authorName': 'Leader Musician',
    }]);

    final delete = find.widgetWithIcon(IconButton, Icons.delete_outline_rounded).first;
    await _tapBandRoom(tester, delete);
    expect(find.text('Delete Post?'), findsOneWidget);
    await _tapBandRoom(tester, find.text('Cancel'));
    expect(service.deletedNews, isEmpty);
    await _tapBandRoom(tester, delete);
    await _tapBandRoom(tester, find.text('Delete'));
    expect(service.deletedNews, [('band_feed_test', 'linked_gig')]);

    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Chat'));
    expect(find.byKey(const ValueKey('band-room-groups')), findsOneWidget);
    expect(find.text('New Group'), findsOneWidget);
    expect(find.text('Type a message...'), findsOneWidget);
  });

  testWidgets('Empty News shows its empty state without manager actions for a member', (tester) async {
    final service = MockGigsInfoFirebaseService()
      ..testMembers = [BandMember(userId: 'leader_1', role: 'Member')];
    await _mountBandRoom(tester, service);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'News'));

    expect(find.text('No posts or updates found.'), findsOneWidget);
    expect(find.text('Create Post / Update'), findsNothing);
    expect(find.text('Other'), findsNothing);
  });

  for (final (scenario, itemCount, differentDays) in [
    ('one performance', 1, false),
    ('two performances on the same day', 2, false),
    ('two performances on different days', 2, true),
    ('legacy event with no schedule', 0, false),
  ]) {
    testWidgets('Member Events summary, details and saved RSVP: $scenario',
        (tester) async {
      final now = DateTime.now();
      final day = DateTime(now.year, now.month + 1, 8);
      final nextDay = DateTime(day.year, day.month, day.day + 2);
      final secondDay = differentDays ? nextDay : day;
      final secondIsEarlier = itemCount > 1 && !differentDays;
      final firstId = secondIsEarlier ? 'second-set' : 'first-set';
      final mainStart = itemCount == 0 ? day : day.subtract(const Duration(days: 1));
      final mainEnd = itemCount == 0 ? day : nextDay;
      final iso = DateFormat('yyyy-MM-dd');
      final date = DateFormat('MMMM d, yyyy').format(day);
      final expected = switch (itemCount) {
        0 => '$date, 00:00–02:00',
        1 => '$date, 19:00–21:00',
        _ when differentDays =>
          '${DateFormat('MMMM d').format(day)}–${nextDay.day}, ${day.year}',
        _ => date,
      };
      final fixture = BandEvent(
        id: 'recipient-event',
        title: 'Winter programme',
        eventType: itemCount == 0 ? 'Gig' : 'Festival',
        description: 'Saved main event description',
        location: 'Main venue address',
        startDateTime: '${iso.format(mainStart)}T00:00:00',
        endDateTime: '${iso.format(mainEnd)}T02:00:00',
        additionalNotes: '',
        createdBy: 'leader_1',
        createdAt: now.millisecondsSinceEpoch,
        updatedAt: now.millisecondsSinceEpoch,
        requireResponse: true,
        rsvpDeadline: now.add(const Duration(days: 1)).millisecondsSinceEpoch,
        rehearsals: [
          if (itemCount > 0)
            EventRehearsal(
              id: 'first-set',
              title: 'Evening set',
              date: iso.format(day),
              startTime: '19:00',
              endTime: '21:00',
              type: 'Gig',
              venue: 'Cedar Hall',
              location: 'Cedar Road 12',
              description: 'First set description',
            ),
          if (itemCount > 1)
            EventRehearsal(
              id: 'second-set',
              title: 'Second set',
              date: iso.format(secondDay),
              startTime: '17:00',
              endTime: '18:30',
              type: 'Concert',
              venue: 'Second Studio',
              location: 'Park Road 34',
              description: 'Second set description',
            ),
        ],
      );
      final updates = StreamController<List<BandEvent>>.broadcast();
      addTearDown(updates.close);
      final service = MockGigsInfoFirebaseService()
        ..userId = 'member_1'
        ..role = 'Member'
        ..eventUpdates = updates
        ..testEventsList = [fixture];
      await _mountBandRoom(tester, service, size: const Size(430, 1120));
      if (itemCount > 1) {
        expect(find.descendant(
          of: find.byType(RsvpReminderDialog),
          matching: find.text('Rock Band'),
        ), findsOneWidget);
        expect(find.text('View Schedule'), findsOneWidget);
      }
      await _dismissReminder(tester);
      await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));

      final title = find.text('”Winter programme”');
      expect(find.text('Your RSVP is needed'), findsOneWidget);
      final cardDate = DateFormat('EEE, MMM d, yyyy');
      final firstDate = find.text('Event 1 · ${cardDate.format(day)}');
      final remainingDate = find.text('Event 2 · ${cardDate.format(secondDay)}');
      if (itemCount > 1) {
        expect(tester.getTopLeft(firstDate).dy, lessThan(tester.getTopLeft(remainingDate).dy));
      } else {
        expect(firstDate, findsNothing);
      }
      expect(find.text(expected), findsOneWidget);
      expect(title, findsOneWidget);
      expect(find.text('Saved main event description'), findsNothing);
      expect(find.text('First set description'), findsNothing);
      expect(find.text('Second set description'), findsNothing);
      expect(find.text('Gig'), findsNothing);
      expect(find.textContaining('Venue / Address:'), findsNothing);
      if (itemCount == 0) {
        expect(find.text('Main venue address'), findsOneWidget);
      } else if (itemCount == 1) {
        expect(find.text('Cedar Hall · Cedar Road 12'), findsOneWidget);
      }
      if (itemCount > 1) {
        expect(find.text('Rock Band'), findsWidgets);
        expect(find.text('Concert'), findsNothing);
        expect(find.textContaining('Cedar Road 12'), findsNothing);
        expect(find.textContaining('Park Road 34'), findsNothing);
        expect(find.textContaining(RegExp(r'00:00|19:00|17:00')), findsNothing);
      }

      await _tapBandRoom(tester, find.text('Event Details'));
      if (itemCount > 0) {
        final band = find.text('Rock Band');
        expect(band, findsOneWidget);
        final topCard = find.ancestor(
          of: find.text('”Winter programme”'),
          matching: find.byType(Container),
        ).first;
        expect(find.descendant(
          of: topCard,
          matching: find.text(expected),
        ), findsOneWidget);
        expect(find.descendant(
          of: topCard,
          matching: find.textContaining(RegExp(r'\b\d{2}:\d{2}\b')),
        ), itemCount == 1 ? findsOneWidget : findsNothing);
        expect(find.text('FULL EVENT DESCRIPTION'), findsNothing);
        expect(find.text('Saved main event description'), findsNothing);
        expect(find.text('Main venue address'), findsNothing);
        expect(find.text('Event Type: Festival'), findsNothing);
        expect(find.text('Event Type: Gig'), findsNothing);
        for (final (item, date, typeLabel) in [
          (fixture.rehearsals.first, day, null),
          if (itemCount > 1) (fixture.rehearsals.last, secondDay, 'Concert'),
        ]) {
          final card = find.byKey(ValueKey(item.id));
          final number = item.id == firstId ? 1 : 2;
          expect(find.descendant(
            of: card, matching: find.text('EVENT $number · ${item.title}'),
          ), findsOneWidget);
          final dateLabel = DateFormat('EEEE, MMMM d, yyyy').format(date);
          var previous = tester.getTopLeft(band).dy;
          for (final label in [
            if (typeLabel != null) typeLabel,
            '$dateLabel • ${item.startTime} - ${item.endTime}',
            '${item.venue} · ${item.location}',
            'Event Description / Details',
            item.description,
          ]) {
            final field = find.descendant(of: card, matching: find.text(label));
            expect(field, findsOneWidget);
            final position = tester.getTopLeft(field).dy;
            expect(position, greaterThan(previous));
            previous = position;
          }
        }
        expect(tester.widget<OpenEventAddressButton>(
          find.byType(OpenEventAddressButton),
        ).address, secondIsEarlier ? 'Park Road 34' : 'Cedar Road 12');
      } else {
        expect(find.text('Event Type: Event'), findsNothing);
        expect(find.text('Date & Time: $expected'), findsOneWidget);
        expect(find.text('Saved main event description'), findsOneWidget);
      }

      await _tapBandRoom(tester, find.text('YES'));
      await _tapBandRoom(tester, find.text('Save RSVP'));
      expect(find.text('RSVP saved: Yes'), findsOneWidget);
      final saved = service.testEventsList.single;
      expect(saved.eventType, fixture.eventType);
      expect(saved.description, fixture.description);
      expect(
        saved.rehearsals.map((item) => item.description),
        fixture.rehearsals.map((item) => item.description),
      );
      expect(
        saved.rehearsals.map((item) => item.type),
        fixture.rehearsals.map((item) => item.type),
      );
      if (itemCount == 0) {
        expect(saved.responses['member_1']?.status, 'Yes');
      } else {
        final otherId = secondIsEarlier ? 'first-set' : 'second-set';
        expect(saved.scheduleResponses[firstId]?['member_1']?.status, 'Yes');
        expect(saved.scheduleResponses[otherId], isNull);
        expect(saved.responses['member_1'], isNull);
      }

      Navigator.of(tester.element(find.byType(EventDetailsPage))).pop();
      await pumpUiTransitions(tester);
      expect(title, findsOneWidget);
      expect(firstDate, findsNothing);
      expect(find.text('Your RSVP is needed'), itemCount > 1 ? findsOneWidget : findsNothing);
      expect(remainingDate, itemCount > 1 ? findsOneWidget : findsNothing);
      expect(find.text('RSVP submitted'), itemCount > 1 ? findsNothing : findsOneWidget);
      await _tapBandRoom(tester, find.text('Event Details'));
      final reopened = tester.widget<EventDetailsPage>(find.byType(EventDetailsPage));
      expect(reopened.eventId, 'recipient-event');
      if (itemCount > 0) {
        final item = find.byKey(ValueKey(firstId));
        expect(find.descendant(of: item, matching: find.text('YES')), findsOneWidget);
        expect(find.descendant(
          of: item,
          matching: find.text('Event Type: Event'),
        ), findsNothing);
      } else {
        final saveButton = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Save RSVP'),
        );
        expect(saveButton.onPressed, isNotNull);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Event Details shows performances without RSVP controls when no response is required',
      (tester) async {
    final now = DateTime.now();
    const description = 'Soundcheck at the venue.\nUse the stage entrance.\nMeet the sound engineer at the desk.';
    final service = MockGigsInfoFirebaseService()
      ..userId = 'member_1'
      ..role = 'Member'
      ..testEvent = _event(
        now,
        'read-only-event',
        'Soundcheck programme',
        2,
        requireResponse: false,
        location: 'Parent Road 10',
        rehearsals: [
          EventRehearsal(
            id: 'check',
            title: 'Soundcheck',
            date: '',
            startTime: '16:00',
            endTime: '17:00',
            description: description,
          ),
        ],
      );
    await _mountBandRoom(tester, service, size: const Size(430, 1120));
    expect(find.byType(RsvpReminderDialog), findsNothing);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    await _tapBandRoom(tester, find.text('UPCOMING (Finalized)'));
    await _tapBandRoom(tester, find.text('Event Details'));

    expect(find.text('FULL EVENT DESCRIPTION'), findsNothing);
    expect(find.text('16:00 - 17:00'), findsOneWidget);
    expect(find.textContaining('Parent Road 10'), findsNothing);
    expect(find.textContaining('Venue / Address:'), findsNothing);
    expect(tester.widget<Text>(find.text(description)).maxLines, isNull);
    expect(find.text('Unanswered'), findsNothing);
    expect(find.text('RSVP needed'), findsNothing);
    expect(find.text('Save RSVP'), findsNothing);
  });

  testWidgets('Schedule reminder survives a saved main RSVP and tracks each response on reload',
      (tester) async {
    final now = DateTime.now();
    final day = DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 3)));
    final updates = StreamController<List<BandEvent>>.broadcast();
    addTearDown(updates.close);
    final service = MockGigsInfoFirebaseService()
      ..userId = 'member_1'
      ..role = 'Member'
      ..eventUpdates = updates
      ..testEventsList = [
        _event(now, 'two-shows', 'Winter programme', 3, responses: {
          'member_1': EventResponse(status: 'Yes', timestamp: now),
        }, rehearsals: [
          EventRehearsal(
            id: 'later',
            title: 'Evening performance',
            description: 'Bring the evening scores.',
            date: day,
            startTime: '19:00',
            endTime: '21:00',
            location: 'Cedar Road 12',
          ),
          EventRehearsal(
            id: 'earlier',
            title: 'Afternoon performance',
            description: 'Use the stage entrance.',
            date: day,
            startTime: '15:30',
            endTime: '17:00',
            location: 'Birch Lane 4',
          ),
        ]),
      ];

    Future<void> reopenRoom() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _mountBandRoom(tester, service, clock: () => now);
    }

    Future<void> openReminderSchedule() async {
      final reminder = find.byType(RsvpReminderDialog);
      expect(reminder, findsOneWidget);
      expect(find.descendant(of: reminder, matching: find.text('Rock Band')), findsOneWidget);
      expect(find.descendant(of: reminder, matching: find.text('Winter programme')), findsOneWidget);
      expect(find.descendant(of: reminder, matching: find.text('YES')), findsNothing);
      await _tapBandRoom(tester, find.text('View Schedule'));
      final page = tester.widget<EventDetailsPage>(find.byType(EventDetailsPage));
      expect(page.eventId, 'two-shows');
      expect(page.bandId, 'band_feed_test');
    }

    await reopenRoom();
    await openReminderSchedule();
    final earlierCard = find.byKey(const ValueKey('earlier'));
    final laterCard = find.byKey(const ValueKey('later'));
    expect(tester.getTopLeft(earlierCard).dy, lessThan(tester.getTopLeft(laterCard).dy));
    expect(find.descendant(of: earlierCard, matching: find.textContaining('Birch Lane 4')), findsOneWidget);
    expect(find.descendant(of: laterCard, matching: find.textContaining('Cedar Road 12')), findsOneWidget);
    expect(find.text('RSVP needed'), findsNWidgets(2));
    await _tapBandRoom(tester, find.text('YES'));
    await _tapBandRoom(tester, find.text('Save RSVP'));
    await reopenRoom();
    await openReminderSchedule();

    expect(find.descendant(of: earlierCard, matching: find.text('YES')), findsOneWidget);
    expect(find.descendant(of: laterCard, matching: find.text('RSVP needed')), findsOneWidget);
    expect(service.testEventsList.single.scheduleResponses['later'], isNull);
    await _tapBandRoom(tester, find.descendant(of: laterCard, matching: find.text('NO')));
    await _tapBandRoom(tester, find.text('Save RSVP'));
    final saved = service.testEventsList.single;
    expect(saved.rehearsals.map((item) => item.id), ['later', 'earlier']);
    expect(saved.responses['member_1']?.status, 'Yes');
    expect(saved.scheduleResponses['earlier']?['member_1']?.status, 'Yes');
    expect(saved.scheduleResponses['later']?['member_1']?.status, 'No');
    expect(service.updatedResponses, isEmpty);
    await reopenRoom();
    expect(find.byType(RsvpReminderDialog), findsNothing);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    expect(find.text('”Winter programme”'), findsOneWidget);
    expect(find.text('Your RSVP is needed'), findsNothing);
    expect(find.text('RSVP submitted'), findsOneWidget);

    final leaderService = MockGigsInfoFirebaseService()
      ..testEventsList = [saved]
      ..testMembers = [BandMember(userId: 'member_1', role: 'Member')];
    await tester.pumpWidget(const SizedBox.shrink());
    await _mountBandRoom(tester, leaderService, clock: () => now);
    if (find.byType(RsvpReminderDialog).evaluate().isNotEmpty) {
      await _dismissReminder(tester);
    }
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    expect(find.text('Concert'), findsNothing);
    expect(find.text('RSVPs'), findsNothing);
    await _tapBandRoom(tester, find.text('Event Details'));
    expect(find.byType(EventResultsPage), findsOneWidget);
    final earlierResult = find.byKey(const ValueKey<(String, Object?)>(('result', 'earlier')));
    final laterResult = find.byKey(const ValueKey<(String, Object?)>(('result', 'later')));
    expect(tester.getTopLeft(earlierResult).dy, lessThan(tester.getTopLeft(laterResult).dy));
    expect(find.descendant(of: earlierResult, matching: find.text('YES (1)')), findsOneWidget);
    expect(find.descendant(of: earlierResult, matching: find.text('NO (0)')), findsOneWidget);
    expect(find.descendant(of: laterResult, matching: find.text('YES (0)')), findsOneWidget);
    expect(find.descendant(of: laterResult, matching: find.text('NO (1)')), findsOneWidget);
    final firstText = find.descendant(of: earlierResult, matching: find.text('Use the stage entrance.'));
    final secondText = find.descendant(of: laterResult, matching: find.text('Bring the evening scores.'));
    expect(firstText, findsNothing);
    expect(secondText, findsNothing);
    await _tapBandRoom(tester, find.descendant(of: earlierResult, matching: find.text('Event Description / Details')));
    expect(firstText, findsOneWidget);
    expect(secondText, findsNothing);
    await _tapBandRoom(tester, find.descendant(of: laterResult, matching: find.text('Event Description / Details')));
    expect(secondText, findsOneWidget);
  });

  testWidgets('Events keeps excluded and ambiguous dates visible without asking for an RSVP',
      (tester) async {
    final now = DateTime.now();
    final item = EventRehearsal(
      id: 'performance',
      date: DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 3))),
      startTime: '15:00',
      endTime: '17:00',
    );
    final service = MockGigsInfoFirebaseService()
      ..userId = 'member_1'
      ..role = 'Member'
      ..testEventsList = [
        _event(now, 'excluded', 'Other lineup', 3,
            rehearsals: [item], excludedMemberIds: ['member_1']),
        _event(now, 'ambiguous', 'Legacy show', 3, rehearsals: [
          item,
          item.copyWith(startTime: '19:00', endTime: '21:00'),
          item.copyWith(id: ''),
        ]),
      ];
    await _mountBandRoom(tester, service);
    expect(find.byType(RsvpReminderDialog), findsNothing);
    await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
    expect(find.text('”Other lineup”'), findsOneWidget);
    expect(find.text('”Legacy show”'), findsOneWidget);
    expect(find.text('Your RSVP is needed'), findsNothing);
    expect(find.text('RSVP submitted'), findsNothing);
  });

  testWidgets('Events shows only my outstanding dates after reload and clears them at the deadline',
      (tester) async {
    var now = DateTime(2030, 3, 1, 10);
    final deadline = now.add(const Duration(minutes: 15));
    final event = BandEvent(
      id: 'spring',
      title: 'Spring tour',
      startDateTime: '2030-03-07T10:00:00',
      endDateTime: '2030-03-08T22:00:00',
      description: '',
      location: '',
      additionalNotes: '',
      createdBy: 'leader_1',
      createdAt: now.millisecondsSinceEpoch,
      updatedAt: now.millisecondsSinceEpoch,
      requireResponse: true,
      rsvpDeadline: deadline.millisecondsSinceEpoch,
      rehearsals: [
        EventRehearsal(id: 'last', date: '2030-03-08', startTime: '20:00', endTime: '22:00'),
        EventRehearsal(id: 'first', date: '2030-03-07', startTime: '10:00', endTime: '12:00'),
      ],
      responses: {'member_1': EventResponse(status: 'Yes', timestamp: now)},
      scheduleResponses: {
        'first': {'member_1': EventResponse(status: 'Uncertain', timestamp: now)},
        'last': {'leader_1': EventResponse(status: 'Yes', timestamp: now)},
      },
    );
    final service = MockGigsInfoFirebaseService()
      ..userId = 'member_1'
      ..role = 'Member'
      ..testEventsList = [event];

    for (var load = 0; load < 2; load++) {
      await tester.pumpWidget(const SizedBox.shrink());
      await _mountBandRoom(tester, service, clock: () => now, size: const Size(320, 900));
      await _dismissReminder(tester);
      await _tapBandRoom(tester, find.widgetWithText(Tab, 'Events'));
      expect(find.text('Your RSVP is needed'), findsOneWidget);
      expect(find.textContaining('Event 1 ·'), findsNothing);
      expect(find.text('Event 2 · Fri, Mar 8, 2030'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    now = deadline;
    await tester.pump(const Duration(minutes: 15));
    expect(find.text('”Spring tour”'), findsOneWidget);
    expect(find.text('Your RSVP is needed'), findsNothing);
    expect(find.textContaining('Event 2 ·'), findsNothing);
    expect(find.text('RSVP submitted'), findsNothing);
  });

  testWidgets('An open RSVP draft, note and pending save follow the item after a live re-sort',
      (tester) async {
    final now = DateTime.now();
    final day = DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 3)));
    final updates = StreamController<List<BandEvent>>.broadcast();
    addTearDown(updates.close);
    final early = EventRehearsal(id: 'a', title: 'Questions', date: day,
        startTime: '15:00', endTime: '16:00');
    final late = EventRehearsal(id: 'b', title: 'Concert', date: day,
        startTime: '19:00', endTime: '21:00');
    final fixture = _event(now, 'draft-sort', 'Schedule updates', 3,
        rehearsals: [early, late]);
    final service = MockGigsInfoFirebaseService()
      ..userId = 'member_1'
      ..role = 'Member'
      ..eventUpdates = updates
      ..testEventsList = [fixture];
    await _mountBandRoom(tester, service, clock: () => now);
    await _tapBandRoom(tester, find.text('View Schedule'));
    final first = find.byKey(const ValueKey('a'));
    final second = find.byKey(const ValueKey('b'));
    Finder inCard(Finder card, Finder item) => find.descendant(of: card, matching: item);
    final note = inCard(first, find.byType(TextField));
    await _tapBandRoom(tester, inCard(first, find.text('UNCERTAIN')));
    await tester.enterText(note, 'Train arrival is unconfirmed');

    final laterDate = DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 4)));
    service.testEventsList = [BandEvent.fromJson({
      ...fixture.toJson(),
      'rehearsals': [early.copyWith(date: laterDate).toJson(), late.toJson()],
    }, fixture.id!)];
    updates.add(service.testEventsList);
    await pumpUiTransitions(tester);
    expect(tester.getTopLeft(second).dy, lessThan(tester.getTopLeft(first).dy));
    expect(tester.widget<TextField>(note).controller!.text, 'Train arrival is unconfirmed');
    expect(inCard(second, find.byType(TextField)), findsNothing);

    service.scheduleRsvpReply = Completer<void>();
    await _tapBandRoom(tester, inCard(first, find.text('Save RSVP')));
    expect(inCard(first, find.byType(CircularProgressIndicator)), findsOneWidget);
    service.testEventsList = [fixture];
    updates.add(service.testEventsList);
    await pumpUiTransitions(tester);
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(second).dy));
    expect(inCard(first, find.byType(CircularProgressIndicator)), findsOneWidget);
    expect(inCard(second, find.byType(CircularProgressIndicator)), findsNothing);
    service.scheduleRsvpReply!.complete();
    await pumpUiTransitions(tester);
    final saved = service.testEventsList.single.scheduleResponses;
    expect(saved['a']?['member_1']?.status, 'Uncertain');
    expect(saved['a']?['member_1']?.uncertainReason, 'Train arrival is unconfirmed');
    expect(saved['b'], isNull);
  });

  testWidgets('Events keeps unanswered and answered RSVPs after save, failure and reload', (tester) async {
    final now = DateTime.now();
    final updates = StreamController<List<BandEvent>>.broadcast();
    addTearDown(updates.close);
    final service = MockGigsInfoFirebaseService()
      ..eventUpdates = updates
      ..testMembers = [
        BandMember(userId: 'leader_1', nickname: 'Leader', role: 'Leader'),
        BandMember(userId: 'u2', nickname: 'Member', role: 'Member'),
      ]
      ..testEventsList = [
        _event(now, 'far', 'Later Gig', 7, responses: {
          'leader_1': EventResponse(status: 'Yes', timestamp: now),
        }),
        _event(now, 'near', 'Sooner Gig', 2),
        _event(now, 'past_older', 'Past Older Event', -10),
        _event(now, 'past_newer', 'Past Newer Event', -2),
        _event(now, 'finalized', 'Finalized Event', 3, requireResponse: false),
      ];
    await _mountBandRoom(tester, service);
    await _dismissReminder(tester);
    final eventsTab = find.widgetWithText(Tab, 'Events');
    await _tapBandRoom(tester, eventsTab);

    final sooner = find.text('”Sooner Gig”');
    final later = find.text('”Later Gig”');
    expect(sooner, findsOneWidget);
    expect(later, findsOneWidget);
    expect(tester.getTopLeft(sooner).dy, lessThan(tester.getTopLeft(later).dy));
    expect(find.text('Save RSVP'), findsNothing);

    await _tapBandRoom(tester, sooner);
    final details = tester.widget<EventDetailsPage>(find.byType(EventDetailsPage));
    expect(details.eventId, 'near');
    expect(details.bandId, 'band_feed_test');
    await _tapBandRoom(tester, find.text('My RSVP'));
    await _tapBandRoom(tester, find.text('YES'));
    service.denyRsvpWrite = true;
    await _tapBandRoom(tester, find.text('Save RSVP'));
    expect(find.text('Failed to update RSVP'), findsOneWidget);
    expect(service.updatedResponses, isEmpty);
    expect(service.testEventsList.singleWhere((event) => event.id == 'near')
        .responses['leader_1'], isNull);

    service.denyRsvpWrite = false;
    await _tapBandRoom(tester, find.text('Save RSVP'));
    expect(service.updatedResponses, [{
      'bandId': 'band_feed_test',
      'eventId': 'near',
      'userId': 'leader_1',
      'response': 'Yes',
    }]);
    Navigator.of(tester.element(find.byType(EventDetailsPage))).pop();
    await pumpUiTransitions(tester);
    expect(sooner, findsOneWidget);
    expect(later, findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _mountBandRoom(tester, service);
    expect(find.byType(RsvpReminderDialog), findsNothing);
    await _tapBandRoom(tester, eventsTab);
    expect(sooner, findsOneWidget);
    expect(later, findsOneWidget);

    await _tapBandRoom(tester, find.text('UPCOMING (Finalized)'));
    expect(find.text('”Finalized Event”'), findsOneWidget);
    expect(sooner, findsNothing);

    await _tapBandRoom(tester, find.text('PAST EVENTS'));
    final newer = find.text('”Past Newer Event”');
    final older = find.text('”Past Older Event”');
    expect(newer, findsOneWidget);
    expect(older, findsOneWidget);
    expect(tester.getTopLeft(newer).dy, lessThan(tester.getTopLeft(older).dy));
    expect(find.text('Save RSVP'), findsNothing);

    await _tapBandRoom(tester, find.widgetWithText(Tab, 'News'));
    expect(find.byType(ManageEventsScreen), findsNothing);
    expect(sooner, findsNothing);
    expect(later, findsNothing);
    expect(newer, findsNothing);
  });
}

BandEvent _event(
  DateTime now,
  String id,
  String title,
  int days, {
  bool requireResponse = true,
  String location = 'Main Stage',
  String createdBy = 'leader_1',
  List<EventRehearsal> rehearsals = const [],
  Map<String, EventResponse> responses = const {},
  List<String> excludedMemberIds = const [],
  int? rsvpDeadline,
}) {
  final start = now.add(Duration(days: days));
  return BandEvent(
    id: id,
    title: title,
    description: 'Gig details description',
    eventType: 'Concert',
    location: location,
    startDateTime: start.toIso8601String(),
    endDateTime: start.add(const Duration(hours: 3)).toIso8601String(),
    additionalNotes: 'Backline provided',
    createdBy: createdBy,
    createdAt: now.millisecondsSinceEpoch,
    updatedAt: now.millisecondsSinceEpoch,
    requireResponse: requireResponse,
    rehearsals: rehearsals,
    rsvpDeadline: rsvpDeadline,
    responses: responses,
    excludedMemberIds: excludedMemberIds,
  );
}

Future<void> _mountBandRoom(
  WidgetTester tester,
  MockGigsInfoFirebaseService service, {
  DateTime Function()? clock,
  Size size = const Size(1200, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>(
      create: (_) => MockGigsInfoAppState(service),
      child: MaterialApp(home: BandRoomChatScreen(clock: clock)),
    ),
  );
  await pumpUiTransitions(tester);
}

Future<void> _tapBandRoom(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await pumpUiTransitions(tester);
}

Future<void> _dismissReminder(WidgetTester tester) async {
  final reminder = find.byType(RsvpReminderDialog);
  expect(reminder, findsOneWidget);
  Navigator.of(tester.element(reminder)).pop();
  await pumpUiTransitions(tester);
}
