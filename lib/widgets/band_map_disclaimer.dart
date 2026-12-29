import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Band-wide permission is independent of the visibility of each request.
class BandMapDisclaimer extends StatelessWidget {
  const BandMapDisclaimer({
    super.key,
    required this.accepted,
    required this.onChanged,
    this.previouslyAccepted = false,
  });

  final bool accepted;
  final bool previouslyAccepted;
  final ValueChanged<bool>? onChanged;

  static const heading = 'Location & Media disclaimer for Map View';
  static const guidance =
      'Enable location and media sharing in Edit Band to publish a pin, '
      'or turn off Show in Map View to publish in the list only.';

  String get _hint => previouslyAccepted
      ? 'Turning this off stops new pins. Existing pins stay visible until you hide them.'
      : 'Optional. Saving the band does not publish a pin.';

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    controlAffinity: ListTileControlAffinity.leading,
    contentPadding: EdgeInsets.zero,
    activeColor: AppTheme.primaryAccent,
    title: const Text(
      heading,
      style: TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w600,
        fontSize: 14,
      ),
    ),
    subtitle: Text(
      'I authorize Musicians to show this band’s locations and play its audio '
      'on pins we choose to publish. I confirm we have permission to share this content.\n\n'
      '$_hint',
      style: const TextStyle(
        color: AppTheme.textSecondary,
        height: 1.4,
        fontSize: 13,
      ),
    ),
    value: accepted,
    onChanged: onChanged == null ? null : (value) => onChanged!(value == true),
  );
}
