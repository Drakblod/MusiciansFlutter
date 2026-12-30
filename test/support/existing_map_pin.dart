import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/views/gig_map_page.dart';

void openExistingMapPin(WidgetTester tester, {bool withAudio = true}) {
  expect(find.text('Upload Map View Pin / Audio'), findsNothing);
  final state = tester.state<GigMapPageState>(find.byType(GigMapPage));
  unawaited(
    state.editMapPin(
      SubRequest(
        id: 'existing_pin',
        subRequestId: 'existing_pin',
        requestType: 'Music Promotion',
        date: DateTime.now().add(const Duration(days: 1)).toIso8601String(),
        latitude: 59.33,
        longitude: 18.06,
        extraFields: {
          'NotificationMode': 'map_pin',
          if (withAudio) 'audioSnippetUrl': 'audio/demo.mp3',
        },
      ),
    ),
  );
}
