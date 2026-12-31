import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/services/route_observer.dart';
import 'package:musicians_flutter/views/create_event_page.dart';
import 'package:musicians_flutter/widgets/animated_tap_detector.dart';
import 'package:musicians_flutter/widgets/custom_top_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'create_01_event_session_test.dart'
    show
        MockAppStateForCreate01Test,
        MockCreate01FirebaseService,
        createTestWrapper;
import 'support/bounded_ui_pump.dart';

class _DelayedSave extends MockCreate01FirebaseService {
  final resume = Completer<void>();

  @override
  Future<String> saveBandEventAsync(
    String bandId,
    BandEvent event, {
    bool createEventChat = false,
  }) async {
    await resume.future;
    return super.saveBandEventAsync(
      bandId,
      event,
      createEventChat: createEventChat,
    );
  }
}

class _PublishingState extends MockAppStateForCreate01Test {
  @override
  final _DelayedSave mockFirebase = _DelayedSave();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Firebase.initializeApp();
  });

  final title = find.widgetWithText(TextFormField, 'Main Event Name');
  final venue = find.widgetWithText(TextFormField, 'Venue (optional)');
  final arrow = find.byIcon(Icons.arrow_back_ios_new_rounded);
  final page = find.byType(CreateEventPage);
  const previous = 'Event list';

  Future<MockAppStateForCreate01Test> open(
    WidgetTester tester, {
    BandEvent? event,
    MockAppStateForCreate01Test? appState,
  }) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = appState ?? MockAppStateForCreate01Test();
    await tester.pumpWidget(
      createTestWrapper(appState: state, child: const Text(previous)),
    );
    final navigator = Navigator.of(tester.element(find.text(previous)));
    unawaited(
      navigator.push(
        MaterialPageRoute<bool>(
          builder: (_) =>
              CreateEventPage(bandId: 'band_1', existingEvent: event),
        ),
      ),
    );
    await pumpUiTransitions(tester);
    expect(page, findsOneWidget);
    return state;
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await pumpUiTransitions(tester);
  }

  Future<void> systemBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await pumpUiTransitions(tester);
  }

  Future<MockAppStateForCreate01Test> secondPart(WidgetTester tester) async {
    final state = await open(tester);
    await tester.enterText(title, 'Two nights');
    await tester.enterText(venue, 'Hall A');
    await pumpUiTransitions(tester);
    await tap(tester, find.text('Add Another Event Part'));
    return state;
  }

  testWidgets(
    'Back arrow protects a title alone and system Back can discard explicitly',
    (tester) async {
      final state = await open(tester);
      await tester.enterText(title, 'Unpublished tour');
      await tap(tester, arrow);
      expect(find.text('Keep editing'), findsOneWidget);
      await systemBack(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        tester.widget<TextFormField>(title).controller!.text,
        'Unpublished tour',
      );
      await systemBack(tester);
      await tap(tester, find.text('Keep editing'));
      expect(find.text('Unpublished tour'), findsOneWidget);
      await systemBack(tester);
      await tap(tester, find.text('Discard'));
      expect(find.text(previous), findsOneWidget);
      expect(state.mockFirebase.saveBandEventCalls, 0);
    },
  );

  testWidgets(
    'Back from a blank next part returns to the schedule without adding a date',
    (tester) async {
      final state = await secondPart(tester);
      await systemBack(tester);
      expect(find.text('EVENT SETTINGS'), findsNothing);
      expect(find.text(finalDetailsLabel), findsOneWidget);
      expect(find.text('1 Event'), findsOneWidget);
      expect(find.text('Two nights'), findsOneWidget);
      expect(state.mockFirebase.saveBandEventCalls, 0);
      await openBandEventFinalDetails(tester);
      await tap(tester, find.text('Publish Event'));
      expect(
        state.mockFirebase.savedBandEvents.single.rehearsals.single.venue,
        'Hall A',
      );
      expect(find.text(previous), findsOneWidget);
    },
  );

  testWidgets(
    'Back keeps edits to an earlier part and resumes the pending part before publishing',
    (tester) async {
      final state = await secondPart(tester);
      await tester.enterText(venue, 'Hall B');
      await tester.enterText(
        find.byKey(const ValueKey('partDescription')),
        'Second night',
      );
      await pumpUiTransitions(tester);
      await tap(tester, find.byTooltip('Edit event part'));
      await tester.enterText(venue, 'Revised A');
      await tap(tester, arrow);
      expect(tester.widget<TextFormField>(venue).controller!.text, 'Hall B');
      await systemBack(tester);
      expect(find.text('2 Events'), findsOneWidget);
      expect(find.text('EVENT SETTINGS'), findsNothing);
      expect(find.text(finalDetailsLabel), findsOneWidget);
      await tap(tester, arrow);
      await tap(tester, find.text('Keep editing'));
      expect(state.mockFirebase.saveBandEventCalls, 0);
      await openBandEventFinalDetails(tester);
      await tap(tester, find.text('Publish Event'));
      final event = state.mockFirebase.savedBandEvents.single;
      expect(event.title, 'Two nights');
      expect(event.rehearsals.map((r) => r.venue), ['Revised A', 'Hall B']);
      expect(event.rehearsals.last.description, 'Second night');
      expect(find.text(previous), findsOneWidget);
    },
  );

  testWidgets(
    'Backspace edits text normally and returns one step outside text inputs',
    (tester) async {
      final state = await secondPart(tester);
      await tester.enterText(venue, 'Hall BX');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await pumpUiTransitions(tester);
      expect(tester.widget<TextFormField>(venue).controller!.text, 'Hall B');
      expect(find.byType(AlertDialog), findsNothing);
      final backFocus = Focus.of(tester.element(find.byType(CustomTopBar)));
      backFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await pumpUiTransitions(tester);
      expect(find.text('2 Events'), findsOneWidget);
      expect(find.text('EVENT SETTINGS'), findsNothing);
      expect(find.text(finalDetailsLabel), findsOneWidget);
      expect(state.mockFirebase.saveBandEventCalls, 0);
    },
  );

  testWidgets('Home asks for confirmation even with a pending part', (
    tester,
  ) async {
    final state = await secondPart(tester);
    await tester.enterText(venue, 'Do not lose this');
    final home = find
        .descendant(
          of: find.byType(CustomTopBar),
          matching: find.byType(AnimatedTapDetector),
        )
        .at(2);
    await tap(tester, home);
    await tap(tester, find.text('Keep editing'));
    expect(
      tester.widget<TextFormField>(venue).controller!.text,
      'Do not lose this',
    );
    await tap(tester, home);
    await tap(tester, find.text('Discard'));
    expect(find.text(previous), findsOneWidget);
    expect(state.mockFirebase.saveBandEventCalls, 0);
  });

  BandEvent saved() => BandEvent.fromJson({
    'title': 'Saved tour',
    'startDateTime': '2032-01-03T19:00:00',
    'endDateTime': '2032-01-03T21:00:00',
    'rehearsals': [
      {
        'id': 'first',
        'date': '2032-01-03',
        'startTime': '19:00',
        'endTime': '21:00',
        'venue': 'Original',
      },
    ],
  }, 'existing');

  testWidgets(
    'Back from an unchanged scheduled part preserves the original and exits cleanly',
    (tester) async {
      await open(tester, event: saved());
      await tap(tester, find.byTooltip('Edit event part'));
      await systemBack(tester);
      expect(find.byTooltip('Edit event part'), findsOneWidget);
      await tap(tester, arrow);
      expect(find.text(previous), findsOneWidget);
    },
  );

  testWidgets('Back keeps an edited date local until explicitly published', (
    tester,
  ) async {
    final original = saved();
    final state = await open(tester, event: original);
    await tap(tester, find.byTooltip('Edit event part'));
    await tester.enterText(venue, 'Revised');
    await systemBack(tester);
    await systemBack(tester);
    await tap(tester, find.text('Keep editing'));
    expect(state.mockFirebase.saveBandEventCalls, 0);
    expect(original.rehearsals.single.venue, 'Original');
    await tap(tester, find.text('Publish Event'));
    final part = state.mockFirebase.savedBandEvents.single.rehearsals.single;
    expect(part.venue, 'Revised');
    expect(part.id, 'first');
    expect(find.text(previous), findsOneWidget);
  });

  testWidgets('A payment change alone is protected until reverted', (
    tester,
  ) async {
    await open(tester, event: saved());
    await tap(tester, find.text('Payment (optional)'));
    final amount = find.widgetWithText(TextField, 'Amount (SEK)');
    await tester.enterText(amount, '1200');
    await tester.pump();
    await systemBack(tester);
    await tap(tester, find.text('Keep editing'));
    expect(find.text('1200'), findsOneWidget);
    await tester.enterText(amount, '');
    await tester.pump();
    await systemBack(tester);
    expect(find.text(previous), findsOneWidget);
  });

  testWidgets('Back cannot interrupt publishing or pop the previous page', (
    tester,
  ) async {
    final beforePublish = appRouteObserver.publicationRevision;
    final state = _PublishingState();
    await open(tester, appState: state);
    await tester.enterText(title, 'Waiting for server');
    await tester.enterText(venue, 'Hall A');
    await pumpUiTransitions(tester);
    await openBandEventFinalDetails(tester);
    await tap(tester, find.text('Publish Event'));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await systemBack(tester);
    await tap(tester, arrow);
    expect(page, findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(appRouteObserver.publicationRevision, beforePublish);
    state.mockFirebase.resume.complete();
    await pumpUiTransitions(tester);
    expect(state.mockFirebase.saveBandEventCalls, 1);
    expect(appRouteObserver.publicationRevision, beforePublish + 1);
    expect(find.text(previous), findsOneWidget);
  });

  testWidgets('Final details is a local step without a venue and Back keeps the schedule and chat choice', (tester) async {
    final state = await open(tester);
    expect(find.text(finalDetailsLabel), findsOneWidget);
    expect(find.text('Publish Event'), findsNothing);
    await tester.enterText(title, 'Two concerts');
    await tester.enterText(find.widgetWithText(TextFormField, 'Name of Event 1 (Optional)'), 'Opening set');
    await pumpUiTransitions(tester);
    await openBandEventFinalDetails(tester);
    expect(find.text('Two concerts'), findsOneWidget);
    expect(find.text('Add Another Event Part'), findsNothing);
    expect(state.mockFirebase.saveBandEventCalls, 0);
    expect(state.mockFirebase.eventRoomEventIds, isEmpty);
    await tap(tester, find.byType(Switch).last);
    await systemBack(tester);
    expect(find.text('Opening set'), findsOneWidget);
    expect(find.text('Publish Event'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('Add Another Event Part'));
    await tester.enterText(venue, 'Hall B');
    await pumpUiTransitions(tester);
    await openBandEventFinalDetails(tester);
    expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
    await tap(tester, arrow);
    expect(find.text('2 Events'), findsOneWidget);
    await openBandEventFinalDetails(tester);
    expect(state.mockFirebase.saveBandEventCalls, 0);
    await tap(tester, find.text('Publish Event'));
    expect(state.mockFirebase.eventRoomEventIds, isEmpty);
    final parts = state.mockFirebase.savedBandEvents.single.rehearsals;
    expect(parts, hasLength(2));
    expect(parts.first.title, 'Opening set');
    expect(parts.last.venue, 'Hall B');
    expect(find.text(previous), findsOneWidget);
  });

  testWidgets('A pristine event exits without prompting', (tester) async {
    await open(tester);
    await systemBack(tester);
    expect(find.text(previous), findsOneWidget);
  });
}
