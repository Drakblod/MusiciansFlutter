import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/providers/app_state.dart';
import 'package:musicians_flutter/services/firebase_service.dart';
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

  @override
  Future<Map<String, dynamic>> userSafetyAsync(
    String action, [
    Map<String, dynamic> payload = const {},
  ]) async {
    calls.add((action, payload));
    switch (action) {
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

void main() {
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
