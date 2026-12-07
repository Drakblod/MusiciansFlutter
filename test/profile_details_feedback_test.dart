import 'support/bounded_ui_pump.dart';
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/musician_profile_screen.dart';
import 'package:musicians_flutter/views/profile_tab_screen.dart';

class MockFirebaseServiceForProfile extends FirebaseService {
  @override
  Future<bool> isFavoriteAsync(String targetUserId) async => false;

  @override
  Future<List<String>> getFavoriteUserIdsAsync() async => [];

  @override
  Future<List<UserProfile>> getAllUsersAsync() async => [];
}

class MockAppStateForProfile extends AppState {
  final MockFirebaseServiceForProfile _mockService = MockFirebaseServiceForProfile();
  UserProfile? _user;

  MockAppStateForProfile({UserProfile? user}) {
    _user = user;
  }

  void setUser(UserProfile? user) {
    _user = user;
    notifyListeners();
  }

  @override
  FirebaseService get firebaseService => _mockService;

  @override
  UserProfile? get currentUserProfile => _user;

  @override
  String? get currentUserId => _user?.userId;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  for (final own in [true, false]) {
    testWidgets('Genre preview expands and collapses on a narrow ${own ? 'own' : 'public'} profile', (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const long = 'Very long acoustic progressive improvised chamber and orchestral folk jazz';
      final musician = UserProfile(userId: 'genre-member', displayName: 'Genre member',
        genres: [long, 'Jazz', 'Soul', 'Bebop', 'Electronic']);
      final state = MockAppStateForProfile(user: musician);
      addTearDown(state.dispose);
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(home: own
            ? const ProfileTabScreen()
            : MusicianProfileScreen(musician: musician)),
      ));
      await pumpUiTransitions(tester);
      expect(find.text('Electronic'), findsNothing);
      await tester.ensureVisible(find.text('Show all (5)'));
      await tester.tap(find.text('Show all (5)'));
      await pumpUiTransitions(tester);
      expect(find.text('Electronic'), findsOneWidget);
      expect(tester.widget<Text>(find.text(long)).maxLines, isNull);
      await tester.ensureVisible(find.text('Show less'));
      await tester.tap(find.text('Show less'));
      await pumpUiTransitions(tester);
      expect(find.text('Electronic'), findsNothing);
    });
  }

  group('PROFILES-01 — MusicianProfileScreen', () {
    testWidgets('Displays PRIMARY SKILL/TALENT (singular) and not plural variant', (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'John Doe',
        instruments: ['Guitarist', 'Singer'],
        mainInstrument: 'Guitarist',
        genres: ['Rock', 'Blues'],
        collabBio: 'Open for jazz fusion projects',
      );

      final mockAppState = MockAppStateForProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('PRIMARY SKILL/TALENT'), findsOneWidget);
      expect(find.text('PRIMARY Skills/Talents'), findsNothing);
      expect(find.text('PRIMARY SKILLS/TALENTS'), findsNothing);
      expect(find.byIcon(Icons.star_rounded), findsOneWidget);
      expect(find.widgetWithText(Row, 'Guitarist'), findsOneWidget);
    });

    testWidgets('Section order is PRIMARY SKILL/TALENT, then SECONDARY Skills/Talents, then Genres/Band Types', (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'John Doe',
        instruments: ['Guitarist', 'Singer'],
        mainInstrument: 'Guitarist',
        genres: ['Rock', 'Blues'],
      );

      final mockAppState = MockAppStateForProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Genres/Band Types section heading is unique (not duplicated)
      expect(find.text('Genres/Band Types'), findsOneWidget);
      expect(find.text('Rock'), findsWidgets);
      expect(find.text('Blues'), findsWidgets);

      final primarySkillPos = tester.getTopLeft(find.text('PRIMARY SKILL/TALENT')).dy;
      final secondarySkillsPos = tester.getTopLeft(find.text('SECONDARY Skills/Talents')).dy;
      final genresPos = tester.getTopLeft(find.text('Genres/Band Types')).dy;

      expect(primarySkillPos < secondarySkillsPos, isTrue, reason: 'PRIMARY SKILL/TALENT must be above SECONDARY Skills/Talents');
      expect(secondarySkillsPos < genresPos, isTrue, reason: 'SECONDARY Skills/Talents must be above Genres/Band Types');
    });

    testWidgets('Collaborations displays helper text and populated collabBio', (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'John Doe',
        instruments: ['Guitarist'],
        mainInstrument: 'Guitarist',
        collabBio: 'Looking for an acoustic duo partner.',
      );

      final mockAppState = MockAppStateForProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('Collaborations'), findsOneWidget);
      expect(
        find.text('Specify what types of collaborations you are open to (if any)'),
        findsOneWidget,
      );
      expect(find.text('Looking for an acoustic duo partner.'), findsOneWidget);
      expect(find.text("I'm looking for musical collaborations!"), findsNothing);
    });

    testWidgets('Collaborations displays None specified when collabBio is empty without fabricated copy', (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'John Doe',
        instruments: ['Guitarist'],
        mainInstrument: 'Guitarist',
        collabBio: null,
      );

      final mockAppState = MockAppStateForProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('Genres/Band Types'), findsOneWidget);
      expect(find.text('None specified'), findsWidgets);
      expect(find.text("I'm looking for musical collaborations!"), findsNothing);
    });

    testWidgets('All fields are still showing even if empty with None specified fallback', (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'John Doe',
        instruments: ['Guitarist'],
        mainInstrument: 'Guitarist',
        genres: [],
        collabBio: 'Looking for a band.',
      );

      final mockAppState = MockAppStateForProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('PRIMARY SKILL/TALENT'), findsOneWidget);
      expect(find.text('SECONDARY Skills/Talents'), findsNothing);
      expect(find.text('SECONDARY SKILLS'), findsNothing);
      expect(find.text('Genres/Band Types'), findsOneWidget);
      expect(find.text('Level'), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
      expect(find.text('Collaborations'), findsOneWidget);
      expect(find.text('Social Links'), findsOneWidget);
      expect(find.text('Track'), findsOneWidget);

      // Empty fields show "None specified"
      expect(find.text('None specified'), findsWidgets);
    });
  });

  group('PROFILES-01 — ProfileTabScreen', () {
    testWidgets('Displays PRIMARY SKILL/TALENT, ordered Genres, and Collaborations helper with neutral fallback', (tester) async {
      final user = UserProfile(
        userId: 'self_1',
        displayName: 'My Own Profile',
        instruments: ['Bassist', 'Keyboardist'],
        mainInstrument: 'Bassist',
        genres: ['Funk', 'Soul'],
        collabBio: '',
      );

      final mockAppState = MockAppStateForProfile(user: user);

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: const Scaffold(body: ProfileTabScreen()),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('PRIMARY SKILL/TALENT'), findsOneWidget);
      expect(find.text('PRIMARY Skills/Talents'), findsNothing);
      expect(find.text('PRIMARY SKILLS/TALENTS'), findsNothing);
      expect(find.widgetWithText(Row, 'Bassist'), findsOneWidget);

      expect(find.text('Genres/Band Types'), findsOneWidget);
      expect(find.text('Funk'), findsWidgets);
      expect(find.text('Soul'), findsWidgets);

      final primarySkillPos = tester.getTopLeft(find.text('PRIMARY SKILL/TALENT')).dy;
      final secondarySkillsPos = tester.getTopLeft(find.text('SECONDARY Skills/Talents')).dy;
      final genresPos = tester.getTopLeft(find.text('Genres/Band Types')).dy;

      expect(primarySkillPos < secondarySkillsPos, isTrue);
      expect(secondarySkillsPos < genresPos, isTrue);

      expect(find.text('Collaborations'), findsOneWidget);
      expect(
        find.text('Specify what types of collaborations you are open to (if any)'),
        findsOneWidget,
      );
      expect(find.text('None specified'), findsWidgets);
      expect(find.text("I'm looking for musical collaborations!"), findsNothing);
    });

    testWidgets('ProfileTabScreen omits empty secondary skills and retains other empty-field fallbacks', (tester) async {
      final user = UserProfile(
        userId: 'self_1',
        displayName: 'My Own Profile',
        instruments: ['Bassist'],
        mainInstrument: 'Bassist',
        genres: [],
        collabBio: 'Open to jam.',
      );

      final mockAppState = MockAppStateForProfile(user: user);

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: const Scaffold(body: ProfileTabScreen()),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      expect(find.text('PRIMARY SKILL/TALENT'), findsOneWidget);
      expect(find.text('SECONDARY Skills/Talents'), findsNothing);
      expect(find.text('SECONDARY SKILLS'), findsNothing);
      expect(find.text('Genres/Band Types'), findsOneWidget);
      expect(find.text('Level'), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
      expect(find.text('Collaborations'), findsOneWidget);
      expect(find.text('Social Links'), findsOneWidget);
      expect(find.text('Track'), findsOneWidget);
      expect(find.text('None specified'), findsWidgets);
    });

    testWidgets('MusicianProfileScreen does not duplicate genre pills inside header card', (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'Matsledare',
        instruments: ['Alto Sax', 'Flute'],
        mainInstrument: 'Alto Sax, BANDLEADER, Flute',
        genres: ['Big Band', 'Modern/Contemporary'],
        location: 'Lidingö, SWEDEN',
      );

      final mockAppState = MockAppStateForProfile();

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: mockAppState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      // Header displays the formatted subtitle
      expect(find.text('Big Band • Modern/Contemporary'), findsOneWidget);
      // Section in body displays each genre badge exactly once
      expect(find.text('Big Band'), findsOneWidget);
      expect(find.text('Modern/Contemporary'), findsOneWidget);
    });
  });
}

