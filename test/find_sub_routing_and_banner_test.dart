import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:musicians_flutter/models/app_notification.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/models/request_management_access.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/find_sub_screen.dart';
import 'package:musicians_flutter/utils/sub_request_card_helper.dart';

class MockRoutingFirebaseService extends Fake implements FirebaseService {
  // This routing fixture already declares user_1 as the canonical band_1 Leader.
  @override Stream<String?> get catalogueIdentityChanges => const Stream.empty();
  @override Stream<bool> watchRequestManagementAccess(RequestManagementAccess access) => const Stream.empty();
  @override
  Future<RequestManagementAccess> authorizeRequestManagement({String? bandId,String? requestId,String? expectedCreatorId,bool Function()? isCurrent}) async {
    if(bandId!='band_1' || (isCurrent!=null && !isCurrent())) throw const PrivateDataAccessException();
    final request = requestId == null ? null : [...subRequests, ...bandRequests]
        .firstWhere((request) => request.id == requestId);
    return RequestManagementAccess(userId:currentUserId!,bandId:bandId!,request:request);
  }

  final List<SubRequest> subRequests = [];
  final List<SubRequest> bandRequests = [];

  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async {
    visibleReads++;
    return bandRequests;
  }

  int visibleReads = 0;
  Completer<List<SubRequest>>? pendingOwn;
  final Map<String, String> userBands = {'band_1': 'Rock Band'};

  @override
  bool get isLoggedIn => true;

  @override
  String? get currentUserId => 'user_1';

  @override
  Stream<bool> subscribeToUnreadNotifications() => const Stream.empty();

  @override
  Stream<List<AppNotification>> subscribeToUserNotifications([String? userId]) => const Stream.empty();

  @override
  Stream<int> subscribeToUnreadNotificationCount([String? userId]) => Stream.value(0);

  @override
  Future<void> initializePushNotifications() async {}

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return UserProfile(
      displayName: 'Test User',
      email: 'test@example.com',
    );
  }

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async {
    return userBands;
  }

  @override
  Future<List<SubRequest>> getUserSubRequestsAsync(String userId) async {
    if (pendingOwn != null) return pendingOwn!.future;
    return subRequests;
  }

  @override
  Future<List<BandEvent>> getBandEventsListAsync(String bandId) async {
    return [];
  }

  @override
  Future<List<String>> getFavoriteUserIdsAsync() async {
    return [];
  }

  @override
  Future<Map<String, int>> getButtonClicksAsync(String userId) async {
    return {};
  }

  @override
  Future<Band?> getBandInfoAsync(String bandId) async {
    return Band(
      id: bandId,
      name: 'Rock Band',
      membersBand: {'user_1': BandMember(userId: 'user_1', role: 'Leader')},
    );
  }

  @override
  Future<List<UserProfile>> getAllUsersAsync() async {
    return [];
  }
}

class MockAppStateForRoutingTest extends AppState {
  final MockRoutingFirebaseService mockService;
  MockAppStateForRoutingTest(this.mockService);

  @override
  FirebaseService get firebaseService => mockService;

  @override
  String? get currentUserId => 'user_1';

  @override
  String? get activeBandId => 'band_1';

  @override
  String? get activeBandName => 'Rock Band';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  testWidgets('The member form shows the saved status for the selected performance', (tester) async {
    final service = _OwnPerformanceService();
    addTearDown(service.status.close);
    final state = AppState(firebaseService: service);
    addTearDown(state.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: const MaterialApp(home: FindSubScreen.forOwnEvent(
        bandId: 'band_1', eventId: 'main_event', scheduleItemId: 'second_performance',
      )),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Evening concert'), findsOneWidget);
    expect(find.text('Loading request status…'), findsOneWidget);
    expect(find.text('Publish Substitute Request'), findsNothing);

    service.status.add(null);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish Substitute Request'));
    await tester.pumpAndSettle();
    expect(service.published, isTrue);
    expect(find.text('Request status: Open'), findsNothing);
    service.status.add('published');
    await tester.pumpAndSettle();
    expect(find.text('Request status: Open'), findsOneWidget);
    service.status.add('assigned');
    await tester.pumpAndSettle();
    expect(find.text('Request status: Assigned'), findsOneWidget);
    expect(find.text('Publish Substitute Request'), findsNothing);
    service.status.addError(const PrivateDataAccessException());
    await tester.pumpAndSettle();
    expect(find.text('Could not load the saved request status.'), findsOneWidget);
    expect(find.text('Publish Substitute Request'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Discovery overlaps after authorization and drops stale results on band change', () async {
    final service = MockRoutingFirebaseService();
    final pending = service.pendingOwn = Completer<List<SubRequest>>();
    service.bandRequests.add(SubRequest(id: 'r', bandId: 'band_1', status: 'published'));
    final scope = await service.authorizeRequestManagement(bandId: 'band_1');
    var current = true;
    final result = loadActiveManageRequests(
      service: service, scope: scope, now: DateTime.now, isCurrent: () => current,
    );
    expect(service.visibleReads, 1);
    current = false;
    pending.complete([]);
    expect(await result, isEmpty);
  });

  testWidgets('FindSubScreen displays top banner when active sub-requests exist for band', (WidgetTester tester) async {
    final mockService = MockRoutingFirebaseService();
    mockService.subRequests.add(SubRequest(
      id: 'req_1',
      bandId: 'band_1',
      bandName: 'Rock Band',
      role: 'Guitar',
      status: 'published',
      userId: 'user_1',
    ));
    mockService.subRequests.add(mockService.subRequests.single);

    final appState = MockAppStateForRoutingTest(mockService);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: FindSubScreen(bandId: 'band_1'),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The banner action resolves its own canonical permission after the form loads.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Check that active requests banner is present
    expect(find.text('1 Active Request'), findsOneWidget);
    expect(find.text('Manage'), findsOneWidget);
  });

  testWidgets('Banner counts co-manager positions and excludes stale or other-band rows', (tester) async {
    final service = MockRoutingFirebaseService();
    service.subRequests.addAll([
      SubRequest(id: 'closed', bandId: 'band_1', status: 'closed'),
      SubRequest(id: 'pending', bandId: 'band_1', status: 'pending'),
      SubRequest(id: 'expired', bandId: 'band_1', status: 'published', date: '2000-01-01'),
      SubRequest(id: 'assigned', bandId: 'band_1', status: 'published', assignedUserId: 'other'),
      SubRequest(id: 'other-band', bandId: 'band_2', bandName: 'Rock Band', status: 'published'),
      SubRequest(id: 'no-band', bandName: 'Rock Band', status: 'published'),
    ]);
    service.bandRequests.add(SubRequest(id: 'co-manager', bandId: 'band_1',
        status: 'published', creatorUserId: 'co-manager'));
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: MockAppStateForRoutingTest(service),
      child: const MaterialApp(home: FindSubScreen(bandId: 'band_1')),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1 Active Request'), findsOneWidget);
    expect(find.textContaining(RegExp(r'[2-9] Active Requests')), findsNothing);
  });

  testWidgets('FindSubScreen does not display top banner when no active sub-requests exist', (WidgetTester tester) async {
    final mockService = MockRoutingFirebaseService();
    final appState = MockAppStateForRoutingTest(mockService);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(
          home: FindSubScreen(bandId: 'band_1'),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Check that active sub requests banner is NOT present
    expect(find.textContaining('active sub-request'), findsNothing);
  });
}

class _OwnPerformanceService extends MockRoutingFirebaseService {
  final status = StreamController<String?>();
  bool published = false;

  void _expectScope(String bandId, String eventId, String? scheduleItemId) {
    expect(bandId, 'band_1');
    expect(eventId, 'main_event');
    expect(scheduleItemId, 'second_performance');
  }

  @override
  Future<Map<String, dynamic>> ownEventSubstituteRequestAsync({
    required String bandId,
    required String eventId,
    String? scheduleItemId,
    String? stamp,
  }) async {
    _expectScope(bandId, eventId, scheduleItemId);
    if (stamp != null) {
      expect(stamp, 'verified');
      published = true;
      return {'success': true};
    }
    return {
      'requestId': 'own_request',
      'stamp': 'verified',
      'bandName': 'Rock Band',
      'title': 'Evening concert',
      'role': 'Trumpet',
      'date': '2031-05-10',
      'startTime': '19:00',
      'endTime': '21:30',
    };
  }

  @override
  Stream<String?> watchOwnEventSubstituteStatus({
    required String requestId,
    required String bandId,
    required String eventId,
    String? scheduleItemId,
  }) {
    _expectScope(bandId, eventId, scheduleItemId);
    expect(requestId, 'own_request');
    return status.stream;
  }
}
