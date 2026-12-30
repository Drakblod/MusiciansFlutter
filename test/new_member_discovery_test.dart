import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:musicians_flutter/main.dart';
import 'package:musicians_flutter/models/request_management_access.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/views/find_gigs_screen.dart';
import 'package:musicians_flutter/views/sub_request_responses_screen.dart';
import 'package:musicians_flutter/views/gig_map_page.dart';
import 'package:musicians_flutter/widgets/map_pin_details_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'find_gigs_feed_test.dart'
    show MockFindGigsFirebaseService, MockFindGigsAppState;
import 'manage_requests_lifecycle_01_test.dart' as manage;
import 'map_view_unified_feed_test.dart'
    show MockUnifiedAppState, MockUnifiedFirebaseService;
import 'support/bounded_ui_pump.dart';

const creator = 'user_alice_creator';
const musician = 'user_bob_recipient';

class _Gigs extends MockFindGigsFirebaseService {
  _Gigs(this.uid);
  final String uid;
  @override
  String get currentUserId => uid;

  @override
  Future<void> addResponseToSubRequestAsync(
    String subRequestId,
    String userId,
  ) async {
    expect(userId, musician);
    appliedIds.add(subRequestId);
  }

  @override
  Future<bool> isBandLeaderOrAdminAsync(String bandId, String userId) async =>
      userId == creator;
}

class _Manager extends manage.ManageService {
  @override
  Future<RequestManagementAccess> authorizeRequestManagement({
    String? bandId,
    String? requestId,
    String? expectedCreatorId,
    bool Function()? isCurrent,
  }) async {
    expect(bandId, requests.first.bandId);
    final request = requestId == null
        ? null
        : requests.singleWhere((r) => r.id == requestId);
    return RequestManagementAccess(
      userId: creator,
      bandId: bandId!,
      request: request,
    );
  }
}

class _ManagerState extends manage.ManageState {
  _ManagerState(super.service);
  @override
  String get currentUserId => creator;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Firebase.initializeApp();
  });
  // Pass --dart-define=MEMBER_FEEDS=build/lidingo-final.json after running
  // emulator_map_pin_security.test.js to replay its authenticated feed rows.
  const path = String.fromEnvironment('MEMBER_FEEDS');
  final data = path.isEmpty ? null : jsonDecode(File(path).readAsStringSync());
  SubRequest row(String name, [String feed = 'recipient']) {
    final raw = data != null
        ? data[name][feed]
        : {
            'subRequestId': name,
            'requestGroupId': 'group_$name',
            'bandName': 'Lidingö Live',
            'creatorUserId': creator,
            'bandId': 'band',
            'requestType': 'New Band Member',
            'voicePart': 'Electric Guitar',
            'location': 'Lidingö',
            'city': 'Lidingö',
            'latitude': 59.4,
            'longitude': 18.1,
            'locationPrecision': 'city',
            'status': 'published',
            'description': 'Lidingö $name',
            'showOnMapView': name != 'list',
            if (name != 'list') 'useBandMapAddress': true,
            'searchSource': name == 'favorite' ? 'favorites' : 'search_all',
            'isFavoritesOnly': name == 'favorite',
          };
    return SubRequest.fromJson(raw, raw['subRequestId']);
  }

  Future<_Gigs> gigs(
    WidgetTester tester,
    String uid,
    List<SubRequest> rows, {
    String instrument = 'Electric Guitar',
  }) async {
    tester.view.physicalSize = const Size(430, 1250);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _Gigs(uid)..storedRequests = rows;
    final state = MockFindGigsAppState(service)
      ..testUserId = uid
      ..testUserProfile = UserProfile(userId: uid, instruments: [instrument]);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          onGenerateRoute: MyApp.buildDiscoveryRoute,
          home: const FindGigsScreen(),
        ),
      ),
    );
    await pumpUiTransitions(tester);
    expect(find.text('Lidingö Live'), findsNothing);
    await tester.tap(find.text('New Member\nRequests'));
    await pumpUiTransitions(tester);
    return service;
  }

  testWidgets(
    'Lidingö creator manages all three requests but does not see their own gigs',
    (tester) async {
      final own = [
        for (final name in ['open', 'list', 'favorite']) row(name, 'own'),
      ];
      final service = _Manager()..requests = own;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: _ManagerState(service),
          child: MaterialApp(
            home: SubRequestResponsesScreen(bandId: own.first.bandId!),
          ),
        ),
      );
      await manage.settle(tester);
      await tester.tap(find.text('Member (3)'));
      await manage.settle(tester);
      expect(manage.card(own.first.id!), findsOneWidget);
      await manage.unmount(tester);
      await gigs(tester, creator, own);
      expect(find.text('Lidingö Live'), findsNothing);
    },
  );

  testWidgets(
    'Lidingö guitarist opens a matching New Member request in Map View',
    (tester) async {
      final open = row('open', 'visible');
      await gigs(tester, musician, [open, row('list'), row('favorite')]);
      expect(find.text('Lidingö Live'), findsNWidgets(3));
      expect(find.textContaining('Agavägen'), findsNothing);
      await tester.tap(find.text('Lidingö Live').first);
      await pumpUiTransitions(tester);
      expect(find.text('Show on Map'), findsOneWidget);
      await tester.tap(find.text('Show on Map'));
      await pumpUiTransitions(tester);
      final marker = tester
          .widget<GoogleMap>(find.byType(GoogleMap))
          .markers
          .single;
      expect(marker.markerId.value, open.id);
      expect(marker.position, const LatLng(59.3642, 18.131));
      // The test transport does not provide a street lookup. Keep the city fallback.
      await tester.pump(const Duration(seconds: 9));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Lidingö guitarist applies once and sees the position in Applied',
    (tester) async {
      final favorite = row('favorite');
      final service = await gigs(tester, musician, [favorite]);
      final apply = find.byKey(ValueKey('find_gigs_apply_${favorite.id}'));
      await tester.tap(apply);
      await pumpUiTransitions(tester);
      expect(service.appliedIds, {favorite.id});
      expect(apply, findsNothing);
      await tester.tap(find.widgetWithText(Tab, 'Applied'));
      await pumpUiTransitions(tester);
      expect(find.text('Lidingö Live'), findsOneWidget);
      expect(apply, findsNothing);
    },
  );

  testWidgets('Lidingö list-only recruitment does not link to a map', (
    tester,
  ) async {
    await gigs(tester, musician, [row('list')]);
    await tester.tap(find.text('Lidingö Live'));
    await pumpUiTransitions(tester);
    expect(find.text('Show on Map'), findsNothing);
  });

  testWidgets('Lidingö drummer does not see the guitar position in Find Gigs', (
    tester,
  ) async {
    await gigs(tester, 'user_carol_unrelated', [
      row('open', 'visible'),
    ], instrument: 'Drums');
    expect(find.text('Lidingö Live'), findsNothing);
  });

  testWidgets('An empty New Member tab can refresh after publication', (
    tester,
  ) async {
    final service = await gigs(tester, musician, []);
    service.storedRequests = [row('open')];
    await tester.drag(find.text('No gigs in this list.'), const Offset(0, 550));
    await pumpUiTransitions(tester);
    await pumpUiTransitions(tester);
    expect(find.text('Lidingö Live'), findsOneWidget);
  });

  testWidgets(
    'Find Gigs excludes inactive, draft and already filled New Member positions',
    (tester) async {
      final open = row('open');
      await gigs(tester, musician, [
        open.copyWith(status: 'draft'),
        row('list').copyWith(isSelected: true),
        row('favorite').copyWith(assignedUserId: 'other'),
      ]);
      expect(find.text('Lidingö Live'), findsNothing);
    },
  );

  testWidgets(
    'Lidingö map shows public and favorite pins, hides list-only and clears revoked pins',
    (tester) async {
      final service = MockUnifiedFirebaseService()..setCurrentUserId(musician);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: MockUnifiedAppState(service),
          child: const MaterialApp(home: GigMapPage(showDemoData: false)),
        ),
      );
      await tester.pump();
      GoogleMap map() => tester.widget<GoogleMap>(find.byType(GoogleMap));
      final open = row('open', 'visible');
      final favorite = row('favorite');
      service.subRequestController.add([open, row('list'), favorite]);
      await tester.pump();
      expect(map().markers, hasLength(2));
      // Shared addresses fan out around the original point so each pin is selectable.
      final points = map().markers.map((m) => m.position).toList();
      expect(points.first, isNot(points.last));
      expect(
        (points.first.latitude + points.last.latitude) / 2,
        closeTo(59.3642, 0.00001),
      );
      expect(
        (points.first.longitude + points.last.longitude) / 2,
        closeTo(18.131, 0.00001),
      );
      map().markers
          .singleWhere((m) => m.markerId.value.endsWith(favorite.id!))
          .onTap!();
      await tester.pump();
      expect(
        tester.widget<MapPinDetailsCard>(find.byType(MapPinDetailsCard)).gig.id,
        favorite.id,
      );
      service.subRequestController.add([open]);
      await tester.pump();
      expect(map().markers.single.position, const LatLng(59.3642, 18.131));
      expect(find.byType(MapPinDetailsCard), findsNothing);
      service.subRequestController.add([open.copyWith(status: 'assigned')]);
      await tester.pump();
      expect(map().markers, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'New Member stream handles open and active statuses and honors favorite metadata',
    () {
      expect(row('favorite').searchSource, 'favorites');
      expect(row('open').copyWith(status: 'open').isLive, isTrue);
      expect(row('open').copyWith(status: 'active').isLive, isTrue);
    },
  );
}
