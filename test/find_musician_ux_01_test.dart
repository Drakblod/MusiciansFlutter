import 'support/map_track_fixture.dart';
import 'support/map_preview_fixture.dart';
import 'dart:async';
import 'package:musicians_flutter/utils/description_labels.dart';
import 'package:musicians_flutter/config/feature_toggles.dart';
import 'package:musicians_flutter/services/map_address_service.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap, LatLng;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:musicians_flutter/models/canonical_location.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/city_location.dart';
import 'package:musicians_flutter/utils/member_band_location.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/app_notification.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/route_observer.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/find_sub_screen.dart';
import 'package:musicians_flutter/views/edit_band_info_screen.dart';
import 'package:musicians_flutter/views/find_gigs_screen.dart';
import 'package:musicians_flutter/widgets/location_picker_field.dart';
import 'package:musicians_flutter/main.dart' show MyApp;
import 'package:musicians_flutter/utils/map_view_unified_feed_helper.dart';
import 'package:musicians_flutter/utils/sub_request_map_target.dart';
import 'package:musicians_flutter/widgets/request_map_visibility_field.dart';

const _mapPinHeading = 'Map View Pin Location';
const _addressMapHelp = 'If the exact address is unavailable use “Set Map View Pin” as backup.';

class _MockFindMusicianService extends Fake with TrackUploadFixture, MapPreviewFixture implements FirebaseService {
  final previewAddresses = <String>[];
  @override
  Future<({double latitude, double longitude})?> previewRequestAddress(
      String bandId, String address) async {
    previewAddresses.add(address);
    return address == 'Agavägen 29, Lidingö'
        ? (latitude: 59.35, longitude: 18.15)
        : null;
  }

  final Map<String, BandEvent> events = {};
  final Map<String, List<BandEvent>> bandEvents = {};
  final Map<String, List<SubRequest>> eventSubRequests = {};
  final Map<String, UserProfile> userProfiles = {};
  final List<String> favoriteUserIds = [];
  final List<BandMember> bandMembers = [];
  Band? bandInfo;
  String? editedBandAddress;
  final List<SubRequest> allSubRequests = [];
  final List<SubRequest> savedBatchRequests = [];

  int bandReads = 0;
  int favoriteReads = 0;
  int catalogueReads = 0;
  Completer<List<String>>? pendingFavorites;
  int publishCalls = 0;
  FirebaseFunctionsException? publishError;

  @override
  bool get isLoggedIn => true;

  @override
  String? get currentUserId => 'organizer_1';

  @override
  Stream<bool> subscribeToUnreadNotifications() => const Stream.empty();

  @override
  Stream<int> subscribeToUnreadNotificationCount([String? userId]) => Stream.value(0);

  @override
  Stream<List<AppNotification>> subscribeToUserNotifications([String? userId]) => Stream.value([]);

  @override
  Future<Set<String>> getUserAppliedSubRequestIdsAsync(String userId) async => <String>{};

  @override
  Future<void> initializePushNotifications() async {}

  @override
  Future<BandEvent?> getBandEventOnceAsync(String bandId, String eventId) async {
    return events[eventId];
  }

  @override
  Future<List<BandEvent>> getBandEventsListAsync(String bandId) async {
    return bandEvents[bandId] ?? [];
  }

  @override
  Future<List<SubRequest>> getSubRequestsForEventAsync(String bandId, String eventId) async {
    return eventSubRequests[eventId] ?? [];
  }

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    if (userId == null) return null;
    return userProfiles[userId];
  }

  @override
  Future<List<UserProfile>> getAllUsersAsync() async {
    catalogueReads++;
    return userProfiles.values.toList();
  }

  @override
  Future<List<String>> getFavoriteUserIdsAsync() async {
    favoriteReads++;
    if (pendingFavorites != null) return pendingFavorites!.future;
    return favoriteUserIds;
  }

  @override
  Future<bool> isFavoriteAsync(String targetUserId) async => favoriteUserIds.contains(targetUserId);

  @override
  Future<List<BandMember>> getBandMembersAsync(String bandId) async => bandMembers;

  @override
  Stream<bool> subscribeToBandProfileAccess(String bandId) => Stream.value(true);

  @override
  Future<Band?> getBandInfoAsync(String bandId) async {
    bandReads++;
    return bandInfo;
  }

  @override
  Future<List<SubRequest>> getUserSubRequestFeedAsync() async => allSubRequests;

  @override
  Future<List<SubRequest>> getAllSubRequestsAsync() async => allSubRequests;

  @override
  Future<List<SubRequest>> getUserSubRequestsAsync(String userId) async => allSubRequests;

  @override
  Future<Map<String, dynamic>> getSubRequestResponsesAsync(String subRequestId) async => {};

  @override
  Future<Map<String, int>> getButtonClicksAsync(String userId) async => {};

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async {
    if (bandInfo != null) return {bandInfo!.id ?? 'band_1': bandInfo!.name ?? 'Test Band'};
    return {};
  }

  @override
  Future<List<String>> saveSubRequestsBatchAsync(List<SubRequest> requests) async {
    publishCalls++;
    if (publishError case final error?) throw error;
    savedBatchRequests.addAll(requests);
    allSubRequests.addAll(requests);
    return requests.asMap().entries.map((e) => 'sub_id_${e.key}').toList();
  }

  @override
  Future<List<String>> publishSubRequestGroupAsync({
    required String? bandId,
    required String requestGroupId,
    required List<SubRequest> requests,
    String? bandName,
  }) async {
    return saveSubRequestsBatchAsync(requests);
  }
}

class _MockFindMusicianAppState extends AppState {
  final _MockFindMusicianService mockService = _MockFindMusicianService();
  String? testCurrentUserId = 'organizer_1';
  UserProfile? testUserProfile;
  String? testActiveBandId = 'band_1';
  String? testActiveBandName = 'Deku Tree Bongo';

  @override
  FirebaseService get firebaseService => mockService;

  @override
  String? get currentUserId => testCurrentUserId;

  @override
  UserProfile? get currentUserProfile => testUserProfile;

  @override
  String? get activeBandId => testActiveBandId;

  @override
  String? get activeBandName => testActiveBandName;
}

Widget _createTestApp(_MockFindMusicianAppState appState, {SubRequest? initialRequest}) {
  return ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(
      onGenerateRoute: MyApp.buildDiscoveryRoute,
      routes: {
        '/edit-band': (context) => Scaffold(
          body: TextButton(
            onPressed: () {
              final band = ModalRoute.of(context)!.settings.arguments as Band;
              appState.mockService.bandInfo = Band.fromJson({
                ...band.toJson(), 'MapViewPermission': {'version': 1},
                if (appState.mockService.editedBandAddress case final address?) 'Address': address,
              }, band.id!);
              Navigator.pop(context, true);
            },
            child: const Text('Save approval'),
          ),
        ),
      },
      home: FindSubScreen(initialRequest: initialRequest),
    ),
  );
}

Future<void> _pumpFindSubScreen(
  WidgetTester tester,
  _MockFindMusicianAppState appState, {
  SubRequest? initialRequest,
  Size size = const Size(800, 2400),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(_createTestApp(appState, initialRequest: initialRequest));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  // The destination now verifies canonical membership before constructing the form.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}


void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  late _MockFindMusicianAppState appState;

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    appState = _MockFindMusicianAppState();
    appState.mockService.bandInfo = Band(id: 'band_1', name: 'Test Band', mapViewPermissionVersion: 1,
      membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')});
    appState.testUserProfile = UserProfile(
      userId: 'organizer_1',
      displayName: 'Alex Bongo',
      location: 'Sundsvall, Sweden',
      instruments: ['Electric Guitar'],
    );
  });

  group('FIND-MUSICIAN-UX-01 Form Hierarchy and Terminology', () {
    testWidgets('A new request opens after one band read and loads favorites only on demand', (tester) async {
      final service = appState.mockService;
      final pending = service.pendingFavorites = Completer<List<String>>();
      service.userProfiles['guitar'] = UserProfile(
        userId: 'guitar', displayName: 'Demo Guitar', instruments: ['Electric Guitar'],
      );
      await _pumpFindSubScreen(tester, appState);
      expect(find.text('Test Band'), findsOneWidget);
      expect(find.text('Request Type'), findsOneWidget);
      expect(service.bandReads, 1);
      expect(service.favoriteReads, 0);
      expect(service.catalogueReads, 0);

      await tester.tap(find.text('Favorites List'));
      await tester.pump();
      expect(find.text('Loading favorites…'), findsOneWidget);
      expect(find.textContaining('No favorites yet'), findsNothing);
      expect(service.favoriteReads, 1);
      pending.complete(['guitar']);
      await tester.pump();
      await tester.pump();
      expect(find.text('Demo Guitar'), findsOneWidget);
      expect(service.catalogueReads, 1);
      await tester.tap(find.text('Search All'));
      await tester.pump();
      await tester.tap(find.text('Favorites List'));
      await tester.pump();
      expect(find.text('Demo Guitar'), findsOneWidget);
      expect(service.favoriteReads, 1);
    });

    testWidgets('A failed favorites lookup offers retry without clearing the request', (tester) async {
      final service = appState.mockService;
      final pending = service.pendingFavorites = Completer<List<String>>();
      await _pumpFindSubScreen(tester, appState);
      final address = find.widgetWithText(TextFormField, 'Address');
      await tester.enterText(address, 'Testgatan 5, Stockholm');
      await tester.tap(find.text('Favorites List'));
      await tester.pump();
      pending.completeError(StateError('Offline'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('No favorites yet'), findsNothing);
      service.pendingFavorites = null;
      await tester.tap(find.text('Could not load favorites. Retry'));
      await tester.pump();
      await tester.pump();
      expect(service.favoriteReads, 2);
      expect(find.textContaining('No favorites yet'), findsOneWidget);
      expect(find.text('Testgatan 5, Stockholm'), findsOneWidget);
    });

    testWidgets('1. Request Type renders before Event Type', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      final requestTypeFinder = find.text('Request Type');
      final eventTypeFinder = find.text('Event Type');

      expect(requestTypeFinder, findsOneWidget);
      expect(eventTypeFinder, findsOneWidget);

      final reqTop = tester.getTopLeft(requestTypeFinder).dy;
      final evTop = tester.getTopLeft(eventTypeFinder).dy;
      expect(reqTop, lessThan(evTop), reason: 'Request Type must render above Event Type');
    });

    testWidgets('2. UI displays New Band Member in dropdown options', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Tap on the Request Type dropdown
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('New Band Member'), findsWidgets);
    });

    test('3. The existing canonical New Member value is still serialized', () {
      final sub = SubRequest(
        role: 'New Member',
        requestType: 'New Member',
        voicePart: 'Drums',
        location: 'Stockholm, Sweden',
      );
      final json = sub.toJson();
      expect(json['RequestType'] ?? json['requestType'], equals('New Member'));
      expect(json['Role'] ?? json['role'], equals('New Member'));
    });

    test('4. Existing legacy New Member records remain compatible', () {
      final legacyJson = {
        'SubRequestId': 'leg_1',
        'Role': 'new member',
        'VoicePart': 'Bass',
        'Location': 'Gothenburg, Sweden',
      };
      final parsed = SubRequest.fromJson(legacyJson, 'leg_1');
      expect(SubRequest.isNewMemberRecord(parsed), isTrue);
      expect(parsed.isNewMember, isTrue);
    });

    testWidgets('5. Event Type is hidden for New Band Member', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Event Type'), findsNothing);
    });

    testWidgets('6. Date & Time is hidden for New Band Member', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Date & Time'), findsNothing);
    });

    testWidgets('7. Event Type and Date & Time remain visible for Substitute', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      expect(find.text('Event Type'), findsOneWidget);
      expect(find.text('Date & Time'), findsOneWidget);
    });

    testWidgets('8. The redundant New Band Member Recruitment box is absent', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('New Band Member Recruitment'), findsNothing);
      expect(find.text('Publish an open position to find a new band member.'), findsNothing);
    });

    testWidgets('9. Exactly one Description / Details field is rendered', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      expect(find.text('Request Description / Details'), findsOneWidget);
      expect(tester.getBottomLeft(find.text('Event Type')).dy,
          lessThan(tester.getTopLeft(find.text('Request Description / Details')).dy));
      expect(tester.getBottomLeft(find.text('Request Description / Details')).dy,
          lessThan(tester.getTopLeft(find.text('Date & Time')).dy));

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Request Description / Details'), findsOneWidget);
      expect(tester.getBottomLeft(find.text('Role / Instrument')).dy,
          lessThan(tester.getTopLeft(find.text('Request Description / Details')).dy));
      expect(tester.getBottomLeft(find.text('Request Description / Details')).dy,
          lessThan(tester.getTopLeft(find.text('Search Source')).dy));
    });

    testWidgets('10. Description / Details remains technically optional', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // For Substitute, publish with empty description succeeds without validation snackbar for description
      // First select event type
      final eventTypeFinder = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(eventTypeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Concert').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Address'),
        'Torggatan 14, Ljusdal',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(1));
    });

    testWidgets('11. Payment Details maps to the existing payDetails field', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      final paid = find.byKey(const ValueKey('paid-gig'));
      expect(tester.widget<Switch>(paid).value, isFalse);
      await tester.ensureVisible(paid);
      await tester.pump();
      await tester.tap(paid);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Payment Details'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'e.g. Travel expenses included, payment after invoice, hotel included'),
        'Hotel and train covered',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Select event type and confirm location
      final eventTypeFinder = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(eventTypeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Concert').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Address'),
        'Torggatan 14, Ljusdal',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.savedBatchRequests.first.payDetails, equals('Hotel and train covered'));
    });

    testWidgets('12. Gigs show Venue then Address and recruitment retains its city field', (tester) async {
      await _pumpFindSubScreen(tester, appState, size: const Size(430, 2400));

      final venue = find.text('Venue');
      final address = find.text('Address');
      expect(venue, findsOneWidget);
      expect(address, findsOneWidget);
      expect(tester.getTopLeft(venue).dy, lessThan(tester.getTopLeft(address).dy));
      expect(find.text('Name of Venue (Optional)'), findsOneWidget);
      expect(find.text(mapAddressHint), findsOneWidget);
      expect(find.text('Location / Venue'), findsNothing);
      final venueDecoration = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Venue'),
      ).decoration!;
      final addressDecoration = tester.widget<TextField>(
        find.descendant(
          of: find.byType(LocationPickerField),
          matching: find.byType(TextField),
        ),
      ).decoration!;
      expect(venueDecoration.hintText, 'Name of Venue (Optional)');
      expect(addressDecoration.hintText, 'Include the street number and city for an exact Map View pin.');
      expect(venueDecoration.helperText, isNull);
      expect(addressDecoration.helperText, isNull);
      expect(venueDecoration.floatingLabelBehavior, FloatingLabelBehavior.always);
      expect(addressDecoration.floatingLabelBehavior, FloatingLabelBehavior.always);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('City / Country'), findsOneWidget);
      expect(find.textContaining('Enter location'), findsNothing);
      expect(find.text('Set on Map'), findsNothing);
      expect(find.byTooltip('Confirm on Map'), findsNothing);
      expect(find.text(mapAddressHint), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('13. The embedded map picker follows the map authoring flag', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      final picker = tester.widget<LocationPickerField>(find.byType(LocationPickerField));
      const enabled = FeatureToggles.enableMapAuthoringInForms;
      expect(picker.addressTextOnly, !enabled);
      expect(find.text('Set on Map'), enabled ? findsOneWidget : findsNothing);
      expect(find.byTooltip('Confirm on Map'), enabled ? findsOneWidget : findsNothing);
    });

    testWidgets('14. New Band Member retains city-level privacy', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // In New Band Member, LocationPickerField has cityPrecisionOnly = true
      final locPicker = tester.widget<LocationPickerField>(find.byType(LocationPickerField));
      expect(locPicker.effectiveCityOnly, isTrue);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'City / Country'),
        'Stockholm, Sweden',
      );
      await tester.pump();
      await tester.tap(find.text('Confirm city · Stockholm'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('City confirmed · Stockholm'), findsOneWidget);
      expect(find.text('Change on Map'), findsNothing);

      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(1));
      final published = appState.mockService.savedBatchRequests.first;
      expect(published.locationPrecision, equals(LocationPrecision.city));
      expect(published.placeId, isNull);
      expect(published.latitude, equals(59.3));
      expect(published.longitude, equals(18.1));
    });

    testWidgets('returning from Edit Band keeps the selected pin and enables audio', (tester) async {
      final band = appState.mockService.bandInfo!;
      appState.mockService.bandInfo = Band(id: band.id, name: band.name, membersBand: band.membersBand);
      await _pumpFindSubScreen(tester, appState);
      final toggle = find.byType(RequestMapVisibilityField);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
      expect(find.text('Upload Audio'), findsNothing);
      final link = find.widgetWithText(TextButton, 'Edit Band');
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Save approval'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(tester.widget<RequestMapVisibilityField>(toggle).enabled, isTrue);
      expect(find.textContaining('Enable location and media sharing'), findsNothing);
      expect(find.text('Upload Audio'), findsOneWidget);
    });

    testWidgets('unapproved band can keep a draft and publish without a pin', (tester) async {
      appState.mockService.bandInfo = Band(id: 'band_1', name: 'Legacy band',
        address: 'Torget 7, Solna',
        membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')});
      await _pumpFindSubScreen(tester, appState, size: const Size(360, 2400));
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final toggle = find.byType(RequestMapVisibilityField);
      await tester.tap(toggle);
      await tester.pump();
      expect(find.textContaining('Enable location and media sharing'), findsOneWidget);
      final publish = find.text('PUBLISH NEW BAND MEMBER SEARCH');
      await tester.tap(publish);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(appState.mockService.publishCalls, 0);
      await tester.tap(toggle);
      await tester.pump();
      await tester.tap(publish);
      await tester.pump();
      expect(appState.mockService.publishCalls, 1);
      expect(appState.mockService.savedBatchRequests.single.showOnMapView, isFalse);
    });

    Band bandWithCity(String? address, {String country = 'SE'}) => Band(
      id: 'band_1', name: 'Band', mapViewPermissionVersion: 1,
      address: address, rehearsalLocation: 'Private street 9, Solna',
      publicLocation: CityLocation.confirmed(
        city: 'Lidingö', region: 'Stockholm', country: 'Sweden', countryCode: country,
      ),
      membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')},
    );

    test('A linked date supplies its own city only for its saved street', () {
      final section = EventStaffingSection(
        event: BandEvent.fromJson({'city': 'Stockholm'}, 'tour'),
        part: EventRehearsal(id: 'day2', date: '2027-01-02', startTime: '10:00',
          endTime: '11:00', location: 'Agavägen 29', city: 'Lidingö'),
        sequence: 2,
        slots: [],
        selectedDate: DateTime(2027, 1, 2),
        startTime: const TimeOfDay(hour: 10, minute: 0),
        endTime: const TimeOfDay(hour: 11, minute: 0),
        titleController: TextEditingController(),
        descriptionController: TextEditingController(),
        venueController: TextEditingController(),
        locationController: TextEditingController(text: 'Agavägen 29'),
      );
      addTearDown(section.dispose);
      expect(section.previewAddress, 'Agavägen 29, Lidingö');
      expect(section.locationController.text, 'Agavägen 29');
      section.locationController.text = 'Agavägen 30';
      expect(section.previewAddress, 'Agavägen 30');
      section.locationController.text = 'Agavägen 29, Unknown';
      expect(section.previewAddress, 'Agavägen 29, Unknown');
    });

    test('New Member only supplements a bare street with a confirmed Swedish city', () {
      MemberBandLocation? source(String? street) => MemberBandLocation.fromBand(bandWithCity(street));
      expect(source(' Agavägen 29 ')!.streetAddress, 'Agavägen 29, Lidingö');
      expect(source('Torget 7, Solna')!.city.locationLabel, 'Solna');
      expect(source('Torget 7, Unknownville'), isNull);
      expect(source('Torget 7, Solna, Stockholm'), isNull);
      expect(source(null)!.city.locationLabel, 'Lidingö');
      expect(source(null)!.streetAddress, isNull);
      expect(MemberBandLocation.fromBand(bandWithCity('Agavägen 29', country: 'NO')), isNull);
      expect(MemberBandLocation.fromBand(Band(address: 'Agavägen 29', location: 'Lidingö')), isNull);
    });

    Future<void> tapMember(WidgetTester tester, Finder target) async {
      await tester.ensureVisible(target);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(target);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    Future<void> openMember(WidgetTester tester) async {
      await _pumpFindSubScreen(tester, appState, size: const Size(320, 1600));
      await tapMember(tester, find.text('Substitute').first);
      await tapMember(tester, find.text('New Band Member').last);
    }

    testWidgets('New Member combines the saved street and band city without a second city field', (tester) async {
      appState.mockService.bandInfo = bandWithCity('Agavägen 29');
      await openMember(tester);
      expect(find.text('City / Country'), findsNothing);
      expect(find.text('Agavägen 29, Lidingö'), findsOneWidget);
      expect(appState.mockService.bandReads, 1);
      await tapMember(tester, find.byType(RequestMapVisibilityField));
      const street = LatLng(59.35, 18.15);
      appState.mockService.draftResponse = () async => const MapAddressMatch(street, approximate: true);
      await tapMember(tester, find.text('Open in Map View'));
      expect(appState.mockService.draftLookups.single.address, 'Agavägen 29, Lidingö');
      expectMapPreview(tester, street, approximate: true, street: true);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tapMember(tester, find.text('Set Map View Pin'));
      expect(appState.mockService.previewAddresses, ['Agavägen 29, Lidingö']);
      await tapMember(tester, find.text('Cancel'));
      await tapMember(tester, find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.usesBandMapAddress, isTrue);
      expect(saved.location, 'Lidingö');
      expect(saved.city, 'Lidingö');
      expect(saved.toJson().toString(), isNot(contains('Agavägen')));
      expect(saved.toJson().toString(), isNot(contains('Private street')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('New Member refreshes an approved band after Edit Band and drops the stale pin', (tester) async {
      appState.mockService.bandInfo = bandWithCity('Agavägen 29');
      await openMember(tester);
      await tapMember(tester, find.byType(RequestMapVisibilityField));
      await tapMember(tester, find.text('Set Map View Pin'));
      tester.widget<GoogleMap>(find.byType(GoogleMap)).onTap!(const LatLng(59.36, 18.13));
      await tester.pump();
      await tapMember(tester, find.text('Use this pin'));
      expect(find.text('Change Map View Pin'), findsOneWidget);
      appState.mockService.editedBandAddress = 'Torget 7, Solna';
      await tapMember(tester, find.text('Edit Band'));
      await tapMember(tester, find.text('Save approval'));
      expect(find.text('Agavägen 29, Lidingö'), findsNothing);
      expect(find.text('Torget 7, Solna'), findsOneWidget);
      expect(find.text('Set Map View Pin'), findsOneWidget);
      expect(find.text('City / Country'), findsNothing);
      await tapMember(tester, find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.city, 'Solna');
      expect(saved.usesBandMapAddress, isTrue);
      expect(saved.savedMemberPin, isNull);
    });

    testWidgets('New Member rechecks a changed address before publishing and accepts only the revised city', (tester) async {
      appState.mockService.bandInfo = bandWithCity('Agavägen 29');
      await openMember(tester);
      appState.mockService.bandInfo = bandWithCity(null);
      final publish = find.text('PUBLISH NEW BAND MEMBER SEARCH');
      await tapMember(tester, publish);
      expect(appState.mockService.publishCalls, 0);
      expect(find.textContaining('The band location changed'), findsOneWidget);
      expect(find.text('Band city'), findsOneWidget);
      expect(find.text('Lidingö, Sweden'), findsOneWidget);
      expect(find.text('Agavägen 29, Lidingö'), findsNothing);
      await tapMember(tester, publish);
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.city, 'Lidingö');
      expect(saved.showOnMapView, isFalse);
      expect(saved.usesBandMapAddress, isFalse);
    });

    testWidgets('New Member opts into the official pin without copying a street to the request', (tester) async {
      final beforePublish = appRouteObserver.publicationRevision;
      appState.mockService.bandInfo = Band(id: 'band_1', name: 'Test Band', mapViewPermissionVersion: 1,
        address: 'Torget 7, Solna', rehearsalLocation: 'Private street 9',
        membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')});
      await _pumpFindSubScreen(tester, appState, size: const Size(360, 2400));
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Upload Audio'), findsNothing);
      expect(find.text('Confirm city · Solna'), findsNothing);
      expect(find.text('City / Country'), findsNothing);
      expect(find.text('Set Map View Pin'), findsNothing);
      expect(find.text('Official Band Address'), findsOneWidget);
      expect(find.text('Torget 7, Solna'), findsOneWidget);
      expect(find.text('Edit Band'), findsOneWidget);
      expect(find.text(_addressMapHelp), findsOneWidget);
      expect(find.text('Approximate city pin available.'), findsNothing);
      final toggle = find.byType(RequestMapVisibilityField);
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<RequestMapVisibilityField>(toggle).enabled, isTrue);
      final publish = find.text('PUBLISH NEW BAND MEMBER SEARCH');
      await tester.tap(publish);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(appState.mockService.publishCalls, 1);
      final saved = appState.mockService.savedBatchRequests.single;
      expect(appRouteObserver.publicationRevision, beforePublish + 1);
      expect(saved.extraFields['useBandMapAddress'], isTrue);
      expect(saved.city, 'Solna');
      expect(saved.locationPrecision, LocationPrecision.city);
      expect(saved.toJson().toString(), isNot(contains('Torget 7')));
      expect(saved.toJson().toString(), isNot(contains('Private street')));
      expect(SubRequest.fromJson(saved.toJson(), 'new').usesBandMapAddress, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('New Member manually adjusts one pin and keeps the address out of the posting', (tester) async {
      appState.mockService.bandInfo = Band(id: 'band_1', name: 'Band', mapViewPermissionVersion: 1,
        address: 'Torget 7, Solna',
        membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')});
      await _pumpFindSubScreen(tester, appState, size: const Size(320, 1600));
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(item);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tap(find.text('Substitute').first);
      await tap(find.text('New Band Member').last);
      await tap(find.byType(RequestMapVisibilityField));
      final map = find.byType(GoogleMap);
      expect(map, findsNothing);
      const street = LatLng(59.362, 18.009);
      appState.mockService.draftResponse = () async => const MapAddressMatch(street);
      await tap(find.text('Open in Map View'));
      expect(appState.mockService.draftLookups, [(address: 'Torget 7, Solna', bandId: 'band_1')]);
      expectMapPreview(tester, street, approximate: false, street: true);
      expect(find.textContaining('Torget 7'), findsNothing);
      expect(appState.mockService.previewAddresses, isEmpty);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tap(find.text('Set Map View Pin'));
      expect(appState.mockService.previewAddresses, ['Torget 7, Solna']);
      expect(find.textContaining('exact spot you choose'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Use this pin')).onPressed, isNull);
      const first = LatLng(59.36, 18.0123);
      tester.widget<GoogleMap>(map).onTap!(first);
      await tester.pump();
      await tap(find.text('Use this pin'));
      expect(find.text('Exact pin available.'), findsOneWidget);
      await tap(find.text('Change Map View Pin'));
      expect(tester.widget<GoogleMap>(map).markers.single.position, first);
      tester.widget<GoogleMap>(map).onTap!(const LatLng(59.37, 18.02));
      await tester.pump();
      await tap(find.text('Cancel'));
      await tap(find.text('Change Map View Pin'));
      expect(tester.widget<GoogleMap>(map).markers.single.position, first);
      const moved = LatLng(59.361234, 18.012345);
      tester.widget<GoogleMap>(map).onTap!(moved);
      await tester.pump();
      await tap(find.text('Use this pin'));
      expect(find.text('Upload Audio'), findsNothing);
      await tap(find.text('Open in Map View'));
      expectMapPreview(tester, moved, approximate: false);
      expect(appState.mockService.draftLookups, hasLength(1));
      expect(find.textContaining('Torget 7'), findsNothing);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.location, 'Solna');
      expect(saved.locationPrecision, LocationPrecision.city);
      expect([saved.latitude, saved.longitude], [59.4, 18.0]);
      expect(saved.toJson()['memberMapPin'], {
        'city':'Solna', 'latitude':moved.latitude, 'longitude':moved.longitude,
      });
      expect(saved.toJson().toString(), isNot(contains('Torget')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('New Member discards stale and hidden selections', (tester) async {
      await _pumpFindSubScreen(tester, appState, size: const Size(390, 1800));
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tap(find.text('Substitute').first);
      await tap(find.text('New Band Member').last);
      final toggle = find.byType(RequestMapVisibilityField);
      await tap(toggle);
      expect(find.text('Set Map View Pin'), findsNothing);
      Future<void> choose(String city, LatLng point) async {
        await tester.enterText(find.widgetWithText(TextFormField, 'City / Country'), city);
        await tester.pump();
        expect(find.text('Change Map View Pin'), findsNothing);
        expect(find.text('Set Map View Pin'), findsNothing);
        await tap(find.text('Confirm city · $city'));
        await tap(find.text('Set Map View Pin'));
        tester.widget<GoogleMap>(find.byType(GoogleMap)).onTap!(point);
        await tester.pump();
        await tap(find.text('Use this pin'));
        expect(find.text('Change Map View Pin'), findsOneWidget);
      }
      await choose('Solna', const LatLng(59.36, 18.02));
      await tap(find.text('Use automatic location'));
      expect(find.text('Set Map View Pin'), findsOneWidget);
      await choose('Ljusdal', const LatLng(61.82, 16.09));
      await choose('Stockholm', const LatLng(59.33, 18.06));
      await tap(toggle);
      expect(find.text('Change Map View Pin'), findsNothing);
      await tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.city, 'Stockholm');
      expect(saved.showOnMapView, isFalse);
      expect(saved.toJson().containsKey('memberMapPin'), isFalse);
    });

    testWidgets('Reopening a city-only New Band Member request keeps the chosen city', (tester) async {
      appState.mockService.bandInfo = Band(id: 'band_1', name: 'Test Band', mapViewPermissionVersion: 1,
        address: 'Torget 7, Solna',
        membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')});
      await _pumpFindSubScreen(tester, appState, initialRequest: SubRequest(
        requestType: 'New Band Member', city: 'Ljusdal', bandId: 'band_1',
        showOnMapView: true, locationPrecision: LocationPrecision.city, status: 'draft',
      ));
      final field = tester.widget<LocationPickerField>(find.byType(LocationPickerField));
      expect(field.controller.text, 'Ljusdal, Sweden');
      expect(find.textContaining('Torget 7'), findsNothing);
      expect(find.text('PUBLISH NEW BAND MEMBER SEARCH'), findsOneWidget);
      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.city, 'Ljusdal');
      expect(saved.showOnMapView, isTrue);
      expect(saved.usesBandMapAddress, isFalse);
    });

    testWidgets('New Member falls back to a confirmed city for an unknown band address', (tester) async {
      appState.mockService.bandInfo = Band(id: 'band_1', name: 'Test Band', mapViewPermissionVersion: 1,
        address: 'Torget 7, Unknownville',
        membersBand: {'organizer_1': BandMember(userId: 'organizer_1', role: 'Leader')});
      await _pumpFindSubScreen(tester, appState, size: const Size(360, 2400));
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final field = find.widgetWithText(TextFormField, 'City / Country');
      expect(find.text('Enter a city, then tap Confirm city.'), findsOneWidget);
      await tester.enterText(field, 'Solna, Sweden');
      await tester.pump();
      final confirm = find.text('Confirm city · Solna');
      expect(confirm, findsOneWidget);
      await tester.tap(confirm);
      await tester.pump();
      expect(tester.widget<LocationPickerField>(find.byType(LocationPickerField)).controller.text, 'Solna, Sweden');
      expect(find.text('City confirmed · Solna'), findsOneWidget);
      expect(find.text('Approximate city pin available.'), findsOneWidget);
      expect(find.text('Set on Map'), findsNothing);

      final toggle = find.byType(RequestMapVisibilityField);
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<RequestMapVisibilityField>(toggle).enabled, isTrue);
      final publish = find.text('PUBLISH NEW BAND MEMBER SEARCH');
      await tester.tap(publish);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(appState.mockService.publishCalls, 1);
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.city, 'Solna');
      expect(saved.location, 'Solna');
      expect(saved.usesBandMapAddress, isFalse);
      expect(saved.toJson().toString(), isNot(contains('Unknownville')));
      expect(saved.showOnMapView, isTrue);
      expect(saved.placeId, isNull);
      expect(saved.locationPrecision, LocationPrecision.city);
      expect([saved.latitude, saved.longitude], [59.4, 18.0]);

      final reloaded = SubRequest.fromJson(saved.toJson(), 'solna-member');
      final item = SubRequestMapTarget.forDiscovery(reloaded)!;
      expect(isItemMatchingFilter(item: item, mainCategory: 'Sub & Member Search',
          subCategory: 'New Members', instrumentQuery: ''), isTrue);
      final marker = processUnifiedMapItems(
        staffingAndPromoItems: [item],
        eventItems: [],
      ).single;
      expect(marker.kind, MapItemKind.newMemberRequest);
      expect(marker.position.latitude, closeTo(59.36, 0.001));
      expect(marker.position.longitude, closeTo(18.001, 0.001));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Changing a confirmed city requires a new match before publication', (tester) async {
      await _pumpFindSubScreen(tester, appState);
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final field = find.widgetWithText(TextFormField, 'City / Country');
      await tester.enterText(field, '  solna , Sverige ');
      await tester.pump();
      await tester.tap(find.text('Confirm city · Solna'));
      await tester.pump();
      expect(tester.widget<LocationPickerField>(find.byType(LocationPickerField)).controller.text, 'Solna, Sverige');
      for (final input in ['Solnavägen 10', 'Solna, Norway', 'Unknownville']) {
        await tester.enterText(field, input);
        await tester.pump();
        expect(find.textContaining('Confirm city ·'), findsNothing);
        expect(find.textContaining('City confirmed ·'), findsNothing);
        expect(find.text('Approximate city pin available.'), findsNothing);
        expect(find.textContaining('No matching city'), findsOneWidget);
      }
      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      expect(appState.mockService.publishCalls, 0);
      await tester.enterText(field, 'Lidingö, Sweden');
      await tester.pump();
      await tester.tap(find.text('Confirm city · Lidingö'));
      await tester.pump();
      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.city, 'Lidingö');
      expect(saved.showOnMapView, isFalse);
      expect(SubRequestMapTarget.forDiscovery(
        SubRequest.fromJson(saved.toJson(), 'lidingo-member'),
      ), isNull);
    });

    testWidgets('15. Substitute retains exact confirmed venue behavior', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      final locPicker = tester.widget<LocationPickerField>(find.byType(LocationPickerField));
      expect(locPicker.effectiveCityOnly, isFalse);
    });

    testWidgets('16. Switching request types does not serialize hidden stale fields', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Select event type for substitute
      final eventTypeFinder = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(eventTypeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Concert').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final city = find.byType(LocationPickerField);
      final mapSwitch = find.byType(RequestMapVisibilityField);
      expect(mapSwitch, findsOneWidget);
      final heading = find.text(_mapPinHeading);
      expect(heading, findsOneWidget);
      expect(tester.getTopLeft(heading).dy, greaterThan(tester.getBottomLeft(city).dy));
      final cityHelp = find.text('Confirm your city to show an approximate pin in Map View. No street address is shown.');
      expect(cityHelp, findsOneWidget);
      expect(tester.getTopLeft(cityHelp).dy, greaterThan(tester.getBottomLeft(heading).dy));
      expect(tester.getBottomLeft(mapSwitch).dy, lessThan(tester.getTopLeft(heading).dy));
      expect(find.text(_addressMapHelp), findsOneWidget);

      expect(find.textContaining('An exact pin needs'), findsNothing);
      expect(tester.widget<LocationPickerField>(city).effectiveCityOnly, isTrue);
      expect(find.text('Address'), findsNothing);
      await tester.tap(mapSwitch);
      await tester.pump();
      expect(tester.widget<RequestMapVisibilityField>(mapSwitch).enabled, isTrue);
      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      expect(appState.mockService.publishCalls, 0);
      expect(find.text('Please confirm a valid city or location before publishing.'), findsOneWidget);
      tester.widget<LocationPickerField>(city).controller.text = 'Stockholm, Sweden';
      final locationState = tester.state<LocationPickerFieldState>(city);
      locationState.confirmLocationForTesting(
        const CanonicalLocation(
          latitude: 59.3293,
          longitude: 18.0686,
          locationLabel: 'Stockholm, Sweden',
          precision: LocationPrecision.city,
          status: LocationResolutionStatus.resolved,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Approximate city pin available.'), findsOneWidget);
      expect(tester.widget<RequestMapVisibilityField>(mapSwitch).enabled, isTrue);
      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(1));
      final published = appState.mockService.savedBatchRequests.first;
      expect(published.showOnMapView, isTrue);
      expect(published.locationPrecision, LocationPrecision.city);
      expect(published.latitude, 59.3);
      expect(published.longitude, 18.1);
      expect(published.placeId, isNull);
      expect(published.date, isNull);
      expect(published.startTime, isNull);
      expect(published.endTime, isNull);
      expect(published.extraFields['eventType'], isNull);
    });

    testWidgets('17. Switching back safely preserves applicable form input', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Enter description
      await tester.enterText(
        find.widgetWithText(TextField, 'Add description'),
        'Fun jazz gig in Sundsvall',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Fun jazz gig in Sundsvall'), findsOneWidget);

      // Switch back to Substitute
      await tester.tap(find.text('New Band Member').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Substitute').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Fun jazz gig in Sundsvall'), findsOneWidget);
    });

    testWidgets('18. Publishing New Band Member succeeds', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final locationState = tester.state<LocationPickerFieldState>(find.byType(LocationPickerField));
      locationState.confirmLocationForTesting(
        const CanonicalLocation(
          latitude: 59.3293,
          longitude: 18.0686,
          locationLabel: 'Stockholm, Sweden',
          precision: LocationPrecision.city,
          status: LocationResolutionStatus.resolved,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(1));
      final published = appState.mockService.savedBatchRequests.first;
      expect(published.role, equals('New Member'));
      expect(published.requestType, equals('New Member'));
      expect(published.venue, isNull);
    });

    testWidgets('19. Publishing Substitute uses the entered address without pin confirmation', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      final eventTypeFinder = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(eventTypeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Concert').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final location = find.widgetWithText(TextFormField, 'Address');
      await tester.enterText(
        location,
        ' Torggatan 14, Ljusdal ',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Venue'), ' Kulturhus 32 ');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Open in Google Maps'), findsNothing);
      final preview = find.text('Open in Map View');
      await tester.ensureVisible(preview);
      expect(appState.mockService.draftLookups, isEmpty);
      const street = LatLng(61.83, 16.096);
      appState.mockService.draftResponse = () async => const MapAddressMatch(street, approximate: true);
      await tester.tap(preview);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(appState.mockService.draftLookups, [(address: 'Torggatan 14, Ljusdal', bandId: 'band_1')]);
      expectMapPreview(tester, street, approximate: true, street: true);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(appState.mockService.previewAddresses, isEmpty);
      expect(find.text('Set on Map'), FeatureToggles.enableMapAuthoringInForms ? findsOneWidget : findsNothing);
      final mapSwitch = find.byType(RequestMapVisibilityField);
      await tester.ensureVisible(mapSwitch);
      expect(find.text('Set Map View Pin'), findsNothing);
      expect(tester.widget<RequestMapVisibilityField>(mapSwitch).enabled, isFalse);
      expect(appState.mockService.publishCalls, 0);
      await tester.ensureVisible(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      await tester.tap(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(1));
      final published = appState.mockService.savedBatchRequests.first;
      expect(published.role, equals('Substitute'));
      expect(published.requestType, equals('Substitute'));
      expect(published.location, 'Torggatan 14, Ljusdal');
      final reloaded = SubRequest.fromJson(published.toJson(), 'saved');
      expect(reloaded.showOnMapView, isFalse);
      expect(published.extraFields, isNot(contains('resolveMapLocationOnPublish')));
      expect(reloaded.location, 'Torggatan 14, Ljusdal');
      expect(reloaded.venue, 'Kulturhus 32');
      expect(published.city, 'Ljusdal');
      expect(published.latitude, isNull);
      expect(published.longitude, isNull);
      expect(published.placeId, isNull);
      expect(published.locationStatus, LocationResolutionStatus.unresolved);
    });

    testWidgets('Set Map View Pin is optional, follows the address and publishes only the chosen pin', (tester) async {
      await _pumpFindSubScreen(tester, appState);
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      }
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type'));
      await tap(find.text('Concert').last);
      final address = find.widgetWithText(TextFormField, 'Address');
      await tester.enterText(address, 'Agavägen 29, Lidingö');
      await tester.pump();
      expect(find.text('Set Map View Pin'), findsNothing);
      await tap(find.byType(RequestMapVisibilityField));
      expect(find.byType(GoogleMap), findsNothing);
      Future<void> choose(LatLng position) async {
        await tap(find.text('Set Map View Pin'));
        final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
        if (appState.mockService.previewAddresses.length == 1) {
          expect(map.initialCameraPosition.target, const LatLng(59.35, 18.15));
          expect(map.markers.single.position, const LatLng(59.35, 18.15));
        } else {
          expect(map.markers, isEmpty);
          expect(find.textContaining('Exact address unavailable'), findsOneWidget);
        }
        expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Use this pin')).onPressed, isNull);
        map.onTap!(position);
        await tester.pump();
        await tap(find.text('Use this pin'));
        expect(find.text('Change Map View Pin'), findsOneWidget);
      }
      await choose(const LatLng(59.37, 18.16));
      await tap(find.text('Open in Map View'));
      expectMapPreview(tester, const LatLng(59.37, 18.16), approximate: false);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(address, 'Kungsgatan 63, Stockholm');
      await tester.pump();
      expect(find.text('Change Map View Pin'), findsNothing);
      await choose(const LatLng(59.333, 18.056));
      await tap(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      expect(appState.mockService.previewAddresses, ['Agavägen 29, Lidingö', 'Kungsgatan 63, Stockholm']);
      final saved = appState.mockService.savedBatchRequests.single;
      expect(saved.location, 'Kungsgatan 63, Stockholm');
      expect(saved.latitude, 59.333);
      expect(saved.longitude, 18.056);
      expect(saved.locationPrecision, LocationPrecision.exact);
      expect(saved.extraFields, isNot(contains('resolveMapLocationOnPublish')));
      expect(tester.takeException(), isNull);
    });

    for (final (town, location) in [
      ('Ljusdal', 'Torggatan 14, Ljusdal'),
      ('Solna', 'Ankdammsgatan 32, Solna'),
    ]) {
      testWidgets('Map opt-in publishes a new Substitute with one click and no dialog in $town', (tester) async {
        await _pumpFindSubScreen(tester, appState);
        final type = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
        await tester.tap(type);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(find.text('Concert').last);
        await tester.pump(const Duration(milliseconds: 350));
        final address = find.widgetWithText(TextFormField, 'Address');
        await tester.enterText(address, '$town, Sweden');
        await tester.pump();
        final mapSwitch = find.byType(RequestMapVisibilityField);
        expect(mapSwitch, findsOneWidget);
        await tester.ensureVisible(mapSwitch);
        expect(find.text('Approximate city pin available.'), findsOneWidget);
        await tester.enterText(address, location);
        await tester.pump();
        expect(find.text(_addressMapHelp), findsOneWidget);
        await tester.tap(mapSwitch);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.widget<RequestMapVisibilityField>(mapSwitch).enabled, isTrue);
        expect(appState.mockService.publishCalls, 0);
        final submit = find.textContaining('PUBLISH SUBSTITUTE REQUESTS');
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(AlertDialog), findsNothing);
        expect(appState.mockService.publishCalls, 1);
        final stored = SubRequest.fromJson(appState.mockService.savedBatchRequests.single.toJson(), 'saved');
        expect(stored.showOnMapView, isTrue);
        expect(stored.location, location);
        expect(stored.eventId, 'freelance_event');
        expect(find.widgetWithText(SnackBarAction, 'Manage Requests'), findsOneWidget);
        expect(stored.isLive, isTrue);
        expect(stored.hasValidCoordinates, isFalse);
        expect(stored.extraFields['resolveMapLocationOnPublish'], isTrue);
        expect(appState.mockService.previewAddresses, isEmpty);
      });
    }

    testWidgets('Edit Band hands one local track to the correct Substitute request', (tester) async {
      final service = appState.mockService;
      final band = service.bandInfo!;
      service.bandMembers.addAll(band.membersBand.values);
      installTrackPicker().name = 'Band take.wav';
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: MaterialApp(home: EditBandInfoScreen(band: band)),
      ));
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
      }
      Future<void> tap(Finder value) async {
        await tester.ensureVisible(value);
        await tester.pump();
        await tester.tap(value);
        await settle();
      }
      await settle();
      await tap(find.text('Upload Audio'));
      expect(find.byType(FindSubScreen), findsOneWidget);
      expect(find.text('Band take'), findsOneWidget);
      expect(tester.widget<RequestMapVisibilityField>(find.byType(RequestMapVisibilityField)).enabled, isTrue);
      expect(service.audioUploads, 0);
      expect(service.publishCalls, 0);
      await tap(find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type'));
      await tester.tap(find.text('Concert').last);
      await settle();
      final address = find.widgetWithText(TextFormField, 'Address');
      await tester.ensureVisible(address);
      await tester.enterText(address, 'Torggatan 14, Ljusdal');
      await settle();
      await tap(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      expect(service.publishCalls, 1);
      expect(service.audioUploads, 1);
      expect(service.audioBand, 'band_1');
      expect(service.audioTitle, 'Band take');
      expect(service.savedBatchRequests.single.extraFields['mapTrackId'], isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('New substitutes share one switch beside the address at 320 px', (tester) async {
      final beforePublish = appRouteObserver.publicationRevision;
      installTrackPicker().name = 'Lidingö Live.02.wav';
      await _pumpFindSubScreen(tester, appState, size: const Size(320, 740));
      final type = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.ensureVisible(type);
      await tester.tap(type);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Concert').last);
      await tester.pump(const Duration(milliseconds: 350));

      final address = find.widgetWithText(TextFormField, 'Address');
      expect(tester.renderObject<RenderParagraph>(find.text(mapAddressHint)).didExceedMaxLines, isFalse);
      await tester.ensureVisible(address);
      await tester.enterText(address, 'Torggatan 14, Ljusdal');
      await tester.pump();
      final switches = find.byType(RequestMapVisibilityField);
      await tester.ensureVisible(switches);
      await tester.tap(switches);
      await tester.pump();
      await tester.pump(); // The server capability check completes after mount.
      final upload = find.text('Upload Audio');
      await tester.ensureVisible(upload);
      await tester.tap(upload);
      await tester.pump();
      final title = find.widgetWithText(TextFormField, 'Track Name (Optional)');
      final info = find.widgetWithText(TextFormField, 'Track Info (Optional)');
      expect(find.text('Audio selected · WAV'), findsOneWidget);
      expect(find.text('Lidingö Live.02.wav'), findsNothing);
      expect(find.descendant(of: title, matching: find.text('Lidingö Live.02')), findsOneWidget);
      for (final action in ['Replace Audio', 'Remove Audio']) {
        expect(tester.getTopLeft(find.text(action)).dy, greaterThan(tester.getBottomLeft(info).dy));
      }
      await tester.enterText(title, 'Demo');
      await tester.enterText(info, 'Live in Lidingö');
      expect(appState.mockService.audioUploads, 0);
      final add = find.text('+ Add another Substitute');
      await tester.ensureVisible(add);
      await tester.tap(add);
      await tester.pump();

      expect(switches, findsOneWidget);
      final heading = find.text(_mapPinHeading);
      final help = find.text(_addressMapHelp);
      expect(heading, findsOneWidget);
      expect(help, findsOneWidget);
      expect(tester.widget<Text>(heading).style, tester.widget<Text>(find.text('Paid Gig')).style);
      expect(tester.getTopLeft(heading).dy, greaterThan(tester.getBottomLeft(find.byType(LocationPickerField)).dy));
      expect(tester.getTopLeft(help).dy - tester.getBottomLeft(heading).dy, closeTo(4, 0.1));
      expect(tester.getBottomLeft(switches.last).dy, lessThan(tester.getTopLeft(heading).dy));
      expect(tester.getBottomLeft(find.text('Request Description / Details')).dy,
          lessThan(tester.getTopLeft(find.text('Date & Time')).dy));
      expect(find.textContaining('Applies to all new positions for this date.'), findsOneWidget);
      expect(tester.widget<RequestMapVisibilityField>(switches).enabled, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      final publish = find.text('PUBLISH SUBSTITUTE REQUESTS (2)');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(appState.mockService.publishCalls, 1);
      expect(appState.mockService.audioUploads, 1);
      expect(appState.mockService.audioBand, 'band_1');
      expect(appState.mockService.audioTitle, 'Demo');
      expect(appState.mockService.audioInfo, 'Live in Lidingö');
      final published = appState.mockService.savedBatchRequests;
      expect(appRouteObserver.publicationRevision, beforePublish + 1);
      expect(published, hasLength(2));
      for (final request in published) {
        expect(request.toJson()['mapTrackId'], '1'.padLeft(32,'0'));
        expect(request.toJson().containsKey('audioSnippetUrl'), isFalse);
      }
      expect(published.map((request) => request.location), everyElement('Torggatan 14, Ljusdal'));
      expect(published.map((request) => request.showOnMapView), [true, true]);
      for (final request in published) {
        expect(request.isPaid, isFalse);
        expect(request.payAmount, isNull);
        expect(request.payAmountMinor, isNull);
        expect(request.payDetails, isNull);
      }
      expect(published.map((request) => request.extraFields['resolveMapLocationOnPublish']), [true, true]);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('An unresolved address keeps the edited draft and permits a list-only retry', (tester) async {
      final beforePublish = appRouteObserver.publicationRevision;
      await _pumpFindSubScreen(tester, appState);
      final type = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(type);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Concert').last);
      await tester.pump(const Duration(milliseconds: 350));

      final address = find.widgetWithText(TextFormField, 'Address');
      await tester.enterText(address, 'Torggatan 14, Ljusdal');
      final mapSwitch = find.byType(RequestMapVisibilityField);
      await tester.ensureVisible(mapSwitch);
      await tester.tap(mapSwitch);
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);

      await tester.ensureVisible(address);
      await tester.enterText(address, 'Unknown street 3, Unknownville');
      await tester.pump();
      expect(find.text('Open in Map View'), findsNothing);
      await tester.enterText(address, 'Turistvägen 3, Järvsö');
      appState.mockService.publishError = FirebaseFunctionsException(
        code: 'failed-precondition',
        message: 'Address lookup did not find a reliable position.',
        details: {'reason': 'map-address-unresolved'},
      );
      final publish = find.textContaining('PUBLISH SUBSTITUTE REQUESTS');
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Add or correct the locality'), findsOneWidget);
      expect(tester.widget<TextFormField>(address).controller!.text, 'Turistvägen 3, Järvsö');
      expect(appState.mockService.publishCalls, 1);
      expect(appState.mockService.savedBatchRequests, isEmpty);

      appState.mockService.publishError = null;
      await tester.ensureVisible(mapSwitch);
      await tester.tap(mapSwitch);
      await tester.pump();
      await tester.ensureVisible(publish);
      await tester.tap(publish);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final stored = appState.mockService.savedBatchRequests.single;
      expect(appState.mockService.publishCalls, 2);
      expect(stored.location, 'Turistvägen 3, Järvsö');
      expect(appRouteObserver.publicationRevision, beforePublish);
      expect(stored.showOnMapView, isFalse);
      expect(stored.hasValidCoordinates, isFalse);
    });

    test('Published feed coordinates become Map View targets with their saved precision', () {
      final now = DateTime.utc(2026, 12, 8);
      for (final precision in ['exact', 'city']) {
        final row = SubRequest.fromJson({
          'requestType': 'Substitute', 'showOnMapView': true,
          'mapAddressResolved': true, 'locationPrecision': precision,
          'location': 'Torggatan 14, Ljusdal', 'city': 'Ljusdal',
          'latitude': 61.8271, 'longitude': 16.0984,
          'date': now.add(const Duration(days: 3)).toIso8601String(),
          'status': 'published',
        }, 'saved_request');
        final discoverable = SubRequestMapTarget.forDiscovery(row)!;
        final target = SubRequestMapTarget.fromRequest(discoverable)!;
        expect([target.latitude, target.longitude], [61.8271, 16.0984]);
        expect(discoverable.locationPrecision?.name, precision);
        expect(target.approximate, precision != 'exact');
        expect(discoverable.location, 'Torggatan 14, Ljusdal');
        expect(SubRequestMapTarget.forDiscovery(row.copyWith(showOnMapView: false)), isNull);
        final marker = processUnifiedMapItems(
          staffingAndPromoItems: [discoverable], eventItems: [], now: now,
        ).single;
        expect([marker.originalPosition.latitude, marker.originalPosition.longitude], [61.8271, 16.0984]);
      }
    });

    test('20. Automatic Map View projection behavior remains intact', () {
      final newMember = SubRequest(
        role: 'New Member',
        requestType: 'New Member',
        latitude: 59.3,
        longitude: 18.1,
        locationPrecision: LocationPrecision.city,
        location: 'Stockholm, Sweden',
      );
      expect(classifyMapItem(newMember), equals(MapItemKind.newMemberRequest));

      final sub = SubRequest(
        role: 'Substitute',
        requestType: 'Substitute',
        latitude: 62.3908,
        longitude: 17.3069,
        locationPrecision: LocationPrecision.exact,
        location: 'Sundsvall, Sweden',
      );
      expect(classifyMapItem(sub), equals(MapItemKind.staffingRequest));
    });

    test('21. Manage Requests and Find Gigs still classify both request types correctly', () {
      final newMember = SubRequest(
        role: 'New Member',
        requestType: 'New Member',
      );
      final sub = SubRequest(
        role: 'Substitute',
        requestType: 'Substitute',
      );

      final gigGroupNewMember = GigGroup(
        groupId: 'g1',
        title: 'Recruitment',
        earliestDate: DateTime.now(),
        requests: [newMember],
      );
      expect(gigGroupNewMember.isNewMember, isTrue);

      final gigGroupSub = GigGroup(
        groupId: 'g2',
        title: 'Gig',
        earliestDate: DateTime.now(),
        requests: [sub],
      );
      expect(gigGroupSub.isNewMember, isFalse);
    });

    testWidgets('22. The form has no overflow at 320 px', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await _pumpFindSubScreen(tester, appState);

      expect(tester.takeException(), isNull);

      // Switch to New Band Member at 320 px
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(tester.takeException(), isNull);
    });

    testWidgets('23. Switching Substitute -> New Band Member clears exact venue coordinates and placeId', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Confirm exact venue on Substitute
      final locStateSub = tester.state<LocationPickerFieldState>(find.byType(LocationPickerField));
      locStateSub.confirmLocationForTesting(
        const CanonicalLocation(
          latitude: 59.33258,
          longitude: 18.0649,
          locationLabel: 'Fasching, Kungsgatan 63, Stockholm',
          precision: LocationPrecision.exact,
          placeId: 'google_place_fasching_123',
          status: LocationResolutionStatus.resolved,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(locStateSub.isConfirmed, isTrue);
      expect(locStateSub.currentLocation?.placeId, equals('google_place_fasching_123'));
      expect(locStateSub.currentLocation?.precision, equals(LocationPrecision.exact));

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // After switching, confirmed coordinates and placeId must be completely invalidated
      final locStateNewMember = tester.state<LocationPickerFieldState>(find.byType(LocationPickerField));
      expect(locStateNewMember.isConfirmed, isFalse);
      expect(locStateNewMember.currentLocation?.latitude, isNull);
      expect(locStateNewMember.currentLocation?.longitude, isNull);
      expect(locStateNewMember.currentLocation?.placeId, isNull);

      // Attempting to publish without reconfirming city location is blocked
      await tester.tap(find.text('PUBLISH NEW BAND MEMBER SEARCH'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(0));
      expect(find.text('Please confirm a valid city or location before publishing.'), findsOneWidget);
    });

    testWidgets('24. Switching from New Band Member clears city coordinates and requires address text', (tester) async {
      await _pumpFindSubScreen(tester, appState);

      // Switch to New Band Member
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('New Band Member').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Confirm city-level location
      final locStateNewMember = tester.state<LocationPickerFieldState>(find.byType(LocationPickerField));
      locStateNewMember.confirmLocationForTesting(
        const CanonicalLocation(
          latitude: 59.3,
          longitude: 18.1,
          locationLabel: 'Stockholm, Sweden',
          precision: LocationPrecision.city,
          status: LocationResolutionStatus.resolved,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(locStateNewMember.isConfirmed, isTrue);

      // Switch back to Substitute
      await tester.tap(find.text('New Band Member').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Substitute').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Verified: confirmed status is invalidated upon transition to Substitute
      final locStateSub = tester.state<LocationPickerFieldState>(find.byType(LocationPickerField));
      expect(locStateSub.isConfirmed, isFalse);
      expect(locStateSub.currentLocation?.latitude, isNull);

      // Select event type
      final eventTypeFinder = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(eventTypeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Concert').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // The city confirmation and a venue name do not replace the required address.
      await tester.enterText(find.widgetWithText(TextField, 'Venue'), 'Studio 21');
      await tester.pump();
      expect(find.text('Open in Google Maps'), findsNothing);
      await tester.tap(find.textContaining('PUBLISH SUBSTITUTE REQUESTS'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(appState.mockService.publishCalls, equals(0));
      expect(find.text('Please enter the gig address.'), findsOneWidget);
    });

    testWidgets('25. Other requests can opt in and publish without a map dialog', (tester) async {
      final beforePublish = appRouteObserver.publicationRevision;
      await _pumpFindSubScreen(tester, appState);

      // Switch to Other
      await tester.tap(find.text('Substitute').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Other').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Name of Venue (Optional)'), findsOneWidget);
      expect(find.text('Other Request'), findsOneWidget);
      final addressInput = tester.widget<TextField>(find.widgetWithText(TextField, 'Address'));
      expect(addressInput.decoration!.hintText, mapAddressHint);
      expect(addressInput.decoration!.helperText, isNull);
      expect(addressInput.decoration!.floatingLabelBehavior, FloatingLabelBehavior.always);
      expect(find.text('Producer, Sound Engineer, DJ, etc.'), findsOneWidget);
      expect(tester.getBottomLeft(find.text('Request Type')).dy,
          lessThan(tester.getTopLeft(find.text('Other Request')).dy));
      expect(tester.getBottomLeft(find.text('Role / Instrument')).dy,
          lessThan(tester.getTopLeft(find.text('Event Type')).dy));
      expect(tester.getBottomLeft(find.text('Event Type')).dy,
          lessThan(tester.getTopLeft(find.text('Search Source')).dy));

      // Select event type
      final eventTypeFinder = find.widgetWithText(DropdownButtonFormField<String>, 'Select Event Type');
      await tester.tap(eventTypeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Concert').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Enter the address without using an embedded map.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Address'),
        'Kungsgatan 63, Stockholm',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Enter description
      await tester.enterText(
        find.widgetWithText(TextField, 'Add description'),
        'Need sound engineer for concert',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Open in Google Maps'), findsNothing);
      final preview = find.text('Open in Map View');
      await tester.ensureVisible(preview);
      appState.mockService.draftResponse = () async => throw TimeoutException('offline');
      await tester.tap(preview);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(appState.mockService.draftLookups, [(address: 'Kungsgatan 63, Stockholm', bandId: 'band_1')]);
      expectMapPreview(tester, const LatLng(59.3293, 18.0686), approximate: true);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Need sound engineer for concert'), findsOneWidget);
      expect(appState.mockService.publishCalls, 0);
      // Tap PUBLISH REQUEST
      final mapSwitch = find.byType(RequestMapVisibilityField);
      expect(mapSwitch, findsOneWidget);
      final heading = find.text(_mapPinHeading);
      final help = find.text(_addressMapHelp);
      expect(heading, findsOneWidget);
      expect(help, findsOneWidget);
      expect(tester.getTopLeft(heading).dy, greaterThan(tester.getBottomLeft(find.byType(LocationPickerField)).dy));
      expect(tester.getBottomLeft(mapSwitch).dy, lessThan(tester.getTopLeft(heading).dy));
      await tester.ensureVisible(mapSwitch);
      await tester.tap(mapSwitch);
      await tester.pump();
      expect(tester.widget<RequestMapVisibilityField>(mapSwitch).enabled, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.ensureVisible(find.text('PUBLISH REQUEST'));
      await tester.tap(find.text('PUBLISH REQUEST'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Upload Audio'), findsNothing);
      expect(appState.mockService.publishCalls, equals(1));
      final published = appState.mockService.savedBatchRequests.first;
      expect(appRouteObserver.publicationRevision, beforePublish + 1);
      expect(published.requestType, equals('Other'));
      expect(published.isPaid, isFalse);
      expect(published.payAmount, isNull);
      expect(published.payDetails, isNull);
      expect(published.role, equals('Other'));
      expect(published.description, equals('Need sound engineer for concert'));
      expect(published.location, equals('Kungsgatan 63, Stockholm'));
      expect(published.latitude, isNull);
      expect(published.longitude, isNull);
      expect(published.showOnMapView, isTrue);
      expect(published.extraFields['resolveMapLocationOnPublish'], isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}

