import 'support/bounded_ui_pump.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';

import 'package:musicians_flutter/models/public_calendar_event.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/repositories/public_event_repository.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/calendar_screen.dart';
import 'package:musicians_flutter/views/public_event_calendar_screen.dart';
import 'package:musicians_flutter/views/public_event_details_screen.dart';
import 'package:musicians_flutter/widgets/event_category_picker_sheet.dart';

class SpyingFirebaseService extends FirebaseService {
  int callCount = 0;
  int profileReadCount = 0;
  int membershipReadCount = 0;

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    callCount++; profileReadCount++;
    return UserProfile(userId: 'u1', displayName: 'Test User');
  }

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async {
    callCount++; membershipReadCount++;
    return {'b1': 'Test Band'};
  }

  @override
  Future<List<PublicCalendarEvent>> getPublicCalendarEventsAsync() async => [];

  @override
  Future<String> savePublicCalendarEventAsync(PublicCalendarEvent event) async => event.id;
}

class MockAppStateForCalendarTest extends AppState {
  final SpyingFirebaseService spyService;

  MockAppStateForCalendarTest(this.spyService);

  @override
  FirebaseService get firebaseService => spyService;

  @override
  UserProfile? get currentUserProfile => UserProfile(
        userId: 'test_user_1',
        displayName: 'Test Musician',
        email: 'test@example.com',
      );

  @override
  String? get currentUserId => 'test_user_1';

  @override
  List<String> get selectedBubbles => [
        'find_musicians',
        'band_room',
        'create_event',
        'browse_musicians',
        'find_gigs',
        'collabs',
        'event_calendar',
        'marketplace',
      ];
}

class FailingThenSucceedingRepository implements PublicEventRepository {
  bool shouldFail = true;
  final MockPublicEventRepository fallback;

  FailingThenSucceedingRepository(DateTime ref)
      : fallback = MockPublicEventRepository(referenceNow: ref);

  @override
  Future<List<PublicCalendarEvent>> getUpcomingEvents() async {
    if (shouldFail) {
      shouldFail = false;
      throw Exception('Network error');
    }
    return fallback.getUpcomingEvents();
  }

  @override
  Future<String> createEvent(PublicCalendarEvent event) async => fallback.createEvent(event);

  @override
  Future<void> updateEvent(PublicCalendarEvent event) async => fallback.updateEvent(event);

  @override
  Future<void> deleteEvent(String eventId) async => fallback.deleteEvent(eventId);
}

class CalendarExpiryTestRepository extends EmptyPublicEventRepository {
  int loads = 0;

  @override
  Future<List<PublicCalendarEvent>> getUpcomingEvents() {
    loads++;
    return super.getUpcomingEvents();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  // August 1, 2026: +2 is Aug 3 (Aug), +9 is Aug 10 (Aug), +35 is Sept 5 (Sept)
  final fixedRef = DateTime(2026, 8, 1, 12, 0);

  Widget createTestWidget({
    PublicEventRepository? repository,
    SpyingFirebaseService? spyService,
    Widget? home,
    DateTime Function()? clock,
  }) {
    final service = spyService ?? SpyingFirebaseService();
    return ChangeNotifierProvider<AppState>(
      create: (_) => MockAppStateForCalendarTest(service),
      child: MaterialApp(
        routes: {
          '/event-calendar': (context) => PublicEventCalendarScreen(
                repository: repository ?? MockPublicEventRepository(referenceNow: fixedRef),
                clock: clock ?? () => fixedRef,
              ),
          '/public-event-details': (context) => const PublicEventDetailsScreen(),
          '/calendar': (context) => const CalendarScreen(bandId: 'b1'),
        },
        home: home ??
            PublicEventCalendarScreen(
              repository: repository ?? MockPublicEventRepository(referenceNow: fixedRef),
              clock: clock ?? () => fixedRef,
            ),
      ),
    );
  }

  group('PublicEventCalendarScreen Widget Tests', () {
    testWidgets('shows ongoing and upcoming events, then expires each at its end without reloading', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final reference = fixedRef.toUtc();
      final elapsedOrigin = tester.binding.clock.now();
      DateTime clock() => reference.add(tester.binding.clock.now().difference(elapsedOrigin));
      final ongoingEnd = reference.add(const Duration(seconds: 10));
      final upcomingEnd = reference.add(const Duration(seconds: 25));
      final repo = CalendarExpiryTestRepository();

      await repo.createEvent(PublicCalendarEvent.fromJson({
        'id': 'finished',
        'title': 'Already finished',
        'startDateTime': reference.subtract(const Duration(hours: 2)).millisecondsSinceEpoch,
        'endDateTime': reference.millisecondsSinceEpoch,
      }));
      await repo.createEvent(PublicCalendarEvent.fromJson({
        'id': 'ongoing',
        'title': 'Currently playing',
        'startDateTime': reference.subtract(const Duration(hours: 1)).toIso8601String(),
        'endDateTime': ongoingEnd.add(const Duration(hours: 2)).toIso8601String().replaceFirst('Z', '+02:00'),
      }));
      await repo.createEvent(PublicCalendarEvent.fromJson({
        'id': 'upcoming',
        'title': 'Starting soon',
        'startDateTime': reference.add(const Duration(seconds: 15)).toLocal().toIso8601String(),
        'endDateTime': upcomingEnd.toLocal().toIso8601String(),
      }));

      await tester.pumpWidget(createTestWidget(repository: repo, clock: clock));
      await pumpUiTransitions(tester);
      expect(find.text('Already finished'), findsNothing);
      expect(find.text('Currently playing'), findsOneWidget);
      expect(find.text('Starting soon'), findsOneWidget);
      expect(find.text('Load More'), findsNothing);

      const tick = Duration(milliseconds: 1);
      await tester.pump(ongoingEnd.difference(clock()) - tick);
      expect(find.text('Currently playing'), findsOneWidget);
      await tester.pump(tick);
      expect(find.text('Currently playing'), findsNothing);
      expect(find.text('Starting soon'), findsOneWidget);

      await tester.pump(upcomingEnd.difference(clock()));
      expect(find.text('Starting soon'), findsNothing);
      expect(find.text('No public events available yet.'), findsOneWidget);
      expect(repo.loads, 1);
    });

    testWidgets('uses the stored start for legacy events without an end', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final elapsedOrigin = tester.binding.clock.now();
      DateTime clock() => fixedRef.add(tester.binding.clock.now().difference(elapsedOrigin));
      final start = fixedRef.add(const Duration(seconds: 10));
      final repo = CalendarExpiryTestRepository();
      await repo.createEvent(PublicCalendarEvent.fromJson({
        'id': 'legacy-past',
        'title': 'Legacy already started',
        'startDateTime': fixedRef.subtract(const Duration(minutes: 1)).toIso8601String(),
      }));
      await repo.createEvent(PublicCalendarEvent.fromJson({
        'id': 'legacy-future',
        'title': 'Legacy upcoming',
        'startDateTime': start.toIso8601String(),
      }));
      await repo.createEvent(PublicCalendarEvent.fromJson({
        'id': 'inverted',
        'title': 'Uncertain end',
        'startDateTime': start.toIso8601String(),
        'endDateTime': fixedRef.subtract(const Duration(seconds: 1)).toIso8601String(),
      }));

      await tester.pumpWidget(createTestWidget(repository: repo, clock: clock));
      await pumpUiTransitions(tester);
      expect(find.text('Legacy already started'), findsNothing);
      expect(find.text('Legacy upcoming'), findsOneWidget);
      expect(find.text('Uncertain end'), findsOneWidget);

      await tester.pump(start.difference(clock()));
      expect(find.text('Legacy upcoming'), findsNothing);
      expect(find.text('Uncertain end'), findsOneWidget);
      expect(repo.loads, 1);
    });

    testWidgets('1. Renders title and subtitle without a production demo badge', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      expect(find.text('EVENT CALENDAR'), findsOneWidget);
      expect(find.text('Discover live music, sessions, workshops and more.'), findsOneWidget);
      expect(find.text('DEMO EVENTS'), findsNothing);
    });

    testWidgets('2. Displays category picker with options and no duplicate chips row', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      // Horizontal chips row is removed
      expect(find.text('All'), findsNothing);
      expect(find.text('Live/Gigs'), findsNothing);

      // Tapping search field opens picker sheet with all category options
      await tester.tap(find.byType(TextField));
      await pumpUiTransitions(tester);

      expect(find.byType(EventCategoryPickerSheet), findsOneWidget);
      expect(find.text('All Events'), findsOneWidget);
      expect(find.text('Live/Gigs'), findsOneWidget);
      expect(find.text('Sessions'), findsOneWidget);
      expect(find.text('Workshops'), findsOneWidget);
    });

    testWidgets('3. Initial pagination shows 2 events and Load More button', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
      expect(find.text('Open Co-writing Session'), findsOneWidget);
      expect(find.text('Music Production Workshop'), findsNothing);
      expect(find.text('Load More'), findsOneWidget);
    });

    testWidgets('4. Tapping Load More reveals 3rd event and hides Load More', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      final loadMoreBtn = find.text('Load More');
      expect(loadMoreBtn, findsOneWidget);
      await tester.tap(loadMoreBtn);
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
      expect(find.text('Open Co-writing Session'), findsOneWidget);
      expect(find.text('Music Production Workshop'), findsOneWidget);
      expect(find.text('Load More'), findsNothing);
    });

    testWidgets('5. Filtering Live/Gigs shows only Stockholm Jazz Night without Load More', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.tap(find.byTooltip('Select Category'));
      await pumpUiTransitions(tester);
      await tester.tap(find.descendant(
        of: find.byType(EventCategoryPickerSheet),
        matching: find.text('Live/Gigs'),
      ));
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
      expect(find.text('Open Co-writing Session'), findsNothing);
      expect(find.text('Music Production Workshop'), findsNothing);
      expect(find.text('Load More'), findsNothing);
    });

    testWidgets('6. Filtering Sessions shows only Open Co-writing Session without Load More', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.tap(find.byTooltip('Select Category'));
      await pumpUiTransitions(tester);
      await tester.tap(find.descendant(
        of: find.byType(EventCategoryPickerSheet),
        matching: find.text('Sessions'),
      ));
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsNothing);
      expect(find.text('Open Co-writing Session'), findsOneWidget);
      expect(find.text('Music Production Workshop'), findsNothing);
      expect(find.text('Load More'), findsNothing);
    });

    testWidgets('7. Filtering Workshops shows only Music Production Workshop without Load More', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.tap(find.byTooltip('Select Category'));
      await pumpUiTransitions(tester);
      await tester.tap(find.descendant(
        of: find.byType(EventCategoryPickerSheet),
        matching: find.text('Workshops'),
      ));
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsNothing);
      expect(find.text('Open Co-writing Session'), findsNothing);
      expect(find.text('Music Production Workshop'), findsOneWidget);
      expect(find.text('Load More'), findsNothing);
    });

    testWidgets('8. Search matches by title, organizer, venue, city, genre, and descriptions', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      // Search title
      await tester.enterText(find.byType(TextField), 'jazz');
      await pumpUiTransitions(tester);
      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
      expect(find.text('Open Co-writing Session'), findsNothing);

      // Search organizer
      await tester.enterText(find.byType(TextField), 'songwriters');
      await pumpUiTransitions(tester);
      expect(find.text('Open Co-writing Session'), findsOneWidget);
      expect(find.text('Stockholm Jazz Night'), findsNothing);

      // Search venue
      await tester.enterText(find.byType(TextField), 'nordic sound');
      await pumpUiTransitions(tester);
      expect(find.text('Music Production Workshop'), findsOneWidget);

      // Search city
      await tester.enterText(find.byType(TextField), 'göteborg');
      await pumpUiTransitions(tester);
      expect(find.text('Open Co-writing Session'), findsOneWidget);

      // Search genre
      await tester.enterText(find.byType(TextField), 'electronic');
      await pumpUiTransitions(tester);
      expect(find.text('Music Production Workshop'), findsOneWidget);

      // Search full description keyword
      await tester.enterText(find.byType(TextField), 'spontaneous musical encounters');
      await pumpUiTransitions(tester);
      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
    });

    testWidgets('9. Combining search and type filters works correctly', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.tap(find.byTooltip('Select Category'));
      await pumpUiTransitions(tester);
      await tester.tap(find.descendant(
        of: find.byType(EventCategoryPickerSheet),
        matching: find.text('Live/Gigs'),
      ));
      await pumpUiTransitions(tester);

      await tester.enterText(find.byType(TextField), 'workshop');
      await pumpUiTransitions(tester);

      expect(find.text('No events match your search.'), findsOneWidget);
      expect(find.text('Stockholm Jazz Night'), findsNothing);
    });

    testWidgets('10. Clear filters restores results and resets pagination', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.enterText(find.byType(TextField), 'nonexistent query 123');
      await pumpUiTransitions(tester);

      expect(find.text('No events match your search.'), findsOneWidget);
      final clearBtn = find.text('Clear filters');
      expect(clearBtn, findsOneWidget);

      await tester.tap(clearBtn);
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
      expect(find.text('Open Co-writing Session'), findsOneWidget);
      expect(find.text('Load More'), findsOneWidget);
    });

    testWidgets('11. Month headings are rendered once per visible month', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      // August 2026 for events 1 & 2
      expect(find.text('AUGUST 2026'), findsOneWidget);
      expect(find.text('SEPTEMBER 2026'), findsNothing);

      // Load more to reveal event 3 in September
      await tester.tap(find.text('Load More'));
      await pumpUiTransitions(tester);

      expect(find.text('AUGUST 2026'), findsOneWidget);
      expect(find.text('SEPTEMBER 2026'), findsOneWidget);
    });

    testWidgets('12. Empty repository shows No public events available yet.', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget(repository: EmptyPublicEventRepository()));
      await pumpUiTransitions(tester);

      expect(find.text('No public events available yet.'), findsOneWidget);
      expect(find.text('Upcoming concerts, sessions and workshops will appear here.'), findsOneWidget);
    });

    testWidgets('13. Failing repository shows error and retry button recovers when repository succeeds', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final retryRepo = FailingThenSucceedingRepository(fixedRef);
      await tester.pumpWidget(createTestWidget(repository: retryRepo));
      await pumpUiTransitions(tester);

      expect(find.text('Could not fetch calendar events. Check connection and retry.'), findsOneWidget);
      final retryBtn = find.text('Retry');
      expect(retryBtn, findsOneWidget);

      await tester.tap(retryBtn);
      await pumpUiTransitions(tester);

      expect(find.text('Could not fetch calendar events. Check connection and retry.'), findsNothing);
      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
    });

    testWidgets('14. Pull-to-refresh re-fetches upcoming events', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.fling(find.byType(CustomScrollView), const Offset(0, 300), 1000);
      await pumpUiTransitions(tester);

      expect(find.text('Stockholm Jazz Night'), findsOneWidget);
      expect(find.text('Open Co-writing Session'), findsOneWidget);
    });

    testWidgets('15. Tapping event card navigates to PublicEventDetailsScreen with event argument', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createTestWidget());
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Stockholm Jazz Night'));
      await pumpUiTransitions(tester);

      expect(find.text('Event Description / Details'), findsOneWidget);
      expect(find.text('Stockholm Jazz Collective'), findsOneWidget);
      expect(find.text('Jazzgränd 4 (Demo Venue), Gamla Stan'), findsOneWidget);
      expect(find.text('150 SEK'), findsOneWidget);
    });

    testWidgets('16. Calendar checks only membership permission and uses its supplied event repository', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final spy = SpyingFirebaseService();
      await tester.pumpWidget(createTestWidget(spyService: spy));
      await pumpUiTransitions(tester);

      expect(spy.callCount, 1);
      expect(spy.membershipReadCount, 1);
      expect(spy.profileReadCount, 0);
    });
  });
}
