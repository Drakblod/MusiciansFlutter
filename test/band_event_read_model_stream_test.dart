// ignore_for_file: depend_on_referenced_packages
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    as auth;
import 'package:firebase_core/firebase_core.dart' hide FirebaseService;
import 'package:firebase_core_platform_interface/test.dart';
import 'package:firebase_database_platform_interface/src/pigeon/messages.pigeon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/band_event.dart';
import 'package:musicians_flutter/services/firebase_service.dart';

import 'registration_secondary_skills_01_test.dart' show GateAuthPlatform;

class _RsvpAuth extends GateAuthPlatform {
  @override
  Stream<auth.UserPlatform?> authStateChanges() => Stream.value(gateUser);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    setupFirebaseCoreMocks();
    await Firebase.initializeApp();
    auth.FirebaseAuthPlatform.instance = _RsvpAuth();
  });

  for (final (label, sharedFirst, answered) in [
    ('shared data arrives before a saved answer', true, true),
    ('the private snapshot confirms no answer before shared data', false, false),
  ]) {
    test('Band events wait for both read models: $label', () async {
      const membership = 'Bands/band_1/Members_band/a';
      const shared = 'bandMemberEvents/band_1';
      const own = 'userEventReadModels/a/band_1';
      const host =
          'dev.flutter.pigeon.firebase_database_platform_interface.FirebaseDatabaseHostApi';
      const observe = BasicMessageChannel<Object?>(
        '$host.queryObserve',
        FirebaseDatabaseHostApi.pigeonChannelCodec,
      );
      const codec = StandardMethodCodec();
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final listening = <String>{};

      String channel(String path) => 'test/rsvp/$path';
      messenger.setMockDecodedMessageHandler<Object?>(observe, (message) async {
        final request = (message as List)[1] as QueryRequest;
        return [channel(request.path)];
      });
      for (final path in [membership, shared, own]) {
        messenger.setMockMethodCallHandler(MethodChannel(channel(path)), (call) async {
          if (call.method == 'listen') listening.add(path);
          return null;
        });
      }
      addTearDown(() {
        messenger.setMockDecodedMessageHandler<Object?>(observe, null);
        for (final path in [membership, shared, own]) {
          messenger.setMockMethodCallHandler(MethodChannel(channel(path)), null);
        }
      });

      Future<void> emit(String path, Object? value) async {
        await messenger.handlePlatformMessage(
          channel(path),
          codec.encodeSuccessEnvelope({
            'snapshot': {'key': path.split('/').last, 'value': value},
          }),
          null,
        );
        await Future<void>.delayed(Duration.zero);
      }

      final events = <List<BandEvent>>[];
      final subscription = FirebaseService().subscribeToBandEvents('band_1').listen(events.add);
      addTearDown(subscription.cancel);
      await Future<void>.delayed(Duration.zero);
      expect(listening, {membership, shared, own});
      await emit(membership, {'Role': 'Member', 'Status': 'active'});
      const sharedRows = {
        'concert': {'title': 'Winter programme', 'requireResponse': true},
      };
      final ownRows = answered
          ? {
              'concert': {
                'Responses': {
                  'a': {'status': 'Yes', 'timestamp': '2026-12-01T10:00:00Z'},
                },
              },
            }
          : null;

      await emit(sharedFirst ? shared : own, sharedFirst ? sharedRows : ownRows);
      expect(events.expand((list) => list), isEmpty);
      await emit(sharedFirst ? own : shared, sharedFirst ? ownRows : sharedRows);

      final event = events.last.single;
      expect(event.id, 'concert');
      expect(event.responses['a']?.status, answered ? 'Yes' : isNull);
    });
  }
}
