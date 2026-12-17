import 'package:musicians_flutter/config/feature_toggles.dart';
import 'support/bounded_ui_pump.dart';
import 'band_musical_role_test.dart' show chooseMusicalRole, inMusicalRolePicker;
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:musicians_flutter/models/band.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/views/band_room_chat_screen.dart';
import 'package:musicians_flutter/views/create_band_screen.dart';
import 'package:musicians_flutter/views/edit_band_info_screen.dart';
import 'package:musicians_flutter/widgets/create_band_section_sheet.dart';
import 'package:musicians_flutter/widgets/custom_top_bar.dart';
import 'package:provider/provider.dart';

class MockSettingsFirebaseService extends FirebaseService {
  @override
  Stream<bool> subscribeToBandProfileAccess(String bandId) => Stream.value(true);

  Band? bandToReturn;
  Map<String, String> userBandsToReturn = {};
  final List<Map<String, String>> addedMembers = [];
  final List<Map<String, String>> removedMembers = [];
  final List<(String, String, String)> roleUpdates = [];
  List<BandMember> membersToReturn = [];
  Map<String, UserProfile> userProfiles = {};
  List<UserProfile> allUsersToReturn = [];
  Completer<void>? addMemberCompleter;

  @override
  Future<Map<String, String>> getUserBandsAsync(String userId) async {
    return userBandsToReturn;
  }

  @override
  Future<Band?> getBandInfoAsync(String bandId) async {
    return bandToReturn;
  }

  @override
  Future<List<BandMember>> getBandMembersAsync(String bandId) async {
    if (membersToReturn.isNotEmpty) return membersToReturn;
    if (bandToReturn != null && bandToReturn!.membersBand.isNotEmpty) {
      return bandToReturn!.membersBand.values.toList();
    }
    return [];
  }

  @override
  Future<UserProfile?> getUserProfileAsync([String? userId]) async {
    return userId != null ? userProfiles[userId] : null;
  }

  @override
  Future<List<UserProfile>> getAllUsersAsync() async {
    return allUsersToReturn;
  }

  @override
  Future<void> updateBandMemberRoleAsync(String bandId, String userId, String role) async {
    roleUpdates.add((bandId, userId, role));
  }

  @override
  Future<void> removeBandMemberAsync(String bandId, String userId) async {
    removedMembers.add({'bandId': bandId, 'userId': userId});
    membersToReturn.removeWhere((m) => m.userId == userId);
  }

  @override
  Future<void> addBandMemberAsync(
    String bandId,
    String userId,
    String role,
    String nickname, {
    String? musicalRole,
  }) async {
    if (addMemberCompleter != null) {
      await addMemberCompleter!.future;
    }
    addedMembers.add({
      'bandId': bandId,
      'userId': userId,
      'role': role,
      'nickname': nickname,
      if (musicalRole != null) 'musicalRole': musicalRole,
    });
    membersToReturn.add(BandMember(userId: userId, role: role, nickname: nickname, musicalRole: musicalRole));
  }

  @override
  Future<void> updateBandMemberMusicalRoleAsync(String bandId, String userId, String musicalRole) async {
    final index = membersToReturn.indexWhere((m) => m.userId == userId);
    final member = membersToReturn[index];
    membersToReturn[index] = BandMember(
      userId: member.userId, nickname: member.nickname, status: member.status,
      role: member.role, musicalRole: musicalRole,
    );
  }
}

class MockSettingsAppState extends AppState {
  final MockSettingsFirebaseService mockService;
  String? _mockCurrentUserId = 'user_leader';
  String? _mockActiveBandId;
  final UserProfile? _mockUserProfile = UserProfile(
    userId: 'user_leader',
    displayName: 'Test Leader',
  );

  MockSettingsAppState(this.mockService, {String? activeBandId, String? currentUserId}) {
    _mockActiveBandId = activeBandId;
    if (currentUserId != null) {
      _mockCurrentUserId = currentUserId;
    }
  }

  @override
  FirebaseService get firebaseService => mockService;

  @override
  String? get currentUserId => _mockCurrentUserId;

  @override
  String? get activeBandId => _mockActiveBandId;
  @override
  void selectBand(String bandId, String bandName) { _mockActiveBandId = bandId; notifyListeners(); }

  @override
  UserProfile? get currentUserProfile => _mockUserProfile;

  @override
  List<String> get selectedBubbles => ['find_musicians', 'band_room', 'browse_musicians'];
}

Widget createSettingsTestWidget(Widget child, MockSettingsAppState appState) {
  if (child is EditBandInfoScreen) appState.selectBand(child.band.id!, child.band.name!);
  return ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(
      home: child,
      onGenerateRoute: (settings) {
        if (settings.name == '/edit-band') {
          final band = settings.arguments as Band;
          return MaterialPageRoute(
            builder: (context) => EditBandInfoScreen(band: band),
            settings: settings,
          );
        }
        return null;
      },
    ),
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
  });

  group('EDIT-BAND-01: Band.canUserEdit Unit Tests', () {
    test('canUserEdit returns true for Leader and Admin, false for Member and non-member', () {
      final band = Band(
        id: 'b1',
        name: 'Rockers',
        membersBand: {
          'user_leader': BandMember(userId: 'user_leader', role: 'Leader'),
          'user_admin': BandMember(userId: 'user_admin', role: 'Admin'),
          'user_member': BandMember(userId: 'user_member', role: 'Member'),
        },
      );

      expect(band.canUserEdit('user_leader'), isTrue);
      expect(band.canUserEdit('user_admin'), isTrue);
      expect(band.canUserEdit('user_member'), isFalse);
      expect(band.canUserEdit('user_outsider'), isFalse);
      expect(band.canUserEdit(null), isFalse);
    });

    test('canUserEdit rejects a role cache without canonical membership', () {
      final leaderBand = Band(id: 'b1', name: 'Rockers', userRole: 'Leader');
      expect(leaderBand.canUserEdit('any_id'), isFalse);

      final memberBand = Band(id: 'b1', name: 'Rockers', userRole: 'Member');
      expect(memberBand.canUserEdit('any_id'), isFalse);
    });
  });

  group('EDIT-BAND-01: Regular Settings Menu & Edit Band', () {
    testWidgets('Edit Band is shown in regular Settings menu and prompts to choose band to edit', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      mockService.userBandsToReturn = {
        'band_1': 'The Rockers',
        'band_2': 'Jazz Trio',
      };
      mockService.bandToReturn = Band(
        id: 'band_1',
        name: 'The Rockers',
        membersBand: {'user_leader': BandMember(userId: 'user_leader', role: 'Leader')},
        userRole: 'Leader',
      );
      final appState = MockSettingsAppState(mockService, currentUserId: 'user_leader');

      await tester.pumpWidget(createSettingsTestWidget(
        const Scaffold(
          appBar: CustomTopBar(title: 'Home'),
          body: Center(child: Text('Home View')),
        ),
        appState,
      ));
      await pumpUiTransitions(tester);

      // Tap settings gear icon to open menu
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await pumpUiTransitions(tester);

      final editProfileFinder = find.text('Edit Profile');
      final editBandFinder = find.text('Edit Band');
      final createBandFinder = find.text('Create Band');

      expect(editProfileFinder, findsOneWidget);
      expect(editBandFinder, findsOneWidget, reason: 'Edit Band must be present in regular Settings menu');
      expect(createBandFinder, findsOneWidget);

      final editProfileY = tester.getTopLeft(editProfileFinder).dy;
      final editBandY = tester.getTopLeft(editBandFinder).dy;
      final createBandY = tester.getTopLeft(createBandFinder).dy;
      expect(editProfileY, lessThan(editBandY));
      expect(editBandY, lessThan(createBandY));

      // Tap Edit Band to prompt band selection
      await tester.tap(editBandFinder);
      await pumpUiTransitions(tester);

      // Verify prompt appears
      expect(find.text('SELECT BAND TO EDIT'), findsOneWidget);
      expect(find.text('The Rockers'), findsOneWidget);
      expect(find.text('Jazz Trio'), findsOneWidget);

      // Select 'The Rockers'
      await tester.tap(find.text('The Rockers'));
      await pumpUiTransitions(tester);

      // Verify EditBandInfoScreen opened
      expect(find.byType(EditBandInfoScreen), findsOneWidget);
    });

    testWidgets('/edit-band route successfully opens EditBandInfoScreen', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      final appState = MockSettingsAppState(mockService);
      final band = Band(id: 'band_123', name: 'Direct Route Band');

      await tester.pumpWidget(createSettingsTestWidget(
        Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () {
                Navigator.pushNamed(context, '/edit-band', arguments: band);
              },
              child: const Text('Go to Edit Band'),
            ),
          ),
        ),
        appState,
      ));
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Go to Edit Band'));
      await pumpUiTransitions(tester);

      expect(find.byType(EditBandInfoScreen), findsOneWidget);
      expect(find.text('Direct Route Band'), findsWidgets);
    });
  });

  group('EDIT-BAND-01: Add Members Clickable Row & Tap Handlers', () {
    testWidgets('Tapping anywhere on user row triggers member addition', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      final appState = MockSettingsAppState(mockService, activeBandId: 'band_123');
      bool callbackInvoked = false;

      final testUser = UserProfile(
        userId: 'u_candidate',
        displayName: 'Alice Bassist',
        instruments: ['Bass', 'Backing Vocals'],
      );

      await tester.pumpWidget(createSettingsTestWidget(
        Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => Dialog(
                  child: SizedBox(
                    width: 400,
                    height: 500,
                    child: AddMemberDialogContent(
                      bandId: 'band_123',
                      allUsers: [testUser],
                      existingMembers: const [],
                      onMemberAdded: () {
                        callbackInvoked = true;
                      },
                    ),
                  ),
                ),
              ),
              child: const Text('Open Dialog'),
            ),
          ),
        ),
        appState,
      ));
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Open Dialog'));
      await pumpUiTransitions(tester);

      // Tap on the user's name text in the row
      await tester.tap(find.text('Alice Bassist'));
      await pumpUiTransitions(tester);
      expect(find.text('Which instrument or role would you like Alice Bassist to take on in this particular band?'), findsOneWidget);
      expect(mockService.addedMembers, isEmpty);
      await tester.tap(inMusicalRolePicker(find.byIcon(Icons.close_rounded)));
      await pumpUiTransitions(tester);
      expect(mockService.addedMembers, isEmpty);
      expect(callbackInvoked, isFalse);
      await tester.tap(find.text('Alice Bassist'));
      await pumpUiTransitions(tester);
      await chooseMusicalRole(tester, 'Trumpet');
      await pumpUiTransitions(tester);

      expect(mockService.addedMembers.length, 1);
      expect(mockService.addedMembers.first['userId'], 'u_candidate');
      expect(mockService.addedMembers.first['bandId'], 'band_123');
      expect(callbackInvoked, isTrue);
      expect(mockService.addedMembers.single['musicalRole'], 'Trumpet');
      expect(find.text('Alice Bassist added to the band as Trumpet.'), findsOneWidget);
    });

    testWidgets('Tapping + icon button also triggers member addition', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      final appState = MockSettingsAppState(mockService, activeBandId: 'band_123');
      bool callbackInvoked = false;

      final testUser = UserProfile(
        userId: 'u_drummer',
        displayName: 'Dave Drummer',
        instruments: ['Drums'],
      );

      await tester.pumpWidget(createSettingsTestWidget(
        Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => Dialog(
                  child: SizedBox(
                    width: 400,
                    height: 500,
                    child: AddMemberDialogContent(
                      bandId: 'band_123',
                      allUsers: [testUser],
                      existingMembers: const [],
                      onMemberAdded: () {
                        callbackInvoked = true;
                      },
                    ),
                  ),
                ),
              ),
              child: const Text('Open Dialog'),
            ),
          ),
        ),
        appState,
      ));
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Open Dialog'));
      await pumpUiTransitions(tester);

      // Tap on the + icon directly
      await tester.tap(find.byIcon(Icons.add_circle));
      await pumpUiTransitions(tester);
      await chooseMusicalRole(tester, 'BANDLEADER');
      await pumpUiTransitions(tester);

      expect(mockService.addedMembers.length, 1);
      expect(mockService.addedMembers.first['userId'], 'u_drummer');
      expect(mockService.addedMembers.single['role'], 'Member');
      expect(mockService.addedMembers.single['musicalRole'], 'BANDLEADER');
      expect(callbackInvoked, isTrue);
    });

    testWidgets('Rapid multiple taps do not add the member twice', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      mockService.addMemberCompleter = Completer<void>();
      final appState = MockSettingsAppState(mockService, activeBandId: 'band_123');

      final testUser = UserProfile(
        userId: 'u_guitarist',
        displayName: 'Gary Guitar',
        instruments: ['Guitar'],
      );

      await tester.pumpWidget(createSettingsTestWidget(
        Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => Dialog(
                  child: SizedBox(
                    width: 400,
                    height: 500,
                    child: AddMemberDialogContent(
                      bandId: 'band_123',
                      allUsers: [testUser],
                      existingMembers: const [],
                      onMemberAdded: () {},
                    ),
                  ),
                ),
              ),
              child: const Text('Open Dialog'),
            ),
          ),
        ),
        appState,
      ));
      await pumpUiTransitions(tester);

      await tester.tap(find.text('Open Dialog'));
      await pumpUiTransitions(tester);

      // Double tap rapidly before completer finishes
      await tester.tap(find.text('Gary Guitar'));
      await tester.tap(find.text('Gary Guitar'));
      await pumpUiTransitions(tester);
      await chooseMusicalRole(tester, 'Electric Guitar');
      await tester.pump();

      // Complete async addition
      mockService.addMemberCompleter!.complete();
      await pumpUiTransitions(tester);

      expect(mockService.addedMembers.length, 1, reason: 'Member must not be added multiple times on rapid taps');
    });
  });

  group('EDIT-BAND-01: Map View Explanatory Text', () {
    const expectedHelperText =
        'Explore Map View to discover audio snippets from gigs, rehearsals, recordings and gig promos, as well as requests for band members, subs and paid gigs.';

    testWidgets('Map View explanatory text appears in CreateBandScreen directly beneath correct field', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      final appState = MockSettingsAppState(mockService);

      await tester.pumpWidget(createSettingsTestWidget(const CreateBandScreen(), appState));
      await pumpUiTransitions(tester);

      final labelFinder = find.text('Official Band Address');
      final helperFinder = find.textContaining(expectedHelperText);
      final inputFinder = find.widgetWithText(TextFormField, 'Street No. required for Map View Pin Location');

      expect(labelFinder, findsOneWidget);
      expect(find.textContaining('Use a public address'), findsOneWidget);
      if (!FeatureToggles.enableMapAuthoringInForms) {
        expect(helperFinder, findsNothing);
        expect(inputFinder, findsOneWidget);
        return;
      }
      expect(helperFinder, findsOneWidget);
      expect(inputFinder, findsOneWidget);

      final labelY = tester.getTopLeft(labelFinder).dy;
      final helperY = tester.getTopLeft(helperFinder).dy;
      final inputY = tester.getTopLeft(inputFinder).dy;

      expect(labelY, lessThan(helperY), reason: 'Label must be above explanatory text');
      expect(inputY, lessThan(helperY), reason: 'Address is now under Band Name');

      // Tap helper box to open dialog and verify context-specific copy is displayed
      await tester.tap(helperFinder);
      await pumpUiTransitions(tester);
      expect(find.text('Got it'), findsOneWidget);
      expect(find.textContaining(expectedHelperText), findsWidgets);
      await tester.tap(find.text('Got it'));
      await pumpUiTransitions(tester);
    });

    testWidgets('Map View explanatory text appears in EditBandInfoScreen directly beneath correct field', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      final appState = MockSettingsAppState(mockService);
      final band = Band(id: 'b1', name: 'Test Band');

      await tester.pumpWidget(createSettingsTestWidget(EditBandInfoScreen(band: band), appState));
      await pumpUiTransitions(tester);

      final labelFinder = find.text('Official Band Address');
      final helperFinder = find.textContaining(expectedHelperText);
      final inputFinder = find.widgetWithText(TextFormField, 'Street No. required for Map View Pin Location');

      expect(labelFinder, findsOneWidget);
      expect(find.textContaining('Use a public address'), findsOneWidget);
      if (!FeatureToggles.enableMapAuthoringInForms) {
        expect(helperFinder, findsNothing);
        expect(inputFinder, findsOneWidget);
        return;
      }
      expect(helperFinder, findsOneWidget);
      expect(inputFinder, findsOneWidget);

      final labelY = tester.getTopLeft(labelFinder).dy;
      final helperY = tester.getTopLeft(helperFinder).dy;
      final inputY = tester.getTopLeft(inputFinder).dy;

      expect(labelY, lessThan(helperY), reason: 'Label must be above explanatory text');
      expect(inputY, lessThan(helperY), reason: 'Address is now under Band Name');

      // Tap helper box to open dialog and verify context-specific copy is displayed
      await tester.tap(helperFinder);
      await pumpUiTransitions(tester);
      expect(find.text('Got it'), findsOneWidget);
      expect(find.textContaining(expectedHelperText), findsWidgets);
      await tester.tap(find.text('Got it'));
      await pumpUiTransitions(tester);
    });
  });

  group('EDIT-BAND-02: Band Members Management on EditBandInfoScreen', () {
    testWidgets('EditBandInfoScreen displays BAND MEMBERS section with members and details', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      mockService.membersToReturn = [
        BandMember(userId: 'user_leader', nickname: 'Boss Leader', role: 'Leader'),
        BandMember(userId: 'user_guitarist', nickname: 'Guitar Guy', role: 'Member'),
      ];
      mockService.userProfiles = {
        'user_leader': UserProfile(userId: 'user_leader', displayName: 'Boss Leader', instruments: ['Lead Vocals']),
        'user_guitarist': UserProfile(userId: 'user_guitarist', displayName: 'Gary Guitar', instruments: ['Electric Guitar']),
      };
      final appState = MockSettingsAppState(mockService, currentUserId: 'user_leader');
      final band = Band(
        id: 'band_edit_1',
        name: 'The Rockers',
        userRole: 'Leader',
        membersBand: {
          'user_leader': BandMember(userId: 'user_leader', nickname: 'Boss Leader', role: 'Leader'),
          'user_guitarist': BandMember(userId: 'user_guitarist', nickname: 'Guitar Guy', role: 'Member'),
        },
      );

      await tester.pumpWidget(createSettingsTestWidget(EditBandInfoScreen(band: band), appState));
      await pumpUiTransitions(tester);

      expect(find.text('BAND MEMBERS'), findsOneWidget);
      expect(find.text('Boss Leader'), findsOneWidget);
      expect(find.text('Gary Guitar'), findsOneWidget);
      expect(find.text('Electric Guitar'), findsOneWidget);
      expect(find.text('Add Band Member'), findsWidgets);
      expect(find.text('Bandleader'), findsWidgets);

      final memberChat = find.byWidgetPredicate((widget) =>
          widget is Icon && widget.icon == Icons.chat_bubble_outline_rounded && widget.size == 18);
      expect(memberChat, findsOneWidget);
      await tester.tap(memberChat);
      await pumpUiTransitions(tester);
      await tester.tap(find.text('Create New Group'));
      await pumpUiTransitions(tester);
      final sheet = find.byType(CreateBandSectionSheet);
      expect(sheet, findsOneWidget);
      final createGroup = tester.widget<CreateBandSectionSheet>(sheet);
      expect(createGroup.initialBandId, 'band_edit_1');
      expect(createGroup.initialMemberId, 'user_guitarist');
      expect(createGroup.lockToInitialBand, isFalse);
      await tester.tap(find.descendant(of: sheet, matching: find.text('Close')));
      await pumpUiTransitions(tester);
      expect(sheet, findsNothing);
      expect(mockService.roleUpdates, isEmpty);

      await tester.tap(find.byTooltip('Set Admin Roles'));
      await pumpUiTransitions(tester);
      await tester.tap(find.text('Transfer Bandleader Role'));
      await pumpUiTransitions(tester);

      expect(mockService.roleUpdates, [('band_edit_1', 'user_guitarist', 'Leader')]);
      expect(find.text("Gary Guitar's role updated to Bandleader"), findsOneWidget);
    });

    testWidgets('EditBandInfoScreen allows removing a member with confirmation dialog', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      mockService.membersToReturn = [
        BandMember(userId: 'user_leader', nickname: 'Boss Leader', role: 'Leader'),
        BandMember(userId: 'user_guitarist', nickname: 'Guitar Guy', role: 'Member'),
      ];
      mockService.userProfiles = {
        'user_leader': UserProfile(userId: 'user_leader', displayName: 'Boss Leader'),
        'user_guitarist': UserProfile(userId: 'user_guitarist', displayName: 'Gary Guitar'),
      };
      final appState = MockSettingsAppState(mockService, currentUserId: 'user_leader');
      final band = Band(
        id: 'band_edit_1',
        name: 'The Rockers',
        membersBand: {'user_leader': BandMember(userId: 'user_leader', role: 'Leader')},
        userRole: 'Leader',
      );

      await tester.pumpWidget(createSettingsTestWidget(EditBandInfoScreen(band: band), appState));
      await pumpUiTransitions(tester);

      // Find the remove member icon for Gary Guitar
      final removeIconFinder = find.byIcon(Icons.person_remove_outlined);
      expect(removeIconFinder, findsOneWidget);

      await tester.tap(removeIconFinder);
      await pumpUiTransitions(tester);

      // Verify confirmation dialog
      expect(find.text('Remove Member'), findsOneWidget);
      expect(find.text('Are you sure you want to remove Gary Guitar from the band?'), findsOneWidget);

      // Confirm removal
      await tester.tap(find.widgetWithText(ElevatedButton, 'Remove'));
      await pumpUiTransitions(tester);

      // Verify API was called
      expect(mockService.removedMembers.length, 1);
      expect(mockService.removedMembers.first['userId'], 'user_guitarist');
      expect(mockService.removedMembers.first['bandId'], 'band_edit_1');

      // Member should be removed from view
      expect(find.text('Gary Guitar'), findsNothing);
      expect(find.text('Gary Guitar removed from band'), findsOneWidget);
    });

    testWidgets('EditBandInfoScreen allows adding a new member via Add Member dialog', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final mockService = MockSettingsFirebaseService();
      mockService.membersToReturn = [
        BandMember(userId: 'user_leader', nickname: 'Boss Leader', role: 'Leader'),
      ];
      mockService.userProfiles = {
        'user_leader': UserProfile(userId: 'user_leader', displayName: 'Boss Leader'),
      };
      mockService.allUsersToReturn = [
        UserProfile(userId: 'user_drummer', displayName: 'Dan Drummer', instruments: ['Drums']),
      ];
      final appState = MockSettingsAppState(mockService, currentUserId: 'user_leader');
      final band = Band(
        id: 'band_edit_1',
        name: 'The Rockers',
        membersBand: {'user_leader': BandMember(userId: 'user_leader', role: 'Leader')},
        userRole: 'Leader',
      );

      await tester.pumpWidget(createSettingsTestWidget(EditBandInfoScreen(band: band), appState));
      await pumpUiTransitions(tester);

      // Tap 'Add Band Member'
      await tester.tap(find.text('Add Band Member').first);
      await pumpUiTransitions(tester);

      // Verify dialog is open
      expect(find.text('Add Band Member'), findsNWidgets(2));
      expect(find.text('Dan Drummer'), findsOneWidget);

      // Tap Dan Drummer to add
      await tester.tap(find.text('Dan Drummer'));
      await pumpUiTransitions(tester);
      await chooseMusicalRole(tester, 'Drums');
      await pumpUiTransitions(tester);

      // Verify member addition
      expect(mockService.addedMembers.length, 1);
      expect(mockService.addedMembers.first['userId'], 'user_drummer');
      expect(mockService.addedMembers.first['bandId'], 'band_edit_1');
      expect(find.text('Dan Drummer added to the band as Drums.'), findsOneWidget);
      final editor = find.widgetWithText(TextButton, 'Edit musical role').last;
      await tester.ensureVisible(editor);
      await tester.tap(editor);
      await pumpUiTransitions(tester);
      expect(find.text('Which instrument or role would you like Dan Drummer to take on in this particular band?'), findsOneWidget);
      await chooseMusicalRole(tester, 'Vocalist');
      await pumpUiTransitions(tester);
      final updated = mockService.membersToReturn.singleWhere((m) => m.userId == 'user_drummer');
      expect(updated.role, 'Member');
      expect(updated.musicalRole, 'Vocalist');
      expect(mockService.roleUpdates, isEmpty);
      expect(find.text('Vocalist'), findsOneWidget);
    });
  });
}
