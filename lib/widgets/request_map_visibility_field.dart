import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/canonical_location.dart';
import '../services/location_service.dart';
import '../theme/app_theme.dart';
import 'package:google_fonts/google_fonts.dart';

/// Shared guidance for street-address forms. City-only recruitment stays separate.
class MapPinLocationInfo extends StatelessWidget {
  const MapPinLocationInfo({super.key, this.message = addressHelp});

  static const addressHelp = 'If the exact address is unavailable, use “Set Map Pin” as backup.';
  static const selected = 'Map View will use the selected pin for this address.';
  final String message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text('Map View Pin Location', style: GoogleFonts.inter(
                fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white,
              )),
            ),
          ),
          if (message == addressHelp || message == selected)
            IconButton(
              tooltip: 'About map pins',
              icon: const Icon(Icons.info_outline, size: 20),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Map View Pin Location'),
                  content: const SingleChildScrollView(child: Text(
                    'Include the street number and city for an exact match. '
                    'If only the city is recognized, the pin shows an approximate location. '
                    'Use Set Map Pin to choose the exact spot.\n\n'
                    'When available, Upload Audio lets you attach music in Find Musician – Substitute or Event Calendar.',
                  )),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
                  ],
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 4),
      Text(message, style: GoogleFonts.inter(fontSize: 12, color: AppTheme.textSecondary)),
    ],
  );
}

class RequestMapVisibilityField extends StatelessWidget {
  const RequestMapVisibilityField({
    super.key,
    required this.enabled,
    required this.location,
    required this.onChanged,
    this.resolvesOnPublish = false,
    this.cityOnly = false,
    this.scopeLabel,
  });

  final bool enabled;
  final CanonicalLocation? location;
  final ValueChanged<bool>? onChanged;
  final bool resolvesOnPublish;
  final bool cityOnly;
  final String? scopeLabel;

  @override
  Widget build(BuildContext context) {
    final message = switch (location?.precision) {
      LocationPrecision.exact => 'Exact pin available.',
      LocationPrecision.city => 'Approximate city pin available.',
      null when cityOnly || resolvesOnPublish => null,
      null => 'No map position yet. An exact pin needs saved coordinates for '
          'this address. A recognized city can show an approximate pin. '
          'The request can still appear in the list.',
    };
    final subtitle = [scopeLabel, message].nonNulls.join('\n');
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Show in Map View'),
      subtitle: subtitle.isEmpty ? null : Text(subtitle),
      value: enabled,
      onChanged: onChanged,
    );
  }
}

class _MapPinPickerRoute extends DialogRoute<CanonicalLocation> {
  _MapPinPickerRoute({
    required super.context,
    required super.builder,
    required super.themes,
    required super.barrierColor,
  }) : super(traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);

  // The web barrier's full-screen semantics node covers the HTML map.
  // Keep the dialog controls in the accessibility tree.
  @override
  bool get semanticsDismissible => !kIsWeb && super.semanticsDismissible;
}

Future<CanonicalLocation?> showRequestMapPinPicker(
  BuildContext context,
  String address, {
  CanonicalLocation? initialPin,
  bool recruitment = false,
  Future<({double latitude, double longitude})?>? preview,
}) {
  final city = LocationService.resolveEventCity(address) ??
      LocationService.resolveKnownCity(LocationService.extractCityLabel(address));
  LatLng? point;
  if (initialPin != null &&
      initialPin.precision == LocationPrecision.exact &&
      initialPin.hasValidCoordinates &&
      LocationService.eventAddressKey(initialPin.locationLabel) ==
          LocationService.eventAddressKey(address)) {
    point = LatLng(initialPin.latitude!, initialPin.longitude!);
  }
  final camera = point != null
      ? CameraPosition(target: point, zoom: 17)
      : city == null
      ? const CameraPosition(target: LatLng(62.5, 16.0), zoom: 4)
      : CameraPosition(target: LatLng(city.latitude!, city.longitude!), zoom: 14);
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(_MapPinPickerRoute(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierColor: DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        Colors.black54,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Set map pin'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(address),
              if (recruitment)
                const Text('Anyone who can see this request on the map will see the exact spot you choose. '
                    'Choose a place you can share.'),
              FutureBuilder(
                future: preview,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const LinearProgressIndicator();
                  }
                  final match = snapshot.data;
                  final suggested = match == null ||
                          !LocationService.isValidCoordinate(match.latitude, match.longitude)
                      ? null : LatLng(match.latitude, match.longitude);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (preview != null && point == null)
                        Text(suggested == null
                            ? 'Exact address unavailable. Place the pin manually.'
                            : 'Address preview. Tap the map to set a manual pin.'),
                      if (preview == null || point != null)
                        Text(recruitment ? 'Tap the map to place the pin.'
                            : 'Tap the venue on the map to place the pin.'),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: 420,
                        height: 260,
                        child: GoogleMap(
                          initialCameraPosition: suggested == null
                              ? camera : CameraPosition(target: suggested, zoom: 17),
                          myLocationButtonEnabled: false,
                          onTap: (value) => update(() => point = value),
                          markers: {
                            if ((point ?? suggested) case final LatLng selected)
                              Marker(markerId: const MarkerId('request_pin'), position: selected),
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: point == null ? null : () => Navigator.pop(
              context,
              CanonicalLocation.exact(
                locationLabel: address,
                latitude: point!.latitude,
                longitude: point!.longitude,
              ),
            ),
            child: const Text('Use this pin'),
          ),
        ],
      ),
    ),
  ));
}
