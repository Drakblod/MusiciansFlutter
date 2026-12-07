import 'package:flutter/foundation.dart';

class FeatureToggles {
  // Set to 'false' to instantly rollback the experimental dynamic home view design
  static const bool useExperimentalHomeView = true;

  static const bool enableMapView =
      bool.fromEnvironment('ENABLE_MAP_VIEW', defaultValue: true);

  // Opening Map View does not change location inputs or publishing requirements.
  static const bool enableMapAuthoringInForms =
      enableMapView && bool.fromEnvironment('ENABLE_MAP_AUTHORING_IN_FORMS');

  // When Map View is enabled, this selects the top bar or Find Gigs entry.
  static const bool showMapInTopBar = true;

  // Demo calendar data is available only in local debug builds.
  static const bool useMockPublicEventCalendar = kDebugMode;

  // Set to 'false' to hide Edit Band from the regular Settings menu until complete
  static const bool showEditBandInSettings = true;
}
