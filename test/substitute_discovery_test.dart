import 'dart:async';

import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/find_gigs_screen.dart';
import 'package:musicians_flutter/views/manage_events_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/bounded_ui_pump.dart';

class _Feeds {
  final streams = <String, StreamController<Object?>>{};
  Stream<Object?> watch(String path) => streams
      .putIfAbsent(path, () => StreamController<Object?>.broadcast())
      .stream;
  void write(String path, Object? rows) => streams[path]!.add(rows);
}

class _Service extends FirebaseService {
  _Service(this.uid, _Feeds feeds) : super(requestFeedWatch: feeds.watch);
  final String uid;
  final auth = StreamController<String?>.broadcast();
  @override
  String get currentUserId => uid;
  @override
  Stream<String?> get catalogueIdentityChanges => auth.stream;
  @override
  Future<Set<String>> getUserAppliedSubRequestIdsAsync(String userId) async =>
      {};
  @override
  Future<bool> isBandLeaderOrAdminAsync(String bandId, String userId) async =>
      uid == 'creator';
  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async => {
    'band': 'Lidingö',
    'other': 'Another band',
  };
  @override
  Future<String?> getUserBandRoleAsync(String bandId, String userId) async =>
      uid == 'creator' ? 'Leader' : 'Member';
  @override
  Stream<List<BandEvent>> subscribeToBandEvents(String bandId) =>
      Stream.value([]);
}

class _State extends AppState {
  _State(this.service);
  final _Service service;
  String skill = 'Guitar';
  void changeSkill(String value) {
    skill = value;
    notifyListeners();
  }

  @override
  FirebaseService get firebaseService => service;
  @override
  String get currentUserId => service.uid;
  @override
  String get activeBandId => 'band';
  @override
  UserProfile get currentUserProfile =>
      UserProfile(userId: service.uid, instruments: [skill]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Firebase.initializeApp();
  });
  const pub = 'publicSubRequests';
  const recipient = 'userSubRequestFeed/musician';
  const own = 'creatorSubRequestFeed/creator';
  const row = {
    'eventId': 'freelance_event',
    'creatorUserId': 'creator',
    'bandId': 'band',
    'requestType': 'Substitute',
    'voicePart': 'Electric Guitar',
    'date': '2027-01-03',
    'eventTitle': 'Sunday gig',
    'location': 'Banérgatan 2, Stockholm',
    'status': 'published',
    'showOnMapView': true,
    'endTime': '22:00',
  };

  test('Stockholm pins wait for the full initial feed before replacing visible requests', () async {
    final feeds = _Feeds();
    final service = _Service('creator', feeds);
    final batches = <List<String?>>[];
    final subscription = service.getSubRequestFeedStream().listen(
      (items) => batches.add(items.map((item) => item.id).toList()),
    );
    addTearDown(subscription.cancel);
    feeds.write(pub, {});
    feeds.write('userSubRequestFeed/creator', {});
    await Future<void>.delayed(Duration.zero);
    expect(batches, isEmpty);
    final active = {...row, 'date': '2099-12-30'};
    final second = {...active, 'location': 'Narvavägen 22, Stockholm'};
    feeds.write(own, {'first': active, 'second': second});
    await Future<void>.delayed(Duration.zero);
    expect(batches.single, ['first', 'second']);
    feeds.write(pub, {'second': second});
    await Future<void>.delayed(Duration.zero);
    expect(batches.last, unorderedEquals(['first', 'second']));
    feeds.write(own, {});
    await Future<void>.delayed(Duration.zero);
    expect(batches.last, ['second']);
    feeds.write(pub, {});
    await Future<void>.delayed(Duration.zero);
    expect(batches.last, isEmpty);
  });

  testWidgets(
    'Find Gigs updates without reopening, respects skills, feed removals and session loss',
    (tester) async {
      final feeds = _Feeds();
      final state = _State(_Service('musician', feeds));
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            home: FindGigsScreen(clock: () => DateTime(2026, 12, 31)),
          ),
        ),
      );
      expect(feeds.streams.keys, unorderedEquals([pub, recipient]));
      feeds.write(pub, {});
      feeds.write(recipient, {});
      await pumpUiTransitions(tester);
      expect(find.text('No gigs in this list.'), findsOneWidget);
      feeds.write(pub, {
        'one': row,
        'self': {...row, 'creatorUserId': 'musician', 'eventTitle': 'Mine'},
      });
      feeds.write(recipient, {'one': row});
      await pumpUiTransitions(tester);
      expect(find.text('Sunday gig'), findsOneWidget);
      expect(find.text('Mine'), findsNothing);
      state.changeSkill('Drums');
      await pumpUiTransitions(tester);
      expect(find.text('Sunday gig'), findsNothing);
      state.changeSkill('Guitar');
      await pumpUiTransitions(tester);
      expect(find.text('Sunday gig'), findsOneWidget);
      feeds.write(pub, {});
      feeds.write(recipient, {
        'two': {
          ...row,
          'eventTitle': 'Lidingö gig',
          'searchSource': 'favorites',
          'showOnMapView': false,
          'status': 'open',
        },
      });
      await pumpUiTransitions(tester);
      expect(find.text('Sunday gig'), findsNothing);
      expect(find.text('Lidingö gig'), findsOneWidget);
      state.service.auth.add('new-account');
      await pumpUiTransitions(tester);
      expect(find.text('Lidingö gig'), findsNothing);
      expect(find.text('Could not load gigs. Try again'), findsOneWidget);
      expect(feeds.streams.values.any((s) => s.hasListener), isFalse);
    },
  );

  testWidgets(
    'List-only and mapped positions remain separate through midnight and expire on time',
    (tester) async {
      final feeds = _Feeds();
      final state = _State(_Service('musician', feeds));
      var now = DateTime(2027, 1, 4, 1, 59, 55);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(home: FindGigsScreen(clock: () => now)),
        ),
      );
      feeds.write(recipient, {});
      feeds.write(pub, {
        'night': {
          ...row,
          'startTime': '23:00',
          'endTime': '02:00',
          'showOnMapView': false,
        },
        'next': {...row, 'eventTitle': 'Next show', 'date': '2027-01-05'},
        'closed': {
          ...row,
          'eventTitle': 'Filled show',
          'status': 'assigned',
          'date': '2027-01-06',
        },
      });
      await pumpUiTransitions(tester);
      expect(find.text('Sunday gig'), findsOneWidget);
      expect(find.text('Next show'), findsOneWidget);
      expect(find.text('Filled show'), findsNothing);
      now = DateTime(2027, 1, 4, 2);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Sunday gig'), findsNothing);
      expect(find.text('Next show'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(feeds.streams.values.any((s) => s.hasListener), isFalse);
    },
  );

  testWidgets(
    'New Events separates own standalone positions and opens the exact request, including at 320px',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final feeds = _Feeds();
      final state = _State(_Service('creator', feeds));
      SubRequest? opened;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            home: ManageEventsScreen(
              initialBandId: 'band',
              clock: () => DateTime(2026, 12, 31),
            ),
            routes: {
              '/sub-request-response-details': (context) {
                opened =
                    (ModalRoute.of(context)!.settings.arguments
                            as Map)['subRequest']
                        as SubRequest;
                return const Scaffold();
              },
            },
          ),
        ),
      );
      await pumpUiTransitions(tester);
      expect(feeds.streams.keys, [own]);
      feeds.write(own, {
        'one': row,
        'assigned': {...row, 'isSelected': true},
        'old': {...row, 'date': '2026-12-01'},
        'linked': {...row, 'eventId': 'real'},
        'other': {...row, 'requestType': 'Other'},
        'another': {...row, 'bandId': 'other'},
        'member': {...row, 'requestType': 'New Member'},
        'not-mine': {...row, 'creatorUserId': 'other'},
        'draft': {...row, 'status': 'draft'},
        'promo': {...row, 'notificationMode': 'map_pin'},
      });
      await pumpUiTransitions(tester);
      expect(find.text('My Substitute Requests'), findsOneWidget);
      expect(find.text('Sunday gig'), findsOneWidget);
      expect(find.textContaining('Banérgatan'), findsOneWidget);
      expect(find.text('RSVP'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Sunday gig'));
      await pumpUiTransitions(tester);
      expect(opened?.subRequestId, 'one');
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      feeds.write(own, {});
      await pumpUiTransitions(tester);
      expect(find.text('My Substitute Requests'), findsNothing);
      expect(find.text('No New Events'), findsOneWidget);
    },
  );
}
