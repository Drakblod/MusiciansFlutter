import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_theme.dart';

class CollapsibleGenreList extends StatefulWidget {
  const CollapsibleGenreList({
    super.key,
    required this.genres,
    this.compact = false,
  });

  final List<String> genres;
  final bool compact;

  @override
  State<CollapsibleGenreList> createState() => _CollapsibleGenreListState();
}

class _CollapsibleGenreListState extends State<CollapsibleGenreList> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final genres = widget.genres;
    if (genres.isEmpty) return const SizedBox.shrink();
    final canExpand = genres.length > 3;
    final showPreview = canExpand && !_expanded;
    final compact = widget.compact;
    final spacing = compact ? 6.0 : 8.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final genre in showPreview ? genres.take(2) : genres)
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 10 : 12,
                  vertical: compact ? 4 : 6,
                ),
                decoration: BoxDecoration(
                  color: compact ? const Color(0xFF1E1A3A) : AppTheme.cardBackground,
                  borderRadius: BorderRadius.circular(compact ? 8 : 10),
                  border: compact ? null : Border.all(
                    color: AppTheme.primaryAccent.withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  genre,
                  maxLines: showPreview ? 1 : null,
                  overflow: showPreview ? TextOverflow.ellipsis : null,
                  style: GoogleFonts.inter(
                    fontSize: compact ? 10 : 12,
                    color: compact ? AppTheme.secondaryAccent : Colors.white,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
          ],
        ),
        if (canExpand)
          Semantics(
            expanded: _expanded,
            child: TextButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(_expanded ? 'Show less' : 'Show all (${genres.length})'),
            ),
          ),
      ],
    );
  }
}
