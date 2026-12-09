import 'support/bounded_ui_pump.dart';
// ignore_for_file: depend_on_referenced_packages
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:provider/provider.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/musician_profile_screen.dart';
import 'package:musicians_flutter/views/profile_tab_screen.dart';
import 'package:musicians_flutter/views/edit_profile_screen.dart';
import 'package:musicians_flutter/utils/catalogue_profiles.dart';
import 'package:musicians_flutter/utils/profile_social_links.dart';

class MockUrlLauncherPlatform extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  String? lastLaunchedUrl;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    lastLaunchedUrl = url;
    return true;
  }
}

class MockFirebaseServiceForSocialLinks extends FirebaseService {
  UserProfile? saved;

  @override
  Future<void> saveUserProfileAsync(String userId, UserProfile profile) async {
    saved = profile;
  }

  @override
  Future<bool> isFavoriteAsync(String targetUserId) async => false;

  @override
  Future<List<String>> getFavoriteUserIdsAsync() async => [];

  @override
  Future<List<UserProfile>> getAllUsersAsync() async => [];
}

class MockAppStateForSocialLinks extends AppState {
  final MockFirebaseServiceForSocialLinks _mockService =
      MockFirebaseServiceForSocialLinks();
  UserProfile? _user;

  MockAppStateForSocialLinks({UserProfile? user}) {
    _user = user;
  }

  @override
  FirebaseService get firebaseService => _mockService;

  @override
  UserProfile? get currentUserProfile => _user;

  @override
  String? get currentUserId => _user?.userId;

  @override
  Future<void> refreshProfile() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  late MockUrlLauncherPlatform mockUrlLauncher;

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    mockUrlLauncher = MockUrlLauncherPlatform();
    UrlLauncherPlatform.instance = mockUrlLauncher;
  });

  test('validates destinations and detects alternate forms of the same link', () {
    final spotify = ProfileSocialService.spotify;
    final youtube = ProfileSocialService.youtube;
    expect(spotify.normalize(' spotify:artist:demo01 '), 'https://open.spotify.com/artist/demo01');
    expect(spotify.normalize('https://open.spotify.com.evil.test/artist/demo'), isNull);
    expect(youtube.normalize('https://youtube.com@evil.test/@musician'), isNull);
    expect(youtube.normalize('https://youtube.com/watch?v=%FF'), isNull);
    expect(youtube.normalize('https://youtube.com/channel'), isNull);
    expect(youtube.identity('https://youtu.be/clip?si=tracked'),
        youtube.identity('https://www.youtube.com/watch?v=clip'));
    expect(youtube.identity('https://www.youtube.com/@Demo?si=tracked'),
        youtube.identity('https://youtube.com/@demo'));
  });

  testWidgets('Each projected link opens its own destination on a narrow public profile',
      (tester) async {
    final musician = CatalogueProfiles.user('m4', {
      'DisplayName': 'Four links',
      'SpotifyUrl': 'https://open.spotify.com/artist/first',
      'AdditionalSpotifyUrls': ['https://open.spotify.com/artist/second'],
      'YoutubeUrl': 'https://youtube.com/@first',
      'AdditionalYoutubeUrls': ['https://youtube.com/@second'],
    })!;
    final appState = MockAppStateForSocialLinks(user: UserProfile(userId: 'viewer'));
    addTearDown(appState.dispose);
    tester.view.physicalSize = const Size(430, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<AppState>.value(
        value: appState, child: MusicianProfileScreen(musician: musician),
      ),
    ));
    await pumpUiTransitions(tester);
    for (final url in [...musician.spotifyUrls, ...musician.youtubeUrls]) {
      final link = find.text(url);
      expect(link, findsOneWidget);
      await tester.ensureVisible(link);
      await tester.tap(link);
      await tester.pump();
      expect(mockUrlLauncher.lastLaunchedUrl, url);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Edit Profile adds and removes links and rejects duplicate destinations',
      (tester) async {
    final musician = UserProfile(userId: 'owner', displayName: 'Legacy owner',
      instruments: ['Trumpet'], spotifyUrl: 'https://open.spotify.com/artist/first',
      youtubeUrl: 'https://youtube.com/@first');
    final appState = MockAppStateForSocialLinks(user: musician);
    addTearDown(appState.dispose);
    tester.view.physicalSize = const Size(430, 920);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<AppState>.value(value: appState, child: const EditProfileScreen()),
    ));
    await pumpUiTransitions(tester);
    await tester.ensureVisible(find.text('Add Spotify link'));
    await tester.tap(find.text('Add Spotify link'));
    await tester.pump();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Spotify link 2'),
      'https://open.spotify.com/artist/first?si=duplicate',
    );
    final save = find.text('Save Profile');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await pumpUiTransitions(tester);
    expect(find.text('This Spotify link is already added'), findsOneWidget);
    expect(appState._mockService.saved, isNull);

    await tester.ensureVisible(find.widgetWithText(TextFormField, 'Spotify link 2'));
    await tester.enterText(find.widgetWithText(TextFormField, 'Spotify link 2'),
        'https://open.spotify.com/artist/second');
    await tester.ensureVisible(find.byTooltip('Remove Spotify link 1'));
    await tester.tap(find.byTooltip('Remove Spotify link 1'));
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await pumpUiTransitions(tester);
    final saved = appState._mockService.saved!;
    expect(saved.spotifyUrls, ['https://open.spotify.com/artist/second']);
    expect(saved.additionalSpotifyUrls, isEmpty);
    expect(saved.youtubeUrls, ['https://youtube.com/@first']);
    expect(tester.takeException(), isNull);
  });

  group('Social links clickable in MusicianProfileScreen', () {
    testWidgets('Clicking Spotify and YouTube launches normalized URLs',
        (tester) async {
      final musician = UserProfile(
        userId: 'm1',
        displayName: 'Rockstar',
        instruments: ['Guitarist'],
        spotifyUrl: 'open.spotify.com/artist/12345',
        youtubeUrl: 'https://youtube.com/@rockstar',
      );

      final appState = MockAppStateForSocialLinks(user: musician);

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: appState,
            child: MusicianProfileScreen(musician: musician),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      final spotifyFinder = find.text('Spotify');
      expect(spotifyFinder, findsOneWidget);
      await tester.ensureVisible(spotifyFinder);
      await pumpUiTransitions(tester);
      await tester.tap(spotifyFinder);
      await tester.pump();
      expect(mockUrlLauncher.lastLaunchedUrl,
          'https://open.spotify.com/artist/12345');

      final youtubeFinder = find.text('YouTube');
      expect(youtubeFinder, findsOneWidget);
      await tester.ensureVisible(youtubeFinder);
      await pumpUiTransitions(tester);
      await tester.tap(youtubeFinder);
      await tester.pump();
      expect(mockUrlLauncher.lastLaunchedUrl, 'https://youtube.com/@rockstar');
    });
  });

  group('Social links clickable in ProfileTabScreen', () {
    testWidgets('Clicking Spotify and YouTube in own profile launches URLs',
        (tester) async {
      final user = UserProfile(
        userId: 'self_1',
        displayName: 'My Profile',
        instruments: ['Bassist'],
        spotifyUrl: 'https://open.spotify.com/artist/myspotify',
        youtubeUrl: 'youtube.com/@mychannel',
      );

      final appState = MockAppStateForSocialLinks(user: user);

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: ChangeNotifierProvider<AppState>.value(
            value: appState,
            child: const Scaffold(body: ProfileTabScreen()),
          ),
        ),
      );
      await pumpUiTransitions(tester);

      final spotifyFinder = find.text('Spotify');
      expect(spotifyFinder, findsOneWidget);
      await tester.ensureVisible(spotifyFinder);
      await pumpUiTransitions(tester);
      await tester.tap(spotifyFinder);
      await tester.pump();
      expect(mockUrlLauncher.lastLaunchedUrl,
          'https://open.spotify.com/artist/myspotify');

      final youtubeFinder = find.text('YouTube');
      expect(youtubeFinder, findsOneWidget);
      await tester.ensureVisible(youtubeFinder);
      await pumpUiTransitions(tester);
      await tester.tap(youtubeFinder);
      await tester.pump();
      expect(mockUrlLauncher.lastLaunchedUrl, 'https://youtube.com/@mychannel');
    });
  });
}
