// ignore_for_file: depend_on_referenced_packages, implementation_imports
import 'dart:async';

import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_database_platform_interface/src/pigeon/messages.pigeon.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:musicians_flutter/models/app_notification.dart';
import 'package:musicians_flutter/models/message.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/utils/conversation_thread_metadata.dart';
import 'package:musicians_flutter/views/chat_detail_screen.dart';
import 'package:musicians_flutter/views/inbox_screen.dart';
import 'package:musicians_flutter/widgets/open_event_address_button.dart';

import 'support/bounded_ui_pump.dart';

const leader = 'synthetic-leader';
const applicant = 'synthetic-applicant';
const outsider = 'synthetic-outsider';
const first = 'synthetic-agreement-band';
const second = 'synthetic-active-band';
const firstName = 'North Jazz Collective';
const secondName = 'South Soul Ensemble';
const leaderName = 'Alicia Bandleader';
const applicantName = 'Bertil Applicant';
const conversationId = 'synthetic-agreement-a';
const messageText = 'Synthetic rehearsal instructions for the North band.';
const staleName = 'Stale Indexed Participant';
const savedAddress = 'Strandvägen 12, Östermalm, Stockholm County, Sweden';
const savedVenue = 'Main Stage';
const savedDescription = 'Use the side entrance after soundcheck.';

class _AgreementService extends FirebaseService {
  _AgreementService(this.database);

  final _AgreementDatabase database;
  String get uid => database.uid;
  final opened = <String>[];
  final streams = <String>[];
  final _pendingLoads = <Completer<List<Map<String, dynamic>>>>[];
  Object? detailReadError;

  @override
  Future<List<Map<String, dynamic>>> getActiveConversationsAsync() {
    final load = Completer<List<Map<String, dynamic>>>();
    _pendingLoads.add(load);
    return load.future;
  }

  Future<void> finishListRead() async {
    // Run the real service through the fake database channel outside the
    // widget binding's fake clock, then release the UI's in-flight read.
    _pendingLoads
        .removeAt(0)
        .complete(await super.getActiveConversationsAsync());
  }

  @override
  Stream<Map<String, dynamic>?> subscribeToConversationMetadata(String id) {
    streams.add('conversations/$id');
    if (id != conversationId || uid == outsider) {
      return Stream.error(const PrivateDataAccessException());
    }
    final error = detailReadError;
    if (error != null) return Stream.error(error);
    return Stream.value({
      'participants': [leader, applicant],
      'agreement': conversationAgreement(database.record),
    });
  }

  @override
  Stream<List<Message>> subscribeToMessages(String id) {
    streams.add('conversations/$id/messages');
    if (id != conversationId || uid == outsider) {
      return Stream.error(const PrivateDataAccessException());
    }
    final messages = database.record['messages'] as Map;
    return Stream.value([
      for (final entry in messages.entries)
        Message.fromJson(
          entry.value as Map,
          entry.key as String,
          currentUserId: uid,
        ),
    ]);
  }

  @override
  String get currentUserId => uid;

  @override
  bool get isLoggedIn => true;

  @override
  Stream<String?> get catalogueIdentityChanges => Stream.value(uid);

  @override
  Stream<bool> subscribeToUnreadNotifications() => const Stream.empty();

  @override
  Stream<List<AppNotification>> subscribeToUserNotifications([
    String? userId,
  ]) => const Stream.empty();

  @override
  Future<void> listenForNativeNotifications() async {}

  @override
  Future<void> initializePushNotifications() async {}

  @override
  Future<Map<String, int>> getButtonClicksAsync(String userId) async => {};

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async => {
    if (uid != outsider) first: firstName,
    second: secondName,
  };

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async =>
      UserProfile(
        userId: userId ?? uid,
        displayName: switch (userId ?? uid) {
          leader => leaderName,
          applicant => applicantName,
          'direct-peer' => 'Ordinary correspondent',
          _ => 'Unaffiliated participant',
        },
      );

  @override
  Future<void> markConversationAsRead(String id) async {
    opened.add(id);
  }
}

class _AgreementDatabase {
  _AgreementDatabase(
    WidgetTester tester,
    this.uid, {
    this.agreementSnapshot = completeAgreement,
  }) {
    const host =
        'dev.flutter.pigeon.firebase_database_platform_interface.FirebaseDatabaseHostApi';
    const codec = FirebaseDatabaseHostApi.pigeonChannelCodec;
    const readChannel = BasicMessageChannel<Object?>('$host.queryGet', codec);
    final messenger = tester.binding.defaultBinaryMessenger;

    messenger.setMockDecodedMessageHandler<Object?>(readChannel, (
      message,
    ) async {
      final request = (message as List)[1] as QueryRequest;
      final path = request.path;
      reads.add(path);
      if (path == 'userConversations/$uid') {
        return [
          {'snapshot': snapshot(path, _index())},
        ];
      }
      if (path == 'conversations/$conversationId') {
        if (readError case final String code) {
          return [
            code,
            'Synthetic read failure',
            {'code': code},
          ];
        }
        if (uid != outsider) {
          return [
            {'snapshot': snapshot(path, record)},
          ];
        }
      }
      return [
        'permission-denied',
        'Synthetic fixture denied the read',
        {'code': 'permission-denied'},
      ];
    });
    addTearDown(() {
      messenger.setMockDecodedMessageHandler<Object?>(readChannel, null);
    });
  }

  final String uid;
  final Map<String, Object?> agreementSnapshot;
  String? readError;
  final reads = <String>[];

  static Map<String, Object?> snapshot(String path, Object? value) => {
    'key': path.split('/').last,
    'value': value,
  };

  static const completeAgreement = {
    'bandId': first,
    'BandName': firstName,
    'choirLeaderId': leader,
    'vocalistId': applicant,
    'choirLeaderName': leaderName,
    'vocalistName': applicantName,
    'requestType': ' ',
    'RequestType': 'Substitute',
    'eventType': 'null',
    'EventType': 'Concert',
    'VoicePart': ' ',
    'role': 'Tenor Sax',
    'subRequestId': 'synthetic-request-a',
    'Date': ' ',
    'date': '2027-06-20',
    'StartTime': '18:30',
    'EndTime': '21:15',
    'Location': ' ',
    'location': savedAddress,
    'venue': savedVenue,
    'description': ' ',
    'Description': savedDescription,
    'PayAmount': 1500,
    'Currency': 'SEK',
    'PayDetails': 'Bank transfer after the show',
  };

  late final record = <String, Object?>{
    'conversationType': 'agreement',
    'participants': {leader: true, applicant: true},
    'Agreement': agreementSnapshot,
    'agreement': {...completeAgreement, 'BandName': 'Stale lowercase alias'},
    'messages': {
      'm1': {
        'SenderId': leader,
        'SenderName': leaderName,
        'Text': messageText,
        'Timestamp': '2026-11-30T10:30:00Z',
      },
    },
  };

  Map<String, Object?> _index() {
    return {
      'synthetic-direct': {
        'conversationType': 'direct',
        'otherUserId': 'direct-peer',
        'lastMessageText': 'Ordinary message preview',
      },
      conversationId: {
        'conversationType': 'agreement',
        'otherUserId': 'wrong-index-user',
        'otherUserName': staleName,
        'agreement': {
          ...completeAgreement,
          'BandName': secondName,
          'choirLeaderName': staleName,
          'vocalistName': staleName,
          'RequestType': 'Stale indexed request type',
          'EventType': 'Stale indexed event type',
          'Location': 'Stale indexed address',
          'Description': 'Stale indexed description',
        },
        'bandId': second,
        'bandName': secondName,
        'lastMessageText': 'Stale private preview',
      },
    };
  }
}

Widget fixtureApp(AppState state) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    home: InboxScreen(clock: () => DateTime(2027, 6, 20, 19)),
    onGenerateRoute: (settings) {
      expect(settings.name, '/chat-detail');
      final args = settings.arguments as Map<String, dynamic>;
      return MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => ChatDetailScreen(
          conversationId: args['conversationId'] as String,
          receiverId: args['receiverId'] as String,
          receiverName: args['receiverName'] as String,
          expectAgreement: args['expectAgreement'] == true,
        ),
      );
    },
  ),
);

Future<AppState> _showInbox(
  WidgetTester tester,
  _AgreementService service, {
  Size size = const Size(880, 1260),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = AppState(firebaseService: service);
  addTearDown(state.dispose);
  final memberships = await state.refreshBandMemberships();
  expect(
    memberships.keys,
    unorderedEquals([if (service.uid != outsider) first, second]),
  );
  state.selectBand(second, secondName);
  expect(state.activeBandId, second);
  await tester.pumpWidget(fixtureApp(state));
  await tester.runAsync(service.finishListRead);
  await pumpUiTransitions(tester);
  expect(state.activeBandId, second);
  expect(find.text('View Agreement'), findsNothing);
  expect(find.text('Ordinary correspondent'), findsOneWidget);
  expect(find.text('Ordinary message preview'), findsOneWidget);
  await tester.tap(find.text('Agreements'));
  await pumpUiTransitions(tester);
  return state;
}

Future<void> _openDetails(
  WidgetTester tester,
  _AgreementService service,
  String counterpartId,
) async {
  expect(find.text('View Agreement'), findsOneWidget);
  await tester.tap(find.text('View Agreement'));
  await pumpUiTransitions(tester);
  final detail = tester.widget<ChatDetailScreen>(find.byType(ChatDetailScreen));
  expect(detail.conversationId, conversationId);
  expect(detail.expectAgreement, isTrue);
  expect(detail.receiverId, counterpartId);
  expect(service.opened, isNotEmpty);
  expect(service.opened.toSet(), {conversationId});
  expect(service.streams, contains('conversations/$conversationId'));
  expect(service.streams, contains('conversations/$conversationId/messages'));
  expect(find.text('CONFIRMED AGREEMENT'), findsOneWidget);
  expect(find.text(messageText), findsOneWidget);
  final show = find.text('Show Details');
  if (show.evaluate().isNotEmpty) {
    await tester.tap(show);
    await pumpUiTransitions(tester);
  }
  expect(find.text('Hide Details'), findsOneWidget);
  expect(
    find.textContaining('Band / Project:', findRichText: true),
    findsWidgets,
  );
  expect(find.textContaining(firstName, findRichText: true), findsWidgets);
  expect(find.text(secondName), findsNothing);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async {
    await Firebase.initializeApp();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  for (final (uid, counterpartId, counterpartName) in [
    (leader, applicant, applicantName),
    (applicant, leader, leaderName),
  ]) {
    testWidgets('$uid can reopen the same past agreement from the verified date',
        (tester) async {
      final database = _AgreementDatabase(tester, uid, agreementSnapshot: {
        ..._AgreementDatabase.completeAgreement,
        'date': '2027-06-19',
      });
      final service = _AgreementService(database);
      await _showInbox(tester, service);
      expect(find.text('No active gig agreements.'), findsOneWidget);
      expect(find.text('View Agreement'), findsNothing);
      await tester.tap(find.text('Past Agreements'));
      await pumpUiTransitions(tester);
      expect(find.text(firstName), findsOneWidget);
      expect(find.text(counterpartName), findsOneWidget);
      expect(find.text(staleName), findsNothing);
      expect(database.reads, [
        'userConversations/$uid',
        'conversations/$conversationId',
      ]);
      await _openDetails(tester, service, counterpartId);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      '$uid sees canonical band and counterpart in both views with another band selected',
      (tester) async {
        final transport = _AgreementDatabase(tester, uid);
        final service = _AgreementService(transport);
        final state = await _showInbox(
          tester,
          service,
          size: const Size(320, 1260),
        );
        expect(find.text(firstName), findsOneWidget);
        expect(find.text(counterpartName), findsOneWidget);
        expect(find.text(secondName), findsNothing);
        expect(find.text(staleName), findsNothing);
        expect(find.text('Ordinary correspondent'), findsNothing);
        expect(find.text('Substitute · Tenor Sax'), findsOneWidget);
        expect(find.text('Concert · Payment: 1,500 SEK'), findsOneWidget);
        expect(find.textContaining('18.30–21.15'), findsOneWidget);
        final address = find.text('$savedVenue · $savedAddress');
        expect(address, findsOneWidget);
        final addressParagraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: address, matching: find.byType(RichText)),
        );
        expect(addressParagraph.didExceedMaxLines, isFalse);
        expect(transport.reads, [
          'userConversations/$uid',
          'conversations/$conversationId',
        ]);
        await tester.tap(find.text('Messages').last);
        await pumpUiTransitions(tester);
        expect(find.text('Ordinary correspondent'), findsOneWidget);
        await tester.tap(find.text('Agreements'));
        await pumpUiTransitions(tester);
        expect(transport.reads, [
          'userConversations/$uid',
          'conversations/$conversationId',
        ]);
        await _openDetails(tester, service, counterpartId);
        for (final value in [
          'Request Type:  Substitute',
          'Event Type:  Concert',
          'Role / Instrument:  Tenor Sax',
          'Date & Time:  Sun, Jun 20 · 18.30–21.15',
          'Venue:  $savedVenue',
          'Address:  $savedAddress',
          'Request Description / Details:  $savedDescription',
          'Payment:  1,500 SEK',
          'Payment Details:  Bank transfer after the show',
        ]) {
          expect(find.text(value, findRichText: true), findsOneWidget);
        }
        final venueRow = find.text('Venue:  $savedVenue', findRichText: true);
        final addressRow = find.text('Address:  $savedAddress', findRichText: true);
        expect(tester.getTopLeft(venueRow).dy, lessThan(tester.getTopLeft(addressRow).dy));
        expect(find.text('Open in Google Maps'), findsOneWidget);
        expect(tester.widget<OpenEventAddressButton>(
          find.byType(OpenEventAddressButton),
        ).address, savedAddress);
        expect(find.textContaining('Stale indexed'), findsNothing);
        final identity = find
            .ancestor(of: find.text('AGREEMENT'), matching: find.byType(Column))
            .first;
        expect(
          find.descendant(of: identity, matching: find.text(counterpartName)),
          findsOneWidget,
        );
        expect(state.activeBandId, second);
        final readMarks = service.opened.length;
        await tester.tap(find.text('Hide Details'));
        await pumpUiTransitions(tester);
        await tester.tap(find.text('Show Details'));
        await pumpUiTransitions(tester);
        expect(service.streams, [
          'conversations/$conversationId',
          'conversations/$conversationId/messages',
        ]);
        expect(service.opened, hasLength(readMarks));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  testWidgets('The substitute sees the selected performance in both Agreement views', (tester) async {
    final transport = _AgreementDatabase(tester, applicant, agreementSnapshot: {
      ..._AgreementDatabase.completeAgreement,
      'scheduleItemId': 'second_show',
      'eventTitle': 'Evening concert',
      'payAmountMinor': 150050,
    });
    final service = _AgreementService(transport);
    await _showInbox(tester, service);
    expect(find.text('Evening concert'), findsOneWidget);
    expect(find.textContaining('18.30–21.15'), findsOneWidget);
    expect(find.text('Venue / Address: $savedVenue · $savedAddress'), findsOneWidget);
    expect(find.text('Concert · Payment: 1,500.5 SEK'), findsOneWidget);

    await _openDetails(tester, service, leader);
    expect(find.text('Event Name:  Evening concert', findRichText: true), findsOneWidget);
    expect(find.text('Venue / Address:  $savedVenue · $savedAddress', findRichText: true), findsOneWidget);
    expect(find.text('Payment:  1,500.5 SEK', findRichText: true), findsOneWidget);
    expect(tester.widget<OpenEventAddressButton>(
      find.byType(OpenEventAddressButton),
    ).address, savedAddress);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('An incomplete legacy agreement shows only its saved details', (
    tester,
  ) async {
    final database = _AgreementDatabase(
      tester,
      leader,
      agreementSnapshot: const {
        'BandName': firstName,
        'ChoirLeaderId': leader,
        'VocalistId': applicant,
        'vocalistName': applicantName,
        'VoicePart': 'Guitar',
        'Date': 'null',
        'StartTime': '19:30',
        'Location': 'null',
        'Description': ' ',
        'AdditionalTerms': 'Substitute staffing assignment.',
      },
    );
    final service = _AgreementService(database);
    await _showInbox(tester, service);
    expect(find.text('Guitar'), findsOneWidget);
    expect(find.text('19.30'), findsOneWidget);
    expect(find.textContaining('Stale indexed'), findsNothing);
    expect(find.text(savedAddress), findsNothing);
    expect(find.text('Substitute · Tenor Sax'), findsNothing);

    await _openDetails(tester, service, applicant);
    expect(
      find.text('Role / Instrument:  Guitar', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.text('Date & Time:  19.30', findRichText: true),
      findsOneWidget,
    );
    for (final label in [
      'Request Type:',
      'Event Type:',
      'Location / Venue:',
      'Description / Details:',
      'Payment Details:',
      'Stale indexed',
    ]) {
      expect(find.textContaining(label, findRichText: true), findsNothing);
    }
    expect(database.reads, [
      'userConversations/$leader',
      'conversations/$conversationId',
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Denied agreement read hides all stale data', (tester) async {
    final database = _AgreementDatabase(tester, outsider);
    final service = _AgreementService(database);
    await _showInbox(tester, service);
    expect(database.reads, [
      'userConversations/$outsider',
      'conversations/$conversationId',
    ]);
    expect(find.text('No active gig agreements.'), findsOneWidget);
    expect(find.text('View Agreement'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    await tester.tap(find.text('Past Agreements'));
    await pumpUiTransitions(tester);
    expect(find.text('No past agreements.'), findsOneWidget);
    expect(find.text('View Agreement'), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.text(staleName), findsNothing);
    expect(find.text(secondName), findsNothing);
    expect(find.text('Stale private preview'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Temporary agreement read failure displays a retry and no stale details',
    (tester) async {
      final database = _AgreementDatabase(tester, leader)
        ..readError = 'unavailable';
      final service = _AgreementService(database);
      await _showInbox(tester, service);
      expect(find.text('Agreement temporarily unavailable.'), findsOneWidget);
      expect(find.text('No active gig agreements.'), findsNothing);
      expect(find.text('View Agreement'), findsNothing);
      expect(find.text(staleName), findsNothing);
      expect(find.text(secondName), findsNothing);

      await tester.tap(find.text('Past Agreements'));
      await pumpUiTransitions(tester);
      expect(find.text('Agreement temporarily unavailable.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text(staleName), findsNothing);
      await tester.tap(find.text('Active Agreements'));
      await pumpUiTransitions(tester);
      database.readError = null;
      await tester.tap(find.text('Retry'));
      await tester.runAsync(service.finishListRead);
      await pumpUiTransitions(tester);
      expect(find.text('Agreement temporarily unavailable.'), findsNothing);
      expect(find.text(firstName), findsOneWidget);
      expect(find.text(applicantName), findsOneWidget);
      expect(database.reads, [
        'userConversations/$leader',
        'conversations/$conversationId',
        'userConversations/$leader',
        'conversations/$conversationId',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'View Agreement distinguishes revoked access from temporary failure',
    (tester) async {
      final service = _AgreementService(_AgreementDatabase(tester, leader))
        ..detailReadError = FirebaseException(
          plugin: 'database',
          code: 'unavailable',
        );
      await _showInbox(tester, service);
      await tester.tap(find.text('View Agreement'));
      await pumpUiTransitions(tester);
      final retry = find.text('Agreement temporarily unavailable. Retry');
      expect(retry, findsOneWidget);
      expect(find.text(firstName), findsNothing);
      expect(find.text(applicantName), findsNothing);
      expect(find.text(messageText), findsNothing);

      service.detailReadError = const PrivateDataAccessException();
      await tester.tap(retry);
      await pumpUiTransitions(tester);
      expect(find.text('Agreement unavailable.'), findsOneWidget);
      expect(retry, findsNothing);
      expect(find.text('CONFIRMED AGREEMENT'), findsNothing);
      expect(service.streams, [
        'conversations/$conversationId',
        'conversations/$conversationId',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
