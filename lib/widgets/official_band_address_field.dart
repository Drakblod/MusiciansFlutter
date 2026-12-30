import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';
import '../utils/description_labels.dart';

class OfficialBandAddressField extends StatelessWidget {
  const OfficialBandAddressField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Official Band Address', style: GoogleFonts.outfit(
        fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white,
      )),
      const SizedBox(height: 8),
      TextFormField(
        controller: controller,
        style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
        decoration: const InputDecoration(
          hintText: mapAddressHint,
          hintMaxLines: mapAddressHintMaxLines,
          helperText: 'Use a public address, including the city. New Member requests '
              'shown on the map can reveal this location.',
          helperMaxLines: 5,
          helperStyle: TextStyle(color: AppTheme.textSecondary),
        ),
      ),
    ],
  );
}
