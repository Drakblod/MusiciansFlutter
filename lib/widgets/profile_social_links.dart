import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';

class ProfileSocialLinks extends StatelessWidget {
  const ProfileSocialLinks({
    super.key,
    required this.spotifyUrls,
    required this.youtubeUrls,
    required this.onOpen,
  });

  final List<String> spotifyUrls;
  final List<String> youtubeUrls;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Social Links',
          style: GoogleFonts.outfit(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Colors.white,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 16),
        _section(
          'Spotify Profile or Track Link',
          'Spotify',
          Icons.music_note,
          Colors.green,
          spotifyUrls,
        ),
        const SizedBox(height: 16),
        _section(
          'YouTube Channel or Video Link',
          'YouTube',
          Icons.play_circle_fill,
          Colors.red,
          youtubeUrls,
        ),
      ],
    );
  }

  Widget _section(
    String title,
    String label,
    IconData icon,
    Color color,
    List<String> urls,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.outfit(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        const SizedBox(height: 8),
        if (urls.isEmpty) _linkRow(label, icon, color, null),
        for (final (index, url) in urls.indexed) ...[
          if (index > 0) const SizedBox(height: 8),
          _linkRow(label, icon, color, url),
        ],
      ],
    );
  }

  Widget _linkRow(String label, IconData icon, Color color, String? url) {
    final open = url == null ? null : () => onOpen(url);
    return Semantics(
      link: url != null,
      label: url == null ? '$label, none specified' : '$label, $url',
      onTap: open,
      excludeSemantics: true,
      child: InkWell(
        onTap: open,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: AppTheme.inputBackground,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF2E2A4E)),
          ),
          child: Row(
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(width: 8),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              const SizedBox(width: 8),
              Container(width: 1, height: 16, color: Colors.white24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  url ?? 'None specified',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: url == null ? AppTheme.textMuted : Colors.white,
                    fontStyle: url == null
                        ? FontStyle.italic
                        : FontStyle.normal,
                  ),
                ),
              ),
              if (url != null) ...[
                const SizedBox(width: 8),
                const Icon(
                  Icons.open_in_new_rounded,
                  color: AppTheme.textSecondary,
                  size: 18,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
