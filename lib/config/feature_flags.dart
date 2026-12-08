class FeatureFlags {
  /// Enables local pins and mock rehearsals in an explicit Map View preview build.
  static const bool enableMapDemoData = bool.fromEnvironment('ENABLE_MAP_DEMO_DATA');

  /// Enables real audio-only live band broadcasting using LiveKit & Firebase Functions.
  static const bool enableRealLiveBroadcasts =
      bool.fromEnvironment('ENABLE_LIVE_BROADCASTS');
}
