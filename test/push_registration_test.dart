import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/services/push_registration.dart';

void main() {
  late StreamController<String> tokens;
  late PushRegistration registration;
  late List<String> saved;
  late List<bool> permissions;
  late Future<String?> Function() getToken;
  late bool active, allowed, offline;

  setUp(() {
    saved = [];
    permissions = [];
    active = allowed = true;
    offline = false;
    tokens = StreamController<String>.broadcast(sync: true);
    registration = PushRegistration(
      isCurrent: () => active,
      authorize: (request) async {
        permissions.add(request);
        return allowed;
      },
      getToken: () => getToken(),
      refreshes: tokens.stream,
      save: (token) async {
        if (offline) throw TimeoutException('offline');
        saved.add(token);
      },
    );
  });

  tearDown(() async {
    registration.stop();
    await tokens.close();
  });

  testWidgets('registration recovers when APNs takes longer than ten seconds', (
    tester,
  ) async {
    var ready = false;
    getToken = () async => ready ? 'late-token' : null;
    await registration.start();
    for (final seconds in [1, 2, 4]) {
      await tester.pump(Duration(seconds: seconds));
    }
    await tester.pump(const Duration(seconds: 5));
    expect(saved, isEmpty);
    ready = true;
    await tester.pump(const Duration(seconds: 3));
    expect(saved, ['late-token']);
    expect(permissions.where((request) => request), hasLength(1));
  });

  testWidgets('a failed refresh retries with the current token', (
    tester,
  ) async {
    var latest = 'first';
    getToken = () async => latest;
    await registration.start();
    offline = true;
    tokens.add('second');
    await tester.pump();
    offline = false;
    latest = 'third';
    await tester.pump(const Duration(seconds: 1));
    expect(saved, ['first', 'third']);
  });

  testWidgets('refresh wins over an older in-flight token read', (
    tester,
  ) async {
    final pending = Completer<String?>();
    getToken = () => pending.future;
    final start = registration.start();
    await tester.pump();
    tokens.add('new');
    await tester.pump();
    pending.complete('old');
    await start;
    expect(saved, ['new']);
  });

  testWidgets('denied permission does not repeat the system prompt', (
    tester,
  ) async {
    allowed = false;
    getToken = () async => 'after-settings';
    await registration.start();
    await tester.pump(const Duration(minutes: 5));
    expect(permissions, [true]);
    allowed = true;
    registration.resume();
    await tester.pump();
    expect(permissions, [true, false]);
    expect(saved, ['after-settings']);
  });

  testWidgets('retry budget resets on resume after persistent failure', (
    tester,
  ) async {
    getToken = () async => throw TimeoutException('offline');
    await registration.start();
    for (final seconds in [1, 2, 4, 8, 15, 30, 60, 120]) {
      await tester.pump(Duration(seconds: seconds));
    }
    getToken = () async => 'back';
    await tester.pump(const Duration(hours: 1));
    expect(saved, isEmpty);
    registration.resume();
    await tester.pump();
    expect(saved, ['back']);
  });

  testWidgets('logout and account changes cancel pending work', (tester) async {
    getToken = () async => null;
    await registration.start();
    active = false;
    getToken = () async => 'stale';
    tokens.add('stale-refresh');
    await tester.pump(const Duration(minutes: 1));
    expect(saved, isEmpty);
    registration.stop();
    active = true;
    tokens.add('after-logout');
    await tester.pump();
    expect(saved, isEmpty);
  });
}
