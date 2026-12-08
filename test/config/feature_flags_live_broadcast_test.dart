import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/config/feature_flags.dart';

void main() {
  group('Feature Flags SEND-LIVE-01 Isolation Tests', () {
    test('1. Real Live broadcasts require an explicit build opt-in', () {
      expect(FeatureFlags.enableRealLiveBroadcasts,
          const bool.fromEnvironment('ENABLE_LIVE_BROADCASTS'));
    });

    test('2. Map View demo data requires an explicit build opt-in', () {
      expect(FeatureFlags.enableMapDemoData,
          const bool.fromEnvironment('ENABLE_MAP_DEMO_DATA'));
    });
  });
}
