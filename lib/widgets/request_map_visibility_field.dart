import 'package:flutter/material.dart';

import '../models/canonical_location.dart';

class RequestMapVisibilityField extends StatelessWidget {
  const RequestMapVisibilityField({
    super.key,
    required this.enabled,
    required this.location,
    required this.onChanged,
  });

  final bool enabled;
  final CanonicalLocation? location;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final message = switch (location?.precision) {
      LocationPrecision.exact => 'Exact pin available.',
      LocationPrecision.city => 'Approximate city pin available.',
      null => 'No map position yet. An exact pin needs saved coordinates for '
          'this address. A recognized city can show an approximate pin. '
          'The request can still appear in the list.',
    };
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Show this request on Map View'),
      subtitle: Text(message),
      value: enabled,
      onChanged: onChanged,
    );
  }
}
