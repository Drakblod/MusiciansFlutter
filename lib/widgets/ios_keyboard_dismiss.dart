import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Provides a way out of iOS keyboards that lack a return key, including
/// the number pad. Dismissing an input must never submit the form or chat.
class IosKeyboardDismiss extends StatelessWidget {
  const IosKeyboardDismiss({super.key, required this.child});

  final Widget child;

  static void _dismiss() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || Theme.of(context).platform != TargetPlatform.iOS) {
      return child;
    }

    final media = MediaQuery.of(context);
    final keyboardHeight = media.viewInsets.bottom;
    final visible = keyboardHeight > 0;
    const barHeight = kMinInteractiveDimension;

    // Keep the navigator mounted as the keyboard moves. Reserve space for
    // the bar so that bottom sheets and chat composers stay above it.
    return Stack(
      fit: StackFit.expand,
      children: [
        MediaQuery(
          data: media.copyWith(
            viewInsets: media.viewInsets.copyWith(
              bottom: keyboardHeight + (visible ? barHeight : 0),
            ),
          ),
          child: GestureDetector(
            excludeFromSemantics: true,
            behavior: HitTestBehavior.translucent,
            onTap: visible ? _dismiss : null,
            child: child,
          ),
        ),
        if (visible)
          Positioned(
            left: 0,
            right: 0,
            height: barHeight,
            bottom: keyboardHeight,
            child: Material(
              color: AppTheme.cardBackground,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: _dismiss,
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.textPrimary,
                  ),
                  icon: const Icon(Icons.keyboard_hide_outlined),
                  label: const Text('Done'),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
