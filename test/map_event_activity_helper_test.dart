import 'package:flutter_test/flutter_test.dart';
import 'package:musicians_flutter/utils/map_event_activity_helper.dart';
import 'package:musicians_flutter/views/gig_map_page.dart' show MapEventType;
import 'package:musicians_flutter/models/sub_request.dart';
import 'package:musicians_flutter/data/mock_live_rehearsals.dart';

void main() {
  group('MapEventActivityHelper - Canonical Activity Calculation', () {

    test('1. Exact boundary rule: start <= now < end', () {
      final start = DateTime(2026, 10, 23, 19, 0);
      final end = DateTime(2026, 10, 23, 21, 0);

      // now < start -> inactive
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          startDateTime: start,
          endDateTime: end,
          now: DateTime(2026, 10, 23, 18, 59, 59),
        ),
        isFalse,
      );

      // now == start -> ACTIVE (inclusive start)
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          startDateTime: start,
          endDateTime: end,
          now: DateTime(2026, 10, 23, 19, 0, 0),
        ),
        isTrue,
      );

      // start < now < end -> ACTIVE
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          startDateTime: start,
          endDateTime: end,
          now: DateTime(2026, 10, 23, 20, 0, 0),
        ),
        isTrue,
      );

      // now == end -> INACTIVE (strictly < end)
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          startDateTime: start,
          endDateTime: end,
          now: DateTime(2026, 10, 23, 21, 0, 0),
        ),
        isFalse,
      );

      // now > end -> INACTIVE
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          startDateTime: start,
          endDateTime: end,
          now: DateTime(2026, 10, 23, 21, 0, 1),
        ),
        isFalse,
      );
    });

    test('2. Midnight-crossing event: 22:00 to 02:00', () {
      final date = '2026-10-23';
      final startTime = '22:00';
      final endTime = '02:00';

      // 21:30 (before start) -> inactive
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: date,
          startTime: startTime,
          endTime: endTime,
          now: DateTime(2026, 10, 23, 21, 30),
        ),
        isFalse,
      );

      // 22:00 (exact start) -> active
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: date,
          startTime: startTime,
          endTime: endTime,
          now: DateTime(2026, 10, 23, 22, 0),
        ),
        isTrue,
      );

      // 23:45 (same day) -> active
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: date,
          startTime: startTime,
          endTime: endTime,
          now: DateTime(2026, 10, 23, 23, 45),
        ),
        isTrue,
      );

      // 01:30 (next calendar day) -> active
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: date,
          startTime: startTime,
          endTime: endTime,
          now: DateTime(2026, 10, 24, 1, 30),
        ),
        isTrue,
      );

      // 02:00 (exact end on next day) -> inactive (strictly < end)
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: date,
          startTime: startTime,
          endTime: endTime,
          now: DateTime(2026, 10, 24, 2, 0),
        ),
        isFalse,
      );

      // 03:00 (after end) -> inactive
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: date,
          startTime: startTime,
          endTime: endTime,
          now: DateTime(2026, 10, 24, 3, 0),
        ),
        isFalse,
      );
    });

    test('3. Missing end time resolves strictly to false (never infer or invent duration)', () {
      final date = '2026-10-23';
      final startTime = '18:00';

      // Start time present but missing end time -> MUST be false
      expect(
        isMapItemActive(
          type: MapEventType.rehearsal,
          date: date,
          startTime: startTime,
          now: DateTime(2026, 10, 23, 18, 0),
        ),
        isFalse,
      );

      expect(
        isMapItemActive(
          type: MapEventType.rehearsal,
          date: date,
          startTime: startTime,
          now: DateTime(2026, 10, 23, 19, 0),
        ),
        isFalse,
      );

      // startDateTime without endDateTime -> MUST be false
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          startDateTime: DateTime(2026, 10, 23, 18, 0),
          now: DateTime(2026, 10, 23, 18, 30),
        ),
        isFalse,
      );
    });

    test('4. Date and time string formats (12-hour AM/PM, dots, colons, range)', () {
      // 12-hour PM: "6:00 PM"
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: '2026-10-23',
          startTime: '6:00 PM',
          endTime: '9:00 PM',
          now: DateTime(2026, 10, 23, 18, 30),
        ),
        isTrue,
      );

      // Dot notation: "18.00" - "21.00"
      expect(
        isMapItemActive(
          type: MapEventType.rehearsal,
          date: '2026-10-23',
          startTime: '18.00',
          endTime: '21.00',
          now: DateTime(2026, 10, 23, 20, 0),
        ),
        isTrue,
      );

      // Time range: "18:00 - 21:00"
      expect(
        isMapItemActive(
          type: MapEventType.gigConcert,
          date: '2026-10-23',
          timeRange: '18:00 - 21:00',
          now: DateTime(2026, 10, 23, 19, 0),
        ),
        isTrue,
      );
    });

    test('5. Missing, empty, or malformed fields safely return false without throwing', () {
      // Missing date
      expect(isMapItemActive(type: MapEventType.gigConcert, startTime: '18:00'), isFalse);

      // Missing start time when date has no time
      expect(isMapItemActive(type: MapEventType.gigConcert, date: '2026-10-23'), isFalse);

      // Empty strings
      expect(isMapItemActive(type: MapEventType.gigConcert, date: '', startTime: ''), isFalse);

      // Malformed date/time
      expect(isMapItemActive(type: MapEventType.gigConcert, date: 'invalid-date', startTime: 'invalid-time'), isFalse);
    });

    test('6. Non-eligible types ALWAYS return false', () {
      final now = DateTime(2026, 10, 23, 19, 0);
      final start = DateTime(2026, 10, 23, 18, 0);
      final end = DateTime(2026, 10, 23, 21, 0);

      const nonEligibleTypes = [
        MapEventType.jamSession,
        MapEventType.recordedMusic,
        MapEventType.gigPromo,
        MapEventType.newMember,
        MapEventType.subs,
        MapEventType.paid,
      ];

      for (final type in nonEligibleTypes) {
        expect(
          isMapItemActive(
            type: type,
            startDateTime: start,
            endDateTime: end,
            now: now,
          ),
          isFalse,
          reason: '$type must never be active',
        );
      }
    });

    test('7. SubRequest evaluation via isSubRequestActive', () {
      final activeGig = SubRequest(
        id: 'gig_active_1',
        extraFields: {
          'eventType': 'gigConcert',
          'startDateTime': '2026-10-23T18:00:00Z',
          'endDateTime': '2026-10-23T22:00:00Z',
        },
      );
      expect(
        isSubRequestActive(activeGig, now: DateTime.parse('2026-10-23T19:00:00Z')),
        isTrue,
      );
      expect(
        isSubRequestActive(activeGig, now: DateTime.parse('2026-10-23T23:00:00Z')),
        isFalse,
      );

      final nonEligibleSub = SubRequest(
        id: 'sub_1',
        requestType: 'Substitute',
        extraFields: {'eventType': 'subs'},
        date: '2026-10-23',
        startTime: '18:00',
        endTime: '22:00',
      );
      expect(
        isSubRequestActive(nonEligibleSub, now: DateTime(2026, 10, 23, 19, 0)),
        isFalse,
      );
    });

    test('8. MockLiveRehearsal data active vs inactive status', () {
      final list = mockLiveRehearsals;
      final stockholm = list.firstWhere((r) => r.id == 'live_rehearsal_stockholm');
      final umea = list.firstWhere((r) => r.id == 'live_rehearsal_umea');
      final gothenburg = list.firstWhere((r) => r.id == 'live_rehearsal_gothenburg');
      final la = list.firstWhere((r) => r.id == 'live_rehearsal_la');

      final now = DateTime.now();

      // Stockholm has fixed historical dates (Oct 23, 2026, 18:00 - 21:00)
      expect(isMockLiveRehearsalActive(stockholm, now: DateTime(2026, 10, 23, 19, 0)), isTrue);
      expect(isMockLiveRehearsalActive(stockholm, now: DateTime(2026, 10, 24, 12, 0)), isFalse);
      final activeFixture = createActiveMockLiveRehearsalFixture(now: now);
      expect(isMockLiveRehearsalActive(activeFixture, now: now), isTrue);

      // Umeå is future (+1 day) -> INACTIVE
      expect(isMockLiveRehearsalActive(umea, now: now), isFalse);

      // Gothenburg is future (+2 days) -> INACTIVE
      expect(isMockLiveRehearsalActive(gothenburg, now: now), isFalse);

      // LA is past (-2 days) -> INACTIVE
      expect(isMockLiveRehearsalActive(la, now: now), isFalse);
    });
  });

  group('SubRequest Canonical Target ID Resolution', () {
    test('1. Resolves id when id is present', () {
      final gig = SubRequest(id: 'gig_id_123', subRequestId: 'sub_456');
      expect(gig.canonicalTargetId, 'gig_id_123');
    });

    test('2. Resolves subRequestId when id is absent (legacy fallback)', () {
      final gig = SubRequest(id: null, subRequestId: 'legacy_sub_789');
      expect(gig.canonicalTargetId, 'legacy_sub_789');
    });

    test('3. Pin with neither id nor subRequestId returns null and cannot become an audio target', () {
      final gig = SubRequest(id: null, subRequestId: null, latitude: 59.3, longitude: 18.0);
      expect(gig.canonicalTargetId, isNull);
    });

    test('4. Pin with empty string IDs returns null', () {
      final gig = SubRequest(id: '   ', subRequestId: '', latitude: 59.3, longitude: 18.0);
      expect(gig.canonicalTargetId, isNull);
    });
  });

  group('Staffing request visibility', () {
    test('a dated request without times leaves the map at local midnight', () {
      final item = SubRequest.fromJson({
        'RequestType': 'Substitute',
        'Date': '2026-12-04',
        'CreatedAt': DateTime(2026, 12, 1).millisecondsSinceEpoch,
      }, 'older-request');
      final midnight = DateTime(2026, 12, 5);
      final before = midnight.subtract(const Duration(seconds: 1));
      expect(isMapEventVisible(item, now: before), isTrue);
      expect(findNearestEventBoundary([item], now: before), midnight);
      expect(isMapEventVisible(item, now: midnight), isFalse);
      expect(isMapEventVisible(item, now: midnight.add(const Duration(days: 1))), isFalse);
    });

    test('an overnight request stays visible until the saved end time', () {
      final item = SubRequest.fromJson({
        'RequestType': 'Substitute',
        'Date': '2026/12/04',
        'StartTime': '22:30',
        'EndTime': '01:00',
      }, 'overnight-request');
      final end = DateTime(2026, 12, 5, 1);
      final before = DateTime(2026, 12, 5, 0, 30);
      expect(isMapEventVisible(item, now: before), isTrue);
      expect(findNearestEventBoundary([item], now: before), end);
      expect(isMapEventVisible(item, now: end), isFalse);
    });

    test('manual pins and older calendar rows with only a date expire at midnight', () {
      final midnight = DateTime(2026, 12, 31);
      final before = midnight.subtract(const Duration(seconds: 1));
      for (final fields in [
        {'NotificationMode': 'map_pin'},
        {'isEventProjection': true},
        {'isEventProjection': true, 'schedulePartId': 'part'},
      ]) {
        final pin = SubRequest(id: 'dated', date: '2026-12-30', extraFields: fields);
        expect(isMapEventVisible(pin, now: before), isTrue);
        expect(findNearestEventBoundary([pin], now: before), midnight);
        expect(isMapEventVisible(pin, now: midnight), isFalse);
      }
    });

    test('the earlier of explicit expiry and actual end removes the pin', () {
      final end = DateTime(2026, 12, 31, 1);
      final before = DateTime(2026, 12, 30, 23);
      for (final delta in [-30, 30]) {
        final expiry = end.add(Duration(minutes: delta));
        final cutoff = delta < 0 ? expiry : end;
        for (final manual in [true, false]) {
          final pin = SubRequest.fromJson({
            if (manual) 'NotificationMode': 'map_pin',
            'Date': '2026-12-30', 'StartTime': '22:30', 'EndTime': '01:00',
            'ExpiresAt': expiry.millisecondsSinceEpoch,
          }, 'overnight');
          expect(findNearestEventBoundary([pin], now: before), cutoff);
          expect(isMapEventVisible(pin, now: cutoff), isFalse);
          expect(findNearestEventBoundary([pin], now: cutoff), isNull);
        }
      }
    });

    test('an undated request does not expire based on its posting date', () {
      final item = SubRequest.fromJson({
        'RequestType': 'Substitute',
        'CreatedAt': DateTime(2026, 12, 1).millisecondsSinceEpoch,
      }, 'undated-request');
      final later = DateTime(2027, 1, 1);
      expect(isMapEventVisible(item, now: later), isTrue);
      expect(findNearestEventBoundary([item], now: later), isNull);
    });
  });

  group('MAP-VIEW-FEED-02: Deterministic Client Visibility Expiry', () {
    final start = DateTime.utc(2026, 11, 25, 19, 0);
    final end = DateTime.utc(2026, 11, 25, 21, 0);

    final eventGig = SubRequest(
      id: 'event:public:evt_expiry_1',
      eventTitle: 'Live Jazz Showcase',
      date: '2026-11-25',
      startTime: '19:00',
      endTime: '21:00',
      extraFields: {
        'isEventProjection': true,
        'eventType': 'liveGig',
        'isLive': true,
        'startDateTime': '2026-11-25T19:00:00Z',
        'endDateTime': '2026-11-25T21:00:00Z',
      },
    );

    test('1. future Event -> visible, not blinking', () {
      final beforeStart = DateTime.utc(2026, 11, 25, 18, 0, 0);

      // Future event is visible on the map
      expect(isMapEventVisible(eventGig, now: beforeStart), isTrue);
      expect(isEventExpired(eventGig, now: beforeStart), isFalse);

      // But static, not blinking
      expect(isMapEventCurrentlyActive(eventGig, now: beforeStart), isFalse);
    });

    test('2. exact start -> visible and blinking when eligible', () {
      final exactStart = DateTime.utc(2026, 11, 25, 19, 0, 0);

      // Visible
      expect(isMapEventVisible(eventGig, now: exactStart), isTrue);
      expect(isEventExpired(eventGig, now: exactStart), isFalse);

      // Blinking (start <= now < end)
      expect(isMapEventCurrentlyActive(eventGig, now: exactStart), isTrue);
      expect(isMapItemActive(type: MapEventType.gigConcert, startDateTime: start, endDateTime: end, now: exactStart), isTrue);
    });

    test('3. immediately before end -> visible and blinking', () {
      final immediatelyBefore = DateTime.utc(2026, 11, 25, 20, 59, 59);

      // Visible
      expect(isMapEventVisible(eventGig, now: immediatelyBefore), isTrue);
      expect(isEventExpired(eventGig, now: immediatelyBefore), isFalse);

      // Blinking
      expect(isMapEventCurrentlyActive(eventGig, now: immediatelyBefore), isTrue);
    });

    test('4. exact end -> absent', () {
      final exactEnd = DateTime.utc(2026, 11, 25, 21, 0, 0);

      // Absent from map (expired)
      expect(isMapEventVisible(eventGig, now: exactEnd), isFalse);
      expect(isEventExpired(eventGig, now: exactEnd), isTrue);

      // Not blinking
      expect(isMapEventCurrentlyActive(eventGig, now: exactEnd), isFalse);
    });

    test('5. past Event -> absent', () {
      final pastNow = DateTime.utc(2026, 11, 25, 21, 15, 0);

      // Absent from map
      expect(isMapEventVisible(eventGig, now: pastNow), isFalse);
      expect(isEventExpired(eventGig, now: pastNow), isTrue);

      // Not blinking
      expect(isMapEventCurrentlyActive(eventGig, now: pastNow), isFalse);
    });

    test('6. future non-Gig event -> visible and static', () {
      final nonGigEvent = SubRequest(
        id: 'event:private:band_1:evt_jam_1',
        eventTitle: 'Acoustic Jam Session',
        date: '2026-11-25',
        startTime: '19:00',
        endTime: '21:00',
        extraFields: {
          'isEventProjection': true,
          'eventType': 'jamSession',
          'startDateTime': '2026-11-25T19:00:00Z',
          'endDateTime': '2026-11-25T21:00:00Z',
        },
      );

      final beforeStart = DateTime.utc(2026, 11, 25, 18, 0, 0);
      final duringTime = DateTime.utc(2026, 11, 25, 20, 0, 0);

      // Visible before start and during
      expect(isMapEventVisible(nonGigEvent, now: beforeStart), isTrue);
      expect(isMapEventVisible(nonGigEvent, now: duringTime), isTrue);

      // Strictly static (never blinking, because Jam Session is not eligible)
      expect(isMapEventCurrentlyActive(nonGigEvent, now: beforeStart), isFalse);
      expect(isMapEventCurrentlyActive(nonGigEvent, now: duringTime), isFalse);
    });

    test('7. missing end -> deterministic documented behavior, never blinking', () {
      final noEndGig = SubRequest(
        id: 'event:public:evt_no_end',
        eventTitle: 'Concert Missing End',
        date: '2026-11-25',
        startTime: '19:00',
        extraFields: {
          'isEventProjection': true,
          'eventType': 'liveGig',
          'isLive': true,
          'startDateTime': '2026-11-25T19:00:00Z',
        },
      );

      final oneSecondBefore = DateTime.utc(2026, 11, 25, 18, 59, 59);
      final exactStart = DateTime.utc(2026, 11, 25, 19, 0, 0);
      final oneSecondAfter = DateTime.utc(2026, 11, 25, 19, 0, 1);

      // 1. One second before start: visible, not active
      expect(isMapEventVisible(noEndGig, now: oneSecondBefore), isTrue);
      expect(isEventExpired(noEndGig, now: oneSecondBefore), isFalse);
      expect(isMapEventCurrentlyActive(noEndGig, now: oneSecondBefore), isFalse);

      // 2. Exact start: not visible, not active
      expect(isMapEventVisible(noEndGig, now: exactStart), isFalse);
      expect(isEventExpired(noEndGig, now: exactStart), isTrue);
      expect(isMapEventCurrentlyActive(noEndGig, now: exactStart), isFalse);

      // 3. One second after start: not visible, not active
      expect(isMapEventVisible(noEndGig, now: oneSecondAfter), isFalse);
      expect(isEventExpired(noEndGig, now: oneSecondAfter), isTrue);
      expect(isMapEventCurrentlyActive(noEndGig, now: oneSecondAfter), isFalse);
    });

    test('8. findNearestEventBoundary calculates exact upcoming transition point', () {
      final boundary = findNearestEventBoundary(
        [eventGig],
        now: DateTime.utc(2026, 11, 25, 18, 0, 0),
      );
      // Next transition is start at 19:00
      expect(boundary, equals(DateTime.utc(2026, 11, 25, 19, 0, 0)));

      final nextBoundary = findNearestEventBoundary(
        [eventGig],
        now: DateTime.utc(2026, 11, 25, 19, 30, 0),
      );
      // Next transition is end at 21:00
      expect(nextBoundary, equals(DateTime.utc(2026, 11, 25, 21, 0, 0)));
    });
  });
}
