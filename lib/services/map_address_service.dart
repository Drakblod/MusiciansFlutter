import 'package:cloud_functions/cloud_functions.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/canonical_location.dart';
import '../models/sub_request.dart';
import '../utils/event_address_map.dart';
import 'location_service.dart';

typedef AddressLookup = Future<LatLng?> Function(SubRequest row);
typedef _AddressKey = (String, String, double, double);

/// Display-only points. Never write provider coordinates back to a request.
class MapAddressSession {
  MapAddressSession({AddressLookup? lookup}) : _lookup = lookup ?? lookupPoint;

  final AddressLookup _lookup;
  final _points = <_AddressKey, LatLng?>{};
  final _pending = <_AddressKey, SubRequest>{};
  bool _running = false;
  bool _disposed = false;

  static _AddressKey? _key(SubRequest row) {
    final event = row.extraFields['isEventProjection'] == true;
    if (row.isNewMember ||
        row.locationPrecision != LocationPrecision.city ||
        (!event && (!row.hasApproximateMapAddress || row.showOnMapView != true)) ||
        !row.hasValidCoordinates ||
        eventLocationMapUri(row.location) == null) {
      return null;
    }
    return (row.location!, row.city ?? '', row.latitude!, row.longitude!);
  }

  static Future<LatLng?> lookupPoint(SubRequest row) async {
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
        });
    final data = result.data;
    if (data is! Map) return null;
    final lat = (data['latitude'] as num?)?.toDouble();
    final lng = (data['longitude'] as num?)?.toDouble();
    return LocationService.isValidCoordinate(lat, lng) ? LatLng(lat!, lng!) : null;
  }

  LatLng? pointFor(SubRequest row) => _points[_key(row)];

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
        LatLng? point;
        try {
          point = await _lookup(row).timeout(const Duration(seconds: 8));
        } catch (_) {
          // Offline or throttled. Keep city precision and retry on next idle.
          _pending.remove(key);
          break;
        }
        if (_disposed) return;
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
