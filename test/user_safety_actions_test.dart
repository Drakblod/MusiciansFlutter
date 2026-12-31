import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
import 'package:musicians_flutter/services/storage_media_service.dart';
import 'package:musicians_flutter/widgets/map_track.dart';
import 'package:musicians_flutter/widgets/privacy_policy_link.dart';
import 'package:musicians_flutter/widgets/user_safety_actions.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
// ignore: depend_on_referenced_packages
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _SupportLauncher extends Fake
    with MockPlatformInterfaceMixin
    implements UrlLauncherPlatform {
  final opened = <String>[];
  bool available = true;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return available;
  }
}

class SafetyServiceFake extends Fake implements FirebaseService {
  final calls = <(String, Map<String, dynamic>)>[];
  bool failReport = false;
  bool blocked = false;
  bool reviewed = false;

  @override
  Future<Map<String, dynamic>> userSafetyAsync(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    calls.add((action, payload));
    switch (action) {
      case 'queue':
        return {'items': [
          if (!reviewed) {
            'id': 'case-4', 'kind': 'map_audio', 'type': 'report', 'itemId': 'take-2',
            'reason': 'copyright', 'evidence': {'trackTitle': 'Summer'},
          },
        ]};
      case 'review':
        reviewed = true;
        return {'ok': true};
      case 'report':
        if (failReport)
          throw FirebaseFunctionsException(
            code: 'unavailable',
            message: 'Test failure',
          );
        return {'received': true};
      case 'block':
        blocked = true;
        return {'ok': true};
      case 'unblock':
        blocked = false;
        return {'ok': true};
      case 'blocks':
        return {
          'users': [
            if (blocked) {'userId': 'other', 'name': 'Test musician'},
          ],
        };
      case 'status':
        return {'moderator': false};
    }
    throw StateError('Unexpected safety action');
  }
}

class SafetyAppState extends ChangeNotifier implements AppState {
  SafetyAppState(this.firebaseService);

  @override
  final SafetyServiceFake firebaseService;
  @override
  String get currentUserId => 'reporter';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> mount(
  WidgetTester tester,
  SafetyServiceFake service,
  Widget child,
) async {
  tester.view.physicalSize = const Size(320, 650);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = SafetyAppState(service);
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
        theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: Colors.transparent),
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _Track extends Fake implements StorageMediaService {
  String? status;

  @override
  Future<Map<String, dynamic>> trackMetadata(String id, String source, String targetId) async =>
      {'trackTitle': 'Summer', if (status != null) 'reviewStatus': status};
}

void main() {
  for (final source in ['public_calendar', 'substitute']) {
    testWidgets('Report Audio from $source sends the exact track and pin at 320px', (tester) async {
      final service = SafetyServiceFake();
      await mount(tester, service, MapTrackPlayer(
        service: _Track(), id: 'take-2', source: source, targetId: 'pin', autoPlay: false,
        reportAction: ReportAction(kind: 'map_audio', itemId: 'take-2', containerId: 'pin', audioSource: source),
      ));
      await tester.tap(find.text('Report Audio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reason'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copyright infringement').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  My recording  ');
      await tester.tap(find.widgetWithText(FilledButton, 'Report'));
      await tester.pumpAndSettle();
      expect(service.calls.single.$1, 'report');
      expect(service.calls.single.$2, {
        'kind': 'map_audio', 'id': 'take-2', 'containerId': 'pin', 'source': source,
        'reason': 'copyright', 'note': 'My recording',
      });
      expect(find.text('Report received. Thank you.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final status in ['pending', 'rejected', 'approved']) {
    testWidgets('Owner cannot report own $status track', (tester) async {
      await mount(tester, SafetyServiceFake(), MapTrackPlayer(
        service: _Track()..status = status, id: 'take-2', source: 'substitute', targetId: 'pin', autoPlay: false,
        reportAction: const ReportAction(kind: 'map_audio', itemId: 'take-2', containerId: 'pin', audioSource: 'substitute'),
      ));
      expect(find.text('Report Audio'), findsNothing);
    });
  }

  testWidgets('Remove Audio requires confirmation and only submits the reported case', (tester) async {
    final service = SafetyServiceFake();
    await mount(tester, service, const ModerationPage(reportId: 'case-4'));
    expect(service.calls.single.$2, {'reportId': 'case-4'});
    expect(find.text('Listen to audio'), findsOneWidget);
    expect(find.text('Hide content'), findsNothing);
    await tester.tap(find.text('Remove Audio'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Events and requests'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.reviewed, isFalse);
    await tester.tap(find.text('Remove Audio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(service.calls[1].$1, 'review');
    expect(service.calls[1].$2, {'reportId': 'case-4', 'decision': 'hide'});
    expect(find.text('Remove Audio'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('No policy link without a public HTTPS URL', (tester) async {
    for (final url in ['', 'http://example.test', 'https://', 'javascript:void(0)', 'https://me@example.test']) {
      await mount(tester, SafetyServiceFake(), PrivacyPolicyLink(url: url));
      expect(find.text('Privacy Policy'), findsNothing);
    }
  });

  testWidgets('Help & Support uses the configured policy when available', (tester) async {
    const url = String.fromEnvironment('PRIVACY_POLICY_URL');
    final original = UrlLauncherPlatform.instance;
    final launcher = _SupportLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    await mount(tester, SafetyServiceFake(), const SafetySettingsPage());
    final button = find.text('Privacy Policy');
    if (url.isEmpty) {
      expect(button, findsNothing);
      return;
    }
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(launcher.opened, [url]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Policy opens via the browser and reports a launch failure', (tester) async {
    const url = 'https://example.test/privacy';
    final original = UrlLauncherPlatform.instance;
    final launcher = _SupportLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);
    await mount(tester, SafetyServiceFake(), const PrivacyPolicyLink(url: url));
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(launcher.opened, [url]);
    launcher.available = false;
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(find.text('Could not open the privacy policy.'), findsOneWidget);
  });

  testWidgets('Contact support opens the support mailbox on a narrow screen', (
    tester,
  ) async {
    const email = 'musiciansapp.support@gmail.com';
    final original = UrlLauncherPlatform.instance;
    final launcher = _SupportLauncher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = original);

    await mount(tester, SafetyServiceFake(), const SafetySettingsPage());
    final page = find.descendant(
      of: find.byType(SafetySettingsPage),
      matching: find.byType(Scaffold),
    );
    final surface = tester.widget<Scaffold>(page).backgroundColor!;
    expect(surface.a, 1.0);
    expect(ThemeData.estimateBrightnessForColor(surface), Brightness.dark);
    expect(find.text(email), findsOneWidget);
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();
    expect(launcher.opened, ['mailto:$email']);
    expect(find.text('Could not open the support contact.'), findsNothing);

    launcher.available = false;
    await tester.tap(find.text('Contact support'));
    await tester.pumpAndSettle();
    expect(find.text('Could not open the support contact.'), findsOneWidget);
    expect(find.text(email), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a message report retains its exact target and confirms after receipt',
    (tester) async {
      final service = SafetyServiceFake()..failReport = true;
      await mount(
        tester,
        service,
        const ReportAction(
          kind: 'message',
          itemId: 'message-2',
          containerId: 'thread-1',
          compact: true,
        ),
      );
      await tester.tap(find.byTooltip('Report message'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Report'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Reason'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Harassment or abuse').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Optional information');
      await tester.tap(find.widgetWithText(FilledButton, 'Report'));
      await tester.pumpAndSettle();
      expect(
        find.text('Could not send the report. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Report received. Thank you.'), findsNothing);

      service.failReport = false;
      await tester.tap(find.widgetWithText(FilledButton, 'Report'));
      await tester.pumpAndSettle();
      expect(service.calls.last.$1, 'report');
      expect(service.calls.last.$2, {
        'kind': 'message',
        'id': 'message-2',
        'containerId': 'thread-1',
        'reason': 'harassment',
        'note': 'Optional information',
      });
      expect(find.text('Report received. Thank you.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('block requires confirmation and Settings restores the contact', (
    tester,
  ) async {
    final service = SafetyServiceFake();
    await mount(
      tester,
      service,
      Builder(
        builder: (context) => Column(
          children: [
            TextButton(
              onPressed: () => confirmBlockUser(context, 'other'),
              child: const Text('Block User'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SafetySettingsPage(),
                ),
              ),
              child: const Text('Settings'),
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('Block User'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Shared bands, events and existing agreements'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.calls, isEmpty);
    await tester.tap(find.text('Block User'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block user'));
    await tester.pumpAndSettle();
    expect(service.blocked, isTrue);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Test musician'), findsOneWidget);
    expect(find.text('Moderation queue'), findsNothing);
    await tester.tap(find.text('Unblock'));
    await tester.pumpAndSettle();
    expect(service.blocked, isFalse);
    expect(find.text('No blocked users'), findsOneWidget);
  });
}
