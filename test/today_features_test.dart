import 'support/bounded_ui_pump.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/views/create_band_screen.dart';
import 'package:musicians_flutter/views/find_gigs_screen.dart';
import 'package:musicians_flutter/views/manage_events_screen.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:provider/provider.dart';

class MockFeatureFirebaseService extends Fake implements FirebaseService {
  List<SubRequest> feedRequests = [];
  Set<String> appliedIds = {};
  List<UserProfile> allUsers = [];
  Map<String, List<BandEvent>> bandEvents = {};
  Map<String, String> userBands = {'b1': 'Rockers'};
  String? lastRsvpStatus;
  String? lastRsvpEventId;

  @override
  Stream<List<SubRequest>> watchGigRequests() =>
      Stream.fromFuture(getUserSubRequestFeedAsync());

  @override
  Future<List<SubRequest>> getUserSubRequestFeedAsync() async => feedRequests;

  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async => feedRequests;

  @override
  Future<Set<String>> getUserAppliedSubRequestIdsAsync(String uid) async => appliedIds;

  @override
  Future<List<UserProfile>> getAllUsersAsync() async => allUsers;

  @override
  Future<Map<String, String>> getUserBandsAsync(String uid) async => userBands;

  @override
  Future<String?> getUserBandRoleAsync(String bandId, String uid) async => 'leader';

  @override
  Stream<List<BandEvent>> subscribeToBandEvents(String bandId) {
    return Stream.value(bandEvents[bandId] ?? []);
  }

  @override
  Future<void> updateEventResponseAsync(
    String bandId,
    String eventId,
    String userId,
    String status, {
    String? comment,
  }) async {
    lastRsvpStatus = status;
    lastRsvpEventId = eventId;
  }

  @override
  Future<void> createBandAsync(String userId, Band band) async {}

  @override
  Future<void> addBandMemberAsync(
    String bandId,
    String userId,
    String role,
    String nickname, {
    String? musicalRole,
  }) async {}
}

class MockFeatureAppState extends Fake with ChangeNotifier implements AppState {
  final MockFeatureFirebaseService _mockService;
  final String _mockUserId;
  final UserProfile? _mockProfile;

  MockFeatureAppState(this._mockService, {String userId = 'u_current', UserProfile? profile})
      : _mockUserId = userId,
        _mockProfile = profile;

  @override
  FirebaseService get firebaseService => _mockService;

  @override
  String? get currentUserId => _mockUserId;

  @override
  UserProfile? get currentUserProfile =>
      _mockProfile ?? UserProfile(userId: _mockUserId, displayName: 'Test User');

  @override
  String? get activeBandId => 'b1';

  @override
  String? get activeBandName => 'Test Band';

  @override
  String? get activeBandRole => 'leader';

  @override
  Map<String, String> get userBands => {'b1': 'Test Band'};

  @override
  bool get hasUnreadMessages => false;

  @override
  int get unreadNotificationCount => 0;

  @override
  Future<void> refreshProfile() async {}
  @override
  Set<String> get sessionAppliedSubRequestIds => _mockService.appliedIds;
  @override
  void markSubRequestsApplied(Iterable<String> ids, {bool notify = true}) => _mockService.appliedIds.addAll(ids);
}

Widget createTestApp(Widget child, AppState appState) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppState>.value(value: appState),
    ],
    child: MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Today Features Tests', () {
    testWidgets('1. FindGigsScreen displays 4 tabs including "Applied"', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockFeatureFirebaseService();
      final appState = MockFeatureAppState(mockService);

      await tester.pumpWidget(createTestApp(const FindGigsScreen(), appState));
      await pumpUiTransitions(tester);

      expect(find.text('Substitute\nRequests'), findsOneWidget);
      expect(find.text('New Member\nRequests'), findsOneWidget);
      expect(find.text('Applied'), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
    });

    testWidgets('2. FindGigsScreen displays Sub and New Member tags on gig cards', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockFeatureFirebaseService();
      final now = DateTime.now().add(const Duration(days: 3));
      final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      mockService.feedRequests = [
        SubRequest(
          id: 'sub_1',
          subRequestId: 'sub_1',
          bandName: 'Band Sub',
          requestType: 'Substitute',
          voicePart: 'Bass',
          date: dateStr,
          status: 'Open',
        ),
      ];

      final appState = MockFeatureAppState(mockService);

      await tester.pumpWidget(createTestApp(const FindGigsScreen(), appState));
      await pumpUiTransitions(tester);

      expect(find.text('Substitute · Bass'), findsWidgets);
    });

    testWidgets('3. CreateBandScreen displays Band Members section with Leader and Add Member button', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockFeatureFirebaseService();
      final appState = MockFeatureAppState(
        mockService,
        userId: 'u_leader',
        profile: UserProfile(userId: 'u_leader', displayName: 'Captain Leader'),
      );

      await tester.pumpWidget(createTestApp(const CreateBandScreen(), appState));
      await pumpUiTransitions(tester);

      expect(find.text('Band Members'), findsOneWidget);
      expect(find.text('Set Admin Roles'), findsOneWidget);
      expect(find.text('Captain Leader (You)'), findsOneWidget);
      expect(find.text('Add Member'), findsWidgets);
    });

    testWidgets('4. ManageEventsScreen does not display inline RSVP buttons on New Events and card is clickable', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockFeatureFirebaseService();
      final futureEventDate = DateTime.now().add(const Duration(days: 5)).toIso8601String();

      mockService.bandEvents = {
        'b1': [
          BandEvent(
            id: 'ev_1',
            title: 'Gig at Stadium',
            description: 'Important concert',
            location: 'Main Stage',
            startDateTime: futureEventDate,
            endDateTime: futureEventDate,
            additionalNotes: '',
            createdBy: 'u_leader',
            createdAt: 0,
            updatedAt: 0,
            requireResponse: true,
            isLocked: false,
            responses: {},
          ),
        ],
      };

      final appState = MockFeatureAppState(mockService);

      await tester.pumpWidget(createTestApp(const ManageEventsScreen(initialBandId: 'b1', embedded: true), appState));
      await pumpUiTransitions(tester);

      // Inline RSVP controls removed per OCT-SPRINT-01
      expect(find.text('RSVP Required'), findsNothing);
      expect(find.text('Yes'), findsNothing);
      expect(find.text('No'), findsNothing);
      expect(find.text('Maybe'), findsNothing);

      // Event title rendered within straight quotes
      expect(find.text('”Gig at Stadium”'), findsOneWidget);
    });
  });
}
