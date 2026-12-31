import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Visual quotes shared by band and calendar events. The controller contains
/// only the user's title, including any punctuation they entered themselves.
class QuotedEventTitleField extends StatelessWidget {
  const QuotedEventTitleField({
    super.key,
    required this.controller,
    required this.decoration,
    required this.validator,
    this.fontSize,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final FormFieldValidator<String>? validator;
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final style = GoogleFonts.inter(
      textStyle: Theme.of(context).textTheme.bodyLarge,
      color: Colors.white,
      fontSize: fontSize,
      letterSpacing: 0,
    );
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final showQuotes = value.text.trim().isNotEmpty;
        return TextFormField(
          controller: controller,
          validator: validator,
          style: style,
          decoration: decoration.copyWith(
            prefix: showQuotes
                ? const ExcludeSemantics(child: Text('“'))
                : null,
            prefixStyle: style,
            suffix: showQuotes ? _closingQuote(value.text, style) : null,
            suffixStyle: style,
          ),
        );
      },
    );
  }

  // The decoration reserves space for the quote at the far edge. Move only
  // its paint position, so the editable value, selection and cursor stay intact.
  Widget _closingQuote(String title, TextStyle style) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final direction = Directionality.of(context);
        final painter = TextPainter(
          text: TextSpan(text: '“$title”', style: style),
          textDirection: direction,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final theme = Theme.of(context);
        final resolved = decoration.applyDefaults(theme.inputDecorationTheme);
        final border = resolved.border;
        // Material 3 reserves the outline gap at each end of the input.
        final gap = switch (border) {
          _ when !theme.useMaterial3 => 0.0,
          OutlineInputBorder() => border.gapPadding,
          _ when (border?.isOutline ?? false) || resolved.filled == true => 4.0,
          _ => 0.0,
        };
        const cursorWidth = 2.0;
        final unused =
            constraints.maxWidth - 2 * gap - painter.width - cursorWidth;
        painter.dispose();
        return Transform.translate(
          offset: Offset(
            unused <= 0
                ? 0
                : direction == TextDirection.ltr
                ? -unused
                : unused,
            0,
          ),
          child: const ExcludeSemantics(child: Text('”')),
        );
      },
    );
  }
}
