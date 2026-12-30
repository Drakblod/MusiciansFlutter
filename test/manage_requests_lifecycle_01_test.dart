// ignore_for_file: depend_on_referenced_packages
import 'tab_label_expectations.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/models/request_management_access.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/app_notification.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/utils/sub_request_card_helper.dart';
import 'package:musicians_flutter/utils/sub_request_map_target.dart';
import 'package:musicians_flutter/views/sub_request_responses_screen.dart';
import 'package:musicians_flutter/views/sub_request_response_details_screen.dart';
import 'package:musicians_flutter/widgets/request_map_visibility_field.dart';

class ManageService extends Fake implements FirebaseService {
  // Lifecycle fixtures model an already authorized exact-band manager. The
  // focused security suite exercises the production authorization implementation.
  @override
  Stream<String?> get catalogueIdentityChanges => const Stream.empty();
  @override
  Stream<bool> watchRequestManagementAccess(RequestManagementAccess access) => const Stream.empty();
  @override
  Future<RequestManagementAccess> authorizeRequestManagement({String? bandId,
    String? requestId, String? expectedCreatorId, bool Function()? isCurrent}) async {
    if (bandId != 'band' || (isCurrent != null && !isCurrent())) {
      throw const PrivateDataAccessException();
    }
    final request = requestId == null ? null : [...requests,...bandRequests]
        .firstWhere((r) => (r.subRequestId ?? r.id) == requestId);
    return RequestManagementAccess(userId:'manager',bandId:bandId!,request:request);
  }

  @override
  Stream<int> subscribeToSubRequestResponseCount(String id) => const Stream<int>.empty();

  @override
  Future<Map<String, dynamic>> getSubRequestResponsesAsync(String id) async {
    responseReads.add(id);
    return responsesByRequest[id] ?? {};
  }

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async =>
      responderProfiles[userId];

  List<SubRequest> requests = [];
  List<SubRequest> bandRequests = [];
  final responsesByRequest = <String, Map<String, dynamic>>{};
  final responderProfiles = <String, UserProfile>{};
  final responseReads = <String>[];
  final countReads = <String>[];
  final deletes = <String>[];
  final mapUpdates = <(String, bool)>[];
  final markedNotifications = <String>[];
  final notifications = <AppNotification>[];
  @override
  Future<void> markNotificationReadAsync(String id) async {
    markedNotifications.add(id);
  }

  int unexpectedCalls = 0;
  bool admin = false;
  Completer<List<SubRequest>>? delayed;
  Completer<int>? delayedCount;
  @override
  Future<List<SubRequest>> getUserSubRequestsAsync(String uid) =>
      delayed?.future ?? Future.value(List.of(requests));
  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async =>
      List.of(bandRequests);
  @override
  Future<bool> isBandLeaderOrAdminAsync(String band, String uid) async => admin;
  @override
  Future<int> getSubRequestResponseCountAsync(String id) {
    countReads.add(id);
    return delayedCount?.future ??
        Future.value(responsesByRequest[id]?.length ?? 3);
  }

  final memberChanges = <CanonicalLocation?>[];

  @override
  Future<void> setSubRequestMapVisibilityAsync(String id, bool enabled, {
    CanonicalLocation? pin,
    bool editMemberPin = false,
  }) async {
    if (editMemberPin) memberChanges.add(pin);
    mapUpdates.add((id, enabled));
    requests = requests.map((r) =>
        r.subRequestId == id ? r.copyWith(showOnMapView: enabled,
          latitude: editMemberPin ? r.latitude : pin?.latitude,
          longitude: editMemberPin ? r.longitude : pin?.longitude,
          locationPrecision: editMemberPin ? r.locationPrecision : pin?.precision,
          locationStatus: editMemberPin ? r.locationStatus : pin?.status,
        ) : r).toList();
  }

  @override
  Future<bool> deleteSubRequestAsync(String uid, String id) async {
    deletes.add(id);
    requests.removeWhere((r) => r.subRequestId == id);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    unexpectedCalls++;
    return super.noSuchMethod(invocation);
  }
}

class ManageState extends ChangeNotifier implements AppState {
  @override
  String? get activeBandId => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  @override
  UserProfile? get currentUserProfile => null;
  @override
  int get unreadNotificationCount => 0;
  @override
  bool get hasUnreadMessages => false;
  @override
  List<AppNotification> get userNotifications => service.notifications;
  final ManageService service;
  ManageState(this.service);
  @override
  String? get currentUserId => 'manager';
  @override
  FirebaseService get firebaseService => service;
}

final fixedNow = DateTime(2026, 11, 4, 12);
SubRequest request({
  String id = 'position',
  String status = 'published',
  String? date = '2026-11-10',
  String? start = '18:00',
  String? end = '22:00',
  String? assigned,
  String role = 'Substitute',
  String? group,
  String? band,
}) => SubRequest(
  subRequestId: id,
  status: status,
  date: date,
  startTime: start,
  endTime: end,
  assignedUserId: assigned,
  role: role,
  requestType: role,
  requestGroupId: group,
  bandId: band ?? 'band',
  bandName: 'Band $id',
  creatorUserId: 'manager',
);

// The shared top bar animates continuously; pump a bounded animation window.
Future<void> settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> mount(
  WidgetTester tester,
  ManageService service, {
  DateTime Function()? clock,
  String band = 'band',
  void Function(SubRequest)? navigated,
  bool openRealDetails = false,
}) async {
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: ManageState(service),
      child: MaterialApp(
        home: SubRequestResponsesScreen(
          bandId: band,
          clock: clock ?? () => fixedNow,
        ),
        routes: {
          '/sub-request-response-details': (context) {
            final req =
                (ModalRoute.of(context)!.settings.arguments
                        as Map)['subRequest']
                    as SubRequest;
            navigated?.call(req);
            if (openRealDetails) {
              return SubRequestResponseDetailsScreen(subRequest: req);
            }
            return const Scaffold(body: Text('Isolated detail route'));
          },
        },
      ),
    ),
  );
  await settle(tester);
}

Finder card(String id) => find.byKey(ValueKey('view_responses_$id'));
Future<void> unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets('Manage edits only the chosen request and reloads the saved map choice', (tester) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = ManageService()
      ..requests = [
        request(id: 'selected').copyWith(latitude: 61.8271, longitude: 16.0984, showOnMapView: false),
        request(id: 'other').copyWith(showOnMapView: true),
      ];
    final edit = find.text('Show Location/Pin in Map View');
    final field = find.byType(RequestMapVisibilityField);
    for (final enabled in [true, false]) {
      await mount(tester, service, openRealDetails: true);
      await tester.tap(card('selected'));
      await settle(tester);
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await settle(tester);
      expect(tester.widget<RequestMapVisibilityField>(field).enabled, !enabled);
      expect(find.text('Exact pin available.'), findsOneWidget);
      await tester.tap(field);
      await settle(tester);
      await tester.tap(find.text('Save'));
      await settle(tester);
      expect(service.requests.first.showOnMapView, enabled);
      expect(service.requests.last.showOnMapView, isTrue);
      await unmount(tester);
    }
    expect(service.mapUpdates, [('selected', true), ('selected', false)]);
  });

  testWidgets('Published Ljusdal request can get an explicitly placed pin without republishing', (tester) async {
    tester.view.physicalSize = const Size(430, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const address = 'Torggatan 14, Ljusdal';
    const selected = LatLng(61.8271, 16.0984);
    final service = ManageService()
      ..requests = [
        request(id: 'selected').copyWith(location: address, showOnMapView: true),
        request(id: 'other').copyWith(showOnMapView: true),
      ];
    expect(SubRequestMapTarget.forDiscovery(service.requests.first), isNull);

    Future<void> openEditor() async {
      await mount(tester, service, openRealDetails: true);
      await tester.tap(card('selected'));
      await settle(tester);
      final edit = find.text('Show Location/Pin in Map View');
      await tester.ensureVisible(edit);
      await tester.tap(edit);
      await settle(tester);
    }

    await openEditor();
    expect(find.text('If the exact address is unavailable use “Set Map View Pin” as backup.'), findsOneWidget);
    await tester.tap(find.text('Set Map View Pin'));
    await settle(tester);
    final usePin = find.widgetWithText(FilledButton, 'Use this pin');
    expect(tester.widget<FilledButton>(usePin).onPressed, isNull);
    final map = find.byType(GoogleMap);
    expect(tester.widget<GoogleMap>(map).markers, isEmpty);
    tester.widget<GoogleMap>(map).onTap!(selected);
    await settle(tester);
    expect(tester.widget<GoogleMap>(map).markers.single.position, selected);
    await tester.tap(usePin);
    await settle(tester);
    expect(find.text('Change Map View Pin'), findsOneWidget);
    expect(service.mapUpdates, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await settle(tester);
    expect(service.mapUpdates, isEmpty);
    await unmount(tester);

    await openEditor();
    await tester.tap(find.text('Set Map View Pin'));
    await settle(tester);
    tester.widget<GoogleMap>(map).onTap!(selected);
    await settle(tester);
    await tester.tap(usePin);
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(service.mapUpdates, [('selected', true)]);
    final saved = service.requests.first;
    expect(saved.location, address);
    expect(saved.status, 'published');
    expect(service.requests.last.hasValidCoordinates, isFalse);
    final marker = SubRequestMapTarget.forDiscovery(saved)!;
    expect([marker.latitude, marker.longitude], [selected.latitude, selected.longitude]);
    await unmount(tester);

    await openEditor();
    expect(find.text('Exact pin available.'), findsOneWidget);
    expect(find.text('Set Map View Pin'), findsNothing);
    await unmount(tester);
  });

  testWidgets('A manager can move and reset an existing New Member pin without republishing', (tester) async {
    final service = ManageService();
    service.requests.add(request(id: 'sax', role: 'New Member', date: null).copyWith(
      city: 'Solna', location: 'Solna', latitude: 59.4, longitude: 18.0,
      showOnMapView: true, locationPrecision: LocationPrecision.city,
    ));
    await mount(tester, service, openRealDetails: true);
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await settle(tester);
    }
    await tap(find.text('Member (1)'));
    await tap(card('sax'));
    final edit = find.text('Show Location/Pin in Map View');
    await tap(edit);
    await tap(find.text('Set Map View Pin'));
    const selected = LatLng(59.3625,18.015);
    final map = find.byType(GoogleMap);
    tester.widget<GoogleMap>(map).onTap!(selected);
    await settle(tester);
    await tap(find.text('Use this pin'));
    expect(service.memberChanges, isEmpty);
    await tap(find.text('Save'));
    expect(service.mapUpdates, [('sax',true)]);
    expect(service.memberChanges.single!.locationLabel, 'Solna');
    expect(service.memberChanges.single!.latitude, selected.latitude);
    expect(service.requests.single.locationPrecision, LocationPrecision.city);
    await tap(edit);
    await tap(find.text('Change Map View Pin'));
    expect(tester.widget<GoogleMap>(map).markers.single.position, selected);
    await tap(find.text('Cancel').last);
    await tap(find.text('Use automatic location'));
    await tap(find.text('Save'));
    expect(service.memberChanges.last, isNull);
    await unmount(tester);
  });

  testWidgets('A manager can replace a published approximate street pin', (tester) async {
    final service = ManageService()
      ..requests = [request(id: 'selected').copyWith(
        location: 'Askrikevägen 2, Lidingö', showOnMapView: true,
        locationPrecision: LocationPrecision.city, latitude: 59.3642, longitude: 18.131,
        extraFields: {'mapAddressResolved': true},
      )];
    await mount(tester, service, openRealDetails: true);
    await tester.tap(card('selected'));
    await settle(tester);
    final edit = find.text('Show Location/Pin in Map View');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await settle(tester);
    await tester.tap(find.text('Set Map View Pin'));
    await settle(tester);
    tester.widget<GoogleMap>(find.byType(GoogleMap)).onTap!(const LatLng(59.36, 18.14));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Use this pin'));
    await settle(tester);
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(service.mapUpdates, [('selected', true)]);
    expect(service.requests.single.locationPrecision, LocationPrecision.exact);
    expect(service.requests.single.location, 'Askrikevägen 2, Lidingö');
    await unmount(tester);
  });

  testWidgets('Manage shows saved details and opens only the selected request responses', (tester) async {
    tester.view.physicalSize = const Size(430, 1440);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = ManageService();
    service.requests.add(SubRequest.fromJson({
      'BandId': 'band', 'BandName': 'Venue Band', 'CreatorUserId': 'manager',
      'Role': 'Substitute', 'Status': 'published', 'Date': '2026-11-10',
      'RequestGroupId': 'same-publication',
      'EventType': 'Concert', 'IsPaid': true, 'StartTime': '18:30',
      'EndTime': '21:15', 'Address': '12 Music Street', 'Venue': 'Main Hall',
      'Description': 'Use the stage entrance after soundcheck.',
      'PayDetails': 'Bank transfer after the show',
    }, 'complete'));
    service.requests.add(request(id: 'other', group: 'same-publication'));
    service.requests.add(SubRequest.fromJson({
      'BandId': 'band', 'BandName': 'Member Band', 'CreatorUserId': 'manager',
      'Role': 'New Member', 'Status': 'published', 'City': 'Oslo, Norway',
    }, 'member'));
    service.responsesByRequest.addAll({
      'complete': {'alex': true, 'sam': true, 'taylor': true},
      'other': {'casey': true},
    });
    service.responderProfiles.addAll({
      'alex': UserProfile(userId: 'alex', displayName: 'Alex Trumpet'),
      'sam': UserProfile(userId: 'sam', displayName: 'Sam Trumpet'),
      'taylor': UserProfile(userId: 'taylor', displayName: 'Taylor Trumpet'),
      'casey': UserProfile(userId: 'casey', displayName: 'Casey from the other request'),
    });
    await mount(tester, service, openRealDetails: true);
    expect(find.text('Concert · Paid'), findsOneWidget);
    expect(find.textContaining('18.30–21.15'), findsOneWidget);
    expect(find.text('Main Hall · 12 Music Street'), findsOneWidget);
    expect(find.text('Use the stage entrance after soundcheck.'), findsOneWidget);
    expect(find.text('View Responses (3)'), findsOneWidget);
    expectVisibleTabLabels(tester, ['Subs (2)', 'Member (1)']);
    expect(find.textContaining('City / Country:'), findsNothing);
    expect(card('other'), findsOneWidget);

    await tester.tap(card('complete'));
    await settle(tester);
    expect(find.text('Concert · Paid'), findsOneWidget);
    expect(find.textContaining('18.30–21.15'), findsOneWidget);
    final venue = find.text('Main Hall');
    final address = find.text('12 Music Street');
    expect(venue, findsOneWidget);
    expect(address, findsOneWidget);
    expect(tester.getTopLeft(venue).dx, tester.getTopLeft(address).dx);
    expect(tester.getTopLeft(address).dy, greaterThan(tester.getTopLeft(venue).dy));
    expect(find.textContaining('Location / Venue'), findsNothing);
    expect(find.text('Request Description / Details'), findsOneWidget);
    expect(find.text('Use the stage entrance after soundcheck.'), findsOneWidget);
    expect(find.text('Bank transfer after the show'), findsOneWidget);
    expect(find.text('Alex Trumpet'), findsOneWidget);
    expect(find.text('Casey from the other request'), findsNothing);
    expect(service.responseReads, ['complete']);
    expect(
      tester.getBottomLeft(find.text('Use the stage entrance after soundcheck.')).dy,
      lessThan(tester.getTopLeft(find.text('CANDIDATES & RESPONSES')).dy),
    );
    await unmount(tester);
  });

  testWidgets('Legacy requests display stored time and venue and omit absent fields', (tester) async {
    final service = ManageService();
    service.requests.add(SubRequest.fromJson({
      'bandId': 'band', 'role': 'Substitute', 'status': 'published',
      'endTime': '21:15', 'venueName': 'Main Hall', 'address': '7 Jazz Lane',
      'FormattedTimeRange': '20.00–22.00',
    }, 'legacy'));
    await mount(tester, service, openRealDetails: true);
    expect(find.text('21.15'), findsOneWidget);
    expect(find.textContaining('20.00–22.00'), findsNothing);
    expect(find.text('Main Hall · 7 Jazz Lane'), findsOneWidget);
    await tester.tap(card('legacy'));
    await settle(tester);
    expect(find.text('21.15'), findsOneWidget);
    expect(find.text('Main Hall'), findsOneWidget);
    expect(find.text('7 Jazz Lane'), findsOneWidget);
    expect(find.textContaining('Location / Venue'), findsNothing);
    expect(find.text('Request Description / Details'), findsNothing);
    expect(find.textContaining('Paid'), findsNothing);
    expect(find.text('No responses received yet.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('Legacy saved time range and street address survive blank modern fields', (tester) async {
    final service = ManageService();
    service.requests.add(SubRequest.fromJson({
      'BandId': 'band', 'Role': 'Substitute', 'Status': 'published',
      'StartTime': '  ', 'FormattedTimeRange': ' 19.00–21.30 ',
      'Address': '  ', 'address': '  Strandvägen 12, Stockholm  ',
    }, 'stored-legacy'));
    await mount(tester, service, openRealDetails: true);
    expect(find.text('19.00–21.30'), findsOneWidget);
    expect(find.text('Strandvägen 12, Stockholm'), findsOneWidget);

    await tester.tap(card('stored-legacy'));
    await settle(tester);
    expect(find.text('19.00–21.30'), findsOneWidget);
    expect(find.text('Strandvägen 12, Stockholm'), findsOneWidget);
    expect(find.textContaining('Location / Venue'), findsNothing);
    expect(find.text('Request Description / Details'), findsNothing);
    expect(find.text('No responses received yet.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('New Member shows the saved posting date on the card and in responses', (tester) async {
    final service = ManageService();
    for (final (id, posted) in [
      ('new-dated', DateTime(2026, 11, 3, 12).millisecondsSinceEpoch),
      ('new-undated', null),
    ]) {
      service.requests.add(SubRequest.fromJson({
        'BandId': 'band', 'BandName': 'Member Band', 'CreatorUserId': 'manager',
        'RequestType': 'New Member', 'Status': 'published', 'City': 'Oslo, Norway',
        if (posted != null) 'CreatedAt': posted,
      }, id));
    }
    await mount(tester, service, openRealDetails: true);
    await tester.tap(find.text('Member (2)'));
    await settle(tester);
    final posted = find.text('Posted: Nov 3, 2026');
    expect(posted, findsOneWidget);
    expect(find.descendant(of: card('new-undated'), matching: posted), findsNothing);
    await tester.tap(card('new-dated'));
    await settle(tester);
    expect(posted, findsOneWidget);
    await unmount(tester);
  });

  testWidgets('A venue alone is shown and a blank description adds no preview', (tester) async {
    final service = ManageService();
    service.requests.add(SubRequest.fromJson({
      'BandId': 'band', 'Role': 'Substitute', 'Status': 'published',
      'Venue': '  Fasching  ', 'Address': '  ', 'Description': '  \n  ',
    }, 'venue-only'));
    await mount(tester, service, openRealDetails: true);
    expect(find.text('Fasching'), findsOneWidget);
    expect(find.byKey(const ValueKey('request_description_venue-only')), findsNothing);

    await tester.tap(card('venue-only'));
    await settle(tester);
    expect(find.text('Fasching'), findsOneWidget);
    expect(find.textContaining('Location / Venue'), findsNothing);
    expect(find.text('Open in Google Maps'), findsNothing);
    expect(find.text('Request Description / Details'), findsNothing);
    await unmount(tester);
  });

  testWidgets('Legacy request with no saved details opens its responses without placeholders', (tester) async {
    final service = ManageService();
    service.requests.add(SubRequest.fromJson({
      'BandId': 'band', 'BandName': 'Legacy Band', 'Role': 'Substitute',
      'Status': 'published',
    }, 'bare-legacy'));
    service.responsesByRequest['bare-legacy'] = {'jo': true};
    service.responderProfiles['jo'] =
        UserProfile(userId: 'jo', displayName: 'Jo Bass');
    await mount(tester, service, openRealDetails: true);
    expect(find.text('Legacy Band'), findsOneWidget);
    expect(find.byKey(const ValueKey('request_description_bare-legacy')), findsNothing);
    expect(find.byIcon(Icons.location_on_outlined), findsNothing);
    expect(find.textContaining(RegExp(r'\d{1,2}[.:]\d{2}')), findsNothing);

    await tester.tap(card('bare-legacy'));
    await settle(tester);
    expect(find.text('Legacy Band'), findsOneWidget);
    expect(find.byIcon(Icons.access_time_rounded), findsNothing);
    expect(find.textContaining('Location / Venue:'), findsNothing);
    expect(find.text('Request Description / Details'), findsNothing);
    expect(find.text('Open in Google Maps'), findsNothing);
    expect(find.text('Jo Bass'), findsOneWidget);
    expect(service.responseReads, ['bare-legacy']);
    await unmount(tester);
  });

  testWidgets('Legacy New Member EventType without Role belongs to New Members', (tester) async {
    final service = ManageService();
    service.requests.add(SubRequest.fromJson({
      'BandId': 'band', 'EventType': 'new_member', 'Status': 'published',
      'City': 'Oslo, Norway',
    }, 'legacy-member'));
    await mount(tester, service, openRealDetails: true);
    expect(card('legacy-member'), findsNothing);
    expectVisibleTabLabels(tester, ['Subs (0)', 'Member (1)']);
    await tester.tap(find.text('Member (1)'));
    await settle(tester);
    expect(card('legacy-member'), findsOneWidget);
    expect(find.text('Oslo, Norway'), findsOneWidget);
    expect(find.textContaining('City / Country:'), findsNothing);
    await tester.tap(card('legacy-member'));
    await settle(tester);
    expect(find.textContaining('will not create a formal Agreement'), findsOneWidget);
    expect(find.text('Oslo, Norway'), findsOneWidget);
    expect(find.textContaining('City / Country:'), findsNothing);
    expect(find.text('Open in Google Maps'), findsNothing);
    await unmount(tester);
  });

  testWidgets('A long description previews on one line and opens full details on a narrow phone', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final description = List.filled(35, 'Open the side door after soundcheck.').join(' ');
    final service = ManageService();
    service.requests.add(request(id: 'long-details').copyWith(description: description));
    await mount(tester, service, openRealDetails: true);
    final preview = find.byKey(const ValueKey('request_description_long-details'));
    final previewText = tester.widget<Text>(find.descendant(
      of: preview,
      matching: find.text(description),
    ));
    expect(previewText.maxLines, 1);
    expect(previewText.overflow, TextOverflow.ellipsis);
    expect(preview.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(preview);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text(description), findsOneWidget);
    expect(tester.widget<Text>(find.text(description)).maxLines, isNull);
    expect(service.responseReads, ['long-details']);
    final emptyResponses = find.text('No responses received yet.');
    await tester.scrollUntilVisible(
      emptyResponses,
      350,
      scrollable: find.byType(Scrollable),
      maxScrolls: 12,
    );
    await settle(tester);
    expect(emptyResponses.hitTestable(), findsOneWidget);
    await unmount(tester);
  });
  group('Central active management policy', () {
    test('01 Future published Substitute is visible', () {
      expect(isActiveManageRequest(request(), now: fixedNow), isTrue);
    });
    test('02 Current request before end time is visible', () {
      expect(
        isActiveManageRequest(request(date: '2026-11-04'), now: fixedNow),
        isTrue,
      );
    });
    test('03 Exact end boundary is absent', () {
      expect(
        isActiveManageRequest(
          request(date: '2026-11-04'),
          now: DateTime(2026, 11, 4, 22),
        ),
        isFalse,
      );
    });
    test('04 Past dated Other request is absent', () {
      expect(
        isActiveManageRequest(
          request(date: '2026-11-02', role: 'Other'),
          now: fixedNow,
        ),
        isFalse,
      );
    });
    test('05 No end time survives date and expires at next local midnight', () {
      final req = request(date: '2026-11-04', end: null);
      expect(
        isActiveManageRequest(req, now: DateTime(2026, 11, 4, 23, 59, 59)),
        isTrue,
      );
      expect(isActiveManageRequest(req, now: DateTime(2026, 11, 5)), isFalse);
    });
    test('06 Midnight crossing survives until following-day exact end', () {
      final req = request(date: '2026-11-04', start: '22:00', end: '02:00');
      expect(
        isActiveManageRequest(req, now: DateTime(2026, 11, 5, 1, 59, 59)),
        isTrue,
      );
      expect(
        isActiveManageRequest(req, now: DateTime(2026, 11, 5, 2)),
        isFalse,
      );
    });
    for (final status in [
      'cancelled',
      'canceled',
      'deleted',
      'closed',
      'archived',
      'filled',
      'assigned',
      'expired',
      'draft',
      'pending_approval',
      '',
      ' ',
      'unknown',
    ]) {
      test('07 Inactive status "$status" is absent', () {
        expect(
          isActiveManageRequest(request(status: status), now: fixedNow),
          isFalse,
        );
      });
    }
    for (final status in [' published ', 'OPEN', 'Active']) {
      test('08 Normalized active status "$status" is visible', () {
        expect(
          isActiveManageRequest(request(status: status), now: fixedNow),
          isTrue,
        );
      });
    }
    test('09 Nonempty assignedUserId hides an active request', () {
      expect(
        isActiveManageRequest(request(assigned: ' musician '), now: fixedNow),
        isFalse,
      );
    });
    test('10 Null empty and whitespace assignment remain visible', () {
      for (final assigned in [null, '', '   ']) {
        expect(
          isActiveManageRequest(request(assigned: assigned), now: fixedNow),
          isTrue,
        );
      }
    });
    test('11 Undated active New Band Member remains visible', () {
      expect(
        isActiveManageRequest(
          request(role: 'New Member', date: null),
          now: fixedNow,
        ),
        isTrue,
      );
    });
    test('12 Closed undated New Band Member is absent', () {
      expect(
        isActiveManageRequest(
          request(role: 'New Member', date: null, status: 'closed'),
          now: fixedNow,
        ),
        isFalse,
      );
    });
    test(
      '13 Malformed and missing legacy date remain active without crashing',
      () {
        for (final date in [null, '', 'not-a-date']) {
          expect(
            isActiveManageRequest(request(date: date), now: fixedNow),
            isTrue,
          );
        }
      },
    );
    test('14 Positions in same group are evaluated independently', () {
      final active = request(id: 'active', group: 'group');
      final expired = request(
        id: 'expired',
        group: 'group',
        date: '2026-11-02',
      );
      expect(filterActiveManageRequests([expired, active], now: fixedNow), [
        active,
      ]);
    });
    test('15 Duplicate exact IDs produce one retained request', () {
      final req = request();
      expect(
        filterActiveManageRequests([
          req,
          req.copyWith(role: 'Other'),
        ], now: fixedNow),
        [req],
      );
    });
    test('16 November 2 and July 8 are absent on November 4', () {
      expect(
        filterActiveManageRequests([
          request(date: '2026-11-02'),
          request(id: 'recorder', date: '2026-07-08'),
        ], now: fixedNow),
        isEmpty,
      );
    });
    test(
      '17 Existing Applied and Manage use identical expiration boundaries',
      () {
        for (final req in [
          request(),
          request(end: null),
          request(date: 'bad'),
          request(date: '2026-11-04', start: '22:00', end: '02:00'),
        ]) {
          for (final now in [
            fixedNow,
            DateTime(2026, 11, 5, 2),
            DateTime(2026, 11, 11),
          ]) {
            expect(
              isActiveManageRequest(req, now: now),
              isActiveAppliedRequest(
                req,
                currentUserId: 'musician',
                appliedIds: {req.subRequestId!},
                now: now,
              ),
            );
          }
        }
      },
    );
  });
  group('Manage Requests pipeline', () {
    testWidgets('18 Active future request shows exact response count', (
      tester,
    ) async {
      final service = ManageService()..requests = [request()];
      await mount(tester, service);
      expect(card('position'), findsOneWidget);
      expect(find.text('View Responses (3)'), findsOneWidget);
      expect(service.countReads, ['position']);
      expect(service.unexpectedCalls, 0);
      await unmount(tester);
    });
    testWidgets(
      '19 Hidden requests have no counter reads cards or unread dots',
      (tester) async {
        final service = ManageService()
          ..requests = [
            request(date: '2026-11-02'),
            request(id: 'closed', status: 'closed'),
          ];
        await mount(tester, service);
        expect(find.text('View Responses (3)'), findsNothing);
        expect(service.countReads, isEmpty);
        final redDots = find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == const Color(0xFFE11D48),
        );
        expect(redDots, findsNothing);
        expect(service.unexpectedCalls, 0);
        await unmount(tester);
      },
    );
    testWidgets('20 Refresh removes newly expired and revoked records', (
      tester,
    ) async {
      var now = fixedNow;
      final service = ManageService()
        ..requests = [request(date: '2026-11-04'), request(id: 'revoked')];
      await mount(tester, service, clock: () => now);
      expect(card('position'), findsOneWidget);
      now = DateTime(2026, 11, 4, 22);
      service.requests = [
        service.requests.first,
        request(id: 'revoked', status: 'cancelled'),
      ];
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await settle(tester);
      expect(card('position'), findsNothing);
      expect(card('revoked'), findsNothing);
      expect(service.countReads, ['position', 'revoked']);
      await unmount(tester);
    });
    testWidgets('21 Empty state appears when every request is inactive', (
      tester,
    ) async {
      final service = ManageService()..requests = [request(status: 'archived')];
      await mount(tester, service);
      expect(find.text('No active requests found.'), findsWidgets);
      expect(find.byType(RefreshIndicator), findsWidgets);
      await unmount(tester);
    });
    testWidgets('Loading and failed requests stay distinct from an empty tab', (
      tester,
    ) async {
      final pending = Completer<List<SubRequest>>();
      final service = ManageService()..delayed = pending;
      await mount(tester, service);
      final empty = find.text('No active requests found.');
      final retry = find.text('Could not load active requests. Retry');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expectVisibleTabLabels(tester, ['Subs', 'Member']);
      expect(empty, findsNothing);
      expect(retry, findsNothing);

      pending.completeError(StateError('feed unavailable'));
      await settle(tester);
      expect(retry, findsOneWidget);
      expect(empty, findsNothing);
      expectVisibleTabLabels(tester, ['Subs', 'Member']);
      await tester.tap(find.text('Member'));
      await settle(tester);
      expect(retry, findsOneWidget);
      expect(empty, findsNothing);

      service.delayed = null;
      await tester.tap(retry);
      await settle(tester);
      expect(retry, findsNothing);
      expect(empty, findsOneWidget);
      expectVisibleTabLabels(tester, ['Subs (0)', 'Member (0)']);
      await unmount(tester);
    });

    testWidgets('A failed response count does not hide its active request', (
      tester,
    ) async {
      final count = Completer<int>();
      final service = ManageService()
        ..requests = [request()]
        ..delayedCount = count;
      await mount(tester, service);
      count.completeError(StateError('responses unavailable'));
      await settle(tester);
      expect(card('position'), findsOneWidget);
      expect(find.text('View Responses'), findsOneWidget);
      expect(find.text('View Responses (0)'), findsNothing);
      expect(find.text('No active requests found.'), findsNothing);
      await unmount(tester);
    });
    testWidgets('22 No RenderFlex overflow at 320 px', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = ManageService()
        ..requests = [
          request(id: 'a very long future position instrument description'),
        ];
      await mount(tester, service);
      final hint = find.text(
        'Review applications, select substitutes and contact potential band members.',
      );
      expect(hint, findsOneWidget);
      expect(tester.getTopLeft(hint).dy,
          greaterThan(tester.getBottomLeft(find.text('Manage Requests')).dy));
      expect(tester.getBottomLeft(hint).dy,
          lessThan(tester.getTopLeft(find.byType(TabBar)).dy));
      expect(find.text('View Responses (3)'), findsOneWidget);
      expectVisibleTabLabels(tester, ['Subs (1)', 'Member (0)']);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
    testWidgets(
      '23 Filtering refresh and boundary expiry perform zero service writes',
      (tester) async {
        var now = DateTime(2026, 11, 4, 21, 59, 59);
        final service = ManageService()
          ..requests = [request(date: '2026-11-04')];
        await mount(tester, service, clock: () => now);
        now = DateTime(2026, 11, 4, 22);
        await tester.pump(const Duration(seconds: 1));
        await tester.tap(find.byIcon(Icons.refresh_rounded));
        await settle(tester);
        expect(service.deletes, isEmpty);
        expect(
          service.unexpectedCalls,
          0,
          reason: 'Any new RTDB or service method would fail the fake',
        );
        await unmount(tester);
      },
    );
    testWidgets(
      '24 Response navigation remains isolated by exact subRequestId',
      (tester) async {
        SubRequest? navigated;
        final service = ManageService()
          ..requests = [request(id: 'slot'), request(id: 'slot_2')];
        service.notifications.addAll([
          const AppNotification(
            id: 'reply_slot',
            type: 'sub_request_response',
            title: 'Reply',
            body: 'Reply',
            createdAt: 0,
            data: {'subRequestId': 'slot'},
          ),
          const AppNotification(
            id: 'reply_slot_2',
            type: 'sub_request_response',
            title: 'Other reply',
            body: 'Reply',
            createdAt: 0,
            data: {'subRequestId': 'slot_2'},
          ),
        ]);
        await mount(tester, service, navigated: (req) => navigated = req);
        await tester.tap(card('slot'));
        await settle(tester);
        expect(navigated?.subRequestId, 'slot');
        expect(service.markedNotifications, ['reply_slot']);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt('viewed_resp_slot'), 3);
        expect(prefs.getInt('viewed_resp_slot_2'), isNull);
        expect(service.deletes, isEmpty);
        await unmount(tester);
      },
    );
    testWidgets(
      '25 Existing confirmed delete targets only exact subRequestId',
      (tester) async {
        final service = ManageService()
          ..requests = [request(id: 'slot'), request(id: 'slot_2')];
        await mount(tester, service);
        await tester.tap(find.byKey(const ValueKey('delete_request_slot')));
        await settle(tester);
        await tester.tap(find.text('Yes'));
        await settle(tester);
        expect(service.deletes, ['slot']);
        expect(card('slot'), findsNothing);
        expect(card('slot_2'), findsOneWidget);
        await unmount(tester);
      },
    );
    testWidgets(
      '26 Boundary timer removes card at exact end without database reads',
      (tester) async {
        var now = DateTime(2026, 11, 4, 21, 59, 59);
        final service = ManageService()
          ..requests = [request(date: '2026-11-04')];
        await mount(tester, service, clock: () => now);
        expect(card('position'), findsOneWidget);
        now = DateTime(2026, 11, 4, 22);
        await tester.pump(const Duration(seconds: 1));
        expect(card('position'), findsNothing);
        expect(service.countReads, ['position']);
        expect(service.deletes, isEmpty);
        expect(service.unexpectedCalls, 0);
        await unmount(tester);
      },
    );
    testWidgets('27 Duplicate feed copies render one card and one count read', (
      tester,
    ) async {
      final service = ManageService()..admin = true;
      service.requests = [request(), request()];
      service.bandRequests = [request()];
      await mount(tester, service, band: 'band');
      expect(card('position'), findsOneWidget);
      expect(service.countReads, ['position']);
      await unmount(tester);
    });
    testWidgets(
      '28 Expired sibling never returns with active same-group slot',
      (tester) async {
        final service = ManageService()
          ..requests = [
            request(id: 'old', group: 'g', date: '2026-11-02'),
            request(id: 'future', group: 'g'),
          ];
        await mount(tester, service);
        expect(card('old'), findsNothing);
        expect(card('future'), findsOneWidget);
        expect(service.countReads, ['future']);
        await unmount(tester);
      },
    );
    testWidgets(
      '29 New Members tab keeps undated active member and hides closed member',
      (tester) async {
        final service = ManageService()
          ..requests = [
            request(id: 'member', role: 'New Member', date: null),
            request(
              id: 'closed',
              role: 'New Member',
              date: null,
              status: 'closed',
            ),
          ];
        await mount(tester, service);
        await tester.tap(find.text('Member (1)'));
        await settle(tester);
        expect(card('member'), findsOneWidget);
        expect(card('closed'), findsNothing);
        expect(service.countReads, ['member']);
        await unmount(tester);
      },
    );
    testWidgets('30 Expiry during response-count await cannot resurrect card', (
      tester,
    ) async {
      var now = DateTime(2026, 11, 4, 21, 59, 59);
      final service = ManageService()..requests = [request(date: '2026-11-04')];
      service.delayedCount = Completer<int>();
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: ManageState(service),
          child: MaterialApp(
            home: SubRequestResponsesScreen(bandId: 'all', clock: () => now),
          ),
        ),
      );
      await tester.pump();
      now = DateTime(2026, 11, 4, 22);
      service.delayedCount!.complete(3);
      await settle(tester);
      expect(card('position'), findsNothing);
      expect(find.text('View Responses (3)'), findsNothing);
      await unmount(tester);
    });
    testWidgets('31 Pull to refresh reloads already authorized records', (
      tester,
    ) async {
      final service = ManageService()..requests = [request()];
      await mount(tester, service);
      service.requests = [request(status: 'deleted')];
      await tester.drag(find.byType(ListView).first, const Offset(0, 350));
      await settle(tester);
      expect(card('position'), findsNothing);
      expect(service.deletes, isEmpty);
      expect(service.unexpectedCalls, 0);
      await unmount(tester);
    });

    testWidgets('32 No-end timer expires at next local midnight', (
      tester,
    ) async {
      var now = DateTime(2026, 11, 4, 23, 59, 59);
      final service = ManageService()
        ..requests = [request(date: '2026-11-04', end: null)];
      await mount(tester, service, clock: () => now);
      expect(card('position'), findsOneWidget);
      now = DateTime(2026, 11, 5);
      await tester.pump(const Duration(seconds: 1));
      expect(card('position'), findsNothing);
      expect(service.countReads, ['position']);
      expect(service.deletes, isEmpty);
      await unmount(tester);
    });
    testWidgets('33 Superseded refresh cannot reintroduce stale feed results', (
      tester,
    ) async {
      final oldLoad = Completer<List<SubRequest>>();
      final service = ManageService()..delayed = oldLoad;
      await mount(tester, service);
      service.delayed = null;
      service.requests = [request(id: 'current')];
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await settle(tester);
      expect(card('current'), findsOneWidget);
      oldLoad.complete([request(id: 'stale')]);
      await settle(tester);
      expect(card('stale'), findsNothing);
      expect(card('current'), findsOneWidget);
      expect(service.countReads, ['current']);
      await unmount(tester);
    });
    testWidgets(
      '34 Leaving during load causes no late update or counter reads',
      (tester) async {
        final pending = Completer<List<SubRequest>>();
        final service = ManageService()..delayed = pending;
        await mount(tester, service);
        await unmount(tester);
        pending.complete([request()]);
        await settle(tester);
        expect(service.countReads, isEmpty);
        expect(service.unexpectedCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
