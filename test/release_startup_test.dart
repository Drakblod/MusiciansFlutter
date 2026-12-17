import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/main.dart';
import 'package:musicians_flutter/models/user_profile.dart';
import 'package:musicians_flutter/utils/account_deletion_feedback.dart';
import 'package:musicians_flutter/utils/login_feedback.dart';
import 'package:musicians_flutter/views/home_screen.dart';

void main() {
  test('Home uses only non-empty names from the current profile', () {
    expect(homeDisplayName(null), 'Musician');
    expect(
      homeDisplayName(UserProfile(displayName: ' ', nickname: '')),
      'Musician',
    );
    expect(
      homeDisplayName(UserProfile(displayName: ' ', nickname: ' Jo ')),
      'Jo',
    );
    expect(
      homeDisplayName(UserProfile(displayName: ' Sam ', nickname: 'Jo')),
      'Sam',
    );
  });

  testWidgets('Startup hides details and retries once even for a double tap', (
    tester,
  ) async {
    final ready = Completer<void>();
    var attempts = 0;
    await tester.pumpWidget(
      AppStartup(
        initialize: () {
          attempts++;
          if (attempts == 1) throw StateError('internal-diagnostic');
          return ready.future;
        },
        child: const Text('Ready', textDirection: TextDirection.ltr),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('internal-diagnostic'), findsNothing);
    expect(find.text('Ready'), findsNothing);
    await tester.tap(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(attempts, 2);
    expect(find.text('Try again'), findsNothing);
    ready.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('A runtime failure leaves the signed-in screen in place', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: appMessengerKey,
        home: const Scaffold(body: Text('Signed in')),
      ),
    );
    guardRuntimeErrors(() {
      scheduleMicrotask(() => throw StateError('internal-diagnostic'));
      scheduleMicrotask(() => throw StateError('another failure'));
    });
    await tester.pump();
    expect(find.textContaining('internal-diagnostic'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('Signed in'), findsOneWidget);
    expect(
      find.text('Something went wrong. Please try again.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Signed in'), findsOneWidget);
  });

  test('Build and account failures never render internal details', () {
    const raw = 'internal-diagnostic';
    final fallback =
        safeBuildError(FlutterErrorDetails(exception: raw)) as ErrorWidget;
    expect(fallback.message, isNot(contains(raw)));
    expect(
      accountDeletionMessage(
        FirebaseFunctionsException(code: 'internal', message: raw),
      ),
      isNot(contains(raw)),
    );
    expect(
      registrationFailureMessage(
        FirebaseAuthException(code: 'unknown', message: raw),
      ),
      isNot(contains(raw)),
    );
    expect(
      registrationFailureMessage(
        FirebaseAuthException(code: 'weak-password', message: raw),
      ),
      'Please choose a stronger password.',
    );
  });
}
