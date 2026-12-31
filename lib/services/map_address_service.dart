import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_functions/cloud_functions.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/canonical_location.dart';
import '../models/sub_request.dart';
import '../utils/event_address_map.dart';
import 'location_service.dart';

class MapAddressMatch {
  const MapAddressMatch(this.point, {this.approximate = false});

  final LatLng point;
  final bool approximate;

  static MapAddressMatch? fromResponse(Object? data) {
    if (data is! Map) return null;
    final lat = data['latitude'], lng = data['longitude'];
    if (lat is! num || lng is! num ||
        !LocationService.isValidCoordinate(lat.toDouble(), lng.toDouble())) {
      return null;
    }
    // Older servers only returned exact points, with no precision flag.
    if (data.containsKey('approximate') && data['approximate'] is! bool) return null;
    return MapAddressMatch(LatLng(lat.toDouble(), lng.toDouble()),
        approximate: data['approximate'] == true);
  }
}

typedef AddressLookup = Future<MapAddressMatch?> Function(SubRequest row);
typedef _AddressKey = (Object?, String, String, double, double);

/// Display-only points. Never write provider coordinates back to a request.
class MapAddressSession {
  MapAddressSession({AddressLookup? lookup}) : _lookup = lookup ?? lookupMatch;

  final AddressLookup _lookup;
  final _points = <_AddressKey, MapAddressMatch?>{};
  final _pending = <_AddressKey, SubRequest>{};
  int _refresh = 0;
  bool _running = false;
  bool _disposed = false;

  static _AddressKey? _key(SubRequest row) {
    final event = row.extraFields['isEventProjection'] == true;
    if (row.hasRecruitmentMapTarget && row.hasValidCoordinates &&
        row.locationPrecision == LocationPrecision.city && row.location != null) {
      if (row.hasMemberMapPin) {
        final id = row.subRequestId ?? row.id;
        if (id == null || id.isEmpty) return null;
        final key = (row.bandId, id, row.extraFields['publicationId'], row.extraFields['memberPinRevision']);
        return (key, row.location!, row.city ?? '', row.latitude!, row.longitude!);
      }
      // Share a lookup only across eligible roles in this band and city.
      return (row.bandId, row.location!, row.city ?? '', row.latitude!, row.longitude!);
    }
    if (row.isNewMember ||
        row.locationPrecision != LocationPrecision.city ||
        (!event && (!row.hasApproximateMapAddress || row.showOnMapView != true)) ||
        !row.hasValidCoordinates ||
        eventLocationMapUri(row.location) == null) {
      return null;
    }
    return (null, row.location!, row.city ?? '', row.latitude!, row.longitude!);
  }

  static Future<MapAddressMatch?> lookupMatch(SubRequest row) async {
    if (_key(row) == null) return null;
    final id = row.subRequestId ?? row.id;
    if (id == null || id.isEmpty) return null;
    final result = await FirebaseFunctions.instanceFor(region: 'europe-west1')
        .httpsCallable('resolveMapAddress')
        .call({
          'source': row.extraFields['eventSource'] ?? 'request',
          'id': id,
          'address': row.location,
          'city': row.city ?? '',
          'allowApproximate': true,
        });
    return MapAddressMatch.fromResponse(result.data);
  }

  LatLng? pointFor(SubRequest row) => _points[_key(row)]?.point;
  bool hasExactPoint(SubRequest row) => _points[_key(row)]?.approximate == false;

  // The stored point is the city centre, which can be outside the viewport
  // even when the street is visible. Include nearby centres, not the full feed.
  static bool nearViewport(LatLngBounds bounds, SubRequest row) {
    if (_key(row) == null) return false;
    // The list contains only the city. A chosen point can be outside that
    // viewport. Resolve it once per visible request revision, without geocoding.
    if (row.hasMemberMapPin) return true;
    final lat = row.latitude!, lng = row.longitude!;
    if (bounds.contains(LatLng(lat, lng))) return true;
    final sw = bounds.southwest, ne = bounds.northeast;
    final dy = lat - lat.clamp(sw.latitude, ne.latitude);
    final insideLongitude = sw.longitude <= ne.longitude
        ? lng >= sw.longitude && lng <= ne.longitude
        : lng >= sw.longitude || lng <= ne.longitude;
    double distance(double edge) => ((lng - edge + 180) % 360 - 180).abs();
    final dx = insideLongitude
        ? 0.0
        : math.min(distance(sw.longitude), distance(ne.longitude)) *
            math.cos(lat * math.pi / 180);
    const marginDegrees = 5 / 111.32; // 5 km around the visible area.
    return dx * dx + dy * dy <= marginDegrees * marginDegrees;
  }

  // A temporary provider failure also returns no point. An explicit refresh
  // should let the user try again without re-querying successful matches.
  void retryUnresolved() {
    // Official addresses can change in Edit Band while a request is live.
    _refresh++;
    _points.removeWhere((key, point) => point == null || key.$1 != null);
  }

  // Replace queued work on camera/filter changes. A shared street needs only
  // one lookup even when multiple instruments were advertised.
  Future<void> update(Iterable<SubRequest> visible, void Function() redraw) async {
    if (_disposed) return;
    _pending.clear();
    for (final row in visible) {
      final key = _key(row);
      if (key == null || _points.containsKey(key)) continue;
      _pending[key] = row;
    }
    if (_running) return;
    _running = true;
    try {
      while (_pending.isNotEmpty && !_disposed) {
        final key = _pending.keys.first;
        final row = _pending.remove(key)!;
        final generation = _refresh;
        MapAddressMatch? point;
        try {
          point = await _lookup(row).timeout(const Duration(seconds: 8));
        } on TimeoutException {
          if (generation == _refresh) _pending.remove(key);
          continue;
        } on FirebaseFunctionsException catch (error) {
          if (generation != _refresh) continue;
          _pending.remove(key);
          // A transient failure for one address must not strand the rest of
          // the queue. Still stop on throttling or a lost session.
          if (error.code == 'permission-denied' ||
              error.code == 'not-found' ||
              error.code == 'unavailable' ||
              error.code == 'deadline-exceeded' ||
              error.code == 'invalid-argument') {
            continue;
          }
          break;
        } catch (_) {
          if (generation != _refresh) continue;
          _pending.remove(key);
          break;
        }
        if (_disposed) return;
        // A refresh may have queued the same band after an address change.
        if (generation != _refresh) continue;
        _pending.remove(key);
        _points[key] = point;
        if (point != null) redraw();
      }
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _disposed = true;
    _pending.clear();
    _points.clear();
  }
}
