enum ProfileSocialService {
  spotify('Spotify', {
    'open.spotify.com',
    'spotify.com',
    'www.spotify.com',
    'artists.spotify.com',
  }),
  youtube('YouTube', {
    'youtube.com',
    'www.youtube.com',
    'm.youtube.com',
    'music.youtube.com',
    'youtu.be',
  });

  const ProfileSocialService(this.label, this.hosts);

  final String label;
  final Set<String> hosts;

  static const maxLinks = 10;
  static const maxUrlLength = 2048;

  String? normalize(String? input) {
    var value = input?.trim() ?? '';
    if (value.isEmpty ||
        value.length > maxUrlLength ||
        RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(value)) {
      return null;
    }

    final spotifyUri = this == spotify
        ? RegExp(
            r'^spotify:(artist|album|track|playlist|show|episode|user):([a-z0-9._-]+)$',
            caseSensitive: false,
          ).firstMatch(value)
        : null;
    if (spotifyUri != null) {
      value =
          'https://open.spotify.com/${spotifyUri[1]!.toLowerCase()}/${spotifyUri[2]}';
    }
    final uri = Uri.tryParse(value.contains('://') ? value : 'https://$value');
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        !hosts.contains(uri.host.toLowerCase()) ||
        uri.authority.contains('@') ||
        uri.hasPort) {
      return null;
    }
    final List<String> parts;
    final Map<String, String> query;
    try {
      parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
      query = uri.queryParameters;
    } on FormatException {
      return null;
    }
    if (parts.isEmpty) return null;
    if (this == youtube && uri.host != 'youtu.be') {
      if (parts.first == 'watch' && query['v']?.isNotEmpty != true) return null;
      if (const {
            'channel',
            'user',
            'c',
            'shorts',
            'live',
            'embed',
          }.contains(parts.first) &&
          parts.length < 2) {
        return null;
      }
      if (parts.first == '@') return null;
    }
    if (this == spotify &&
        const {
          'artist',
          'album',
          'track',
          'playlist',
          'show',
          'episode',
          'user',
        }.contains(parts.first) &&
        parts.length < 2) {
      return null;
    }
    final normalized = uri.replace(scheme: 'https').removeFragment().toString();
    return normalized.length <= maxUrlLength ? normalized : null;
  }

  /// Match the same destination across common provider aliases and tracking links.
  String identity(String url) {
    final normalized = normalize(url);
    if (normalized == null) return url.trim();
    final uri = Uri.parse(normalized);
    final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    if (this == youtube) {
      final videoId = uri.host == 'youtu.be'
          ? parts.first
          : parts.first == 'watch'
          ? uri.queryParameters['v']
          : const {'shorts', 'live', 'embed'}.contains(parts.first) &&
                parts.length > 1
          ? parts[1]
          : null;
      if (videoId != null) return 'video:$videoId';
      if (parts.first.startsWith('@')) parts[0] = parts.first.toLowerCase();
      return 'youtube.com/${parts.join('/')}';
    }
    final host = uri.host == 'artists.spotify.com'
        ? uri.host
        : 'open.spotify.com';
    return '$host/${parts.join('/')}';
  }

  List<String> combined(String? primary, List<String>? additional) {
    final first = primary?.trim();
    final seen = <String>{};
    return [
      if (first != null && first.isNotEmpty && seen.add(identity(first))) first,
      for (final item in additional ?? const <String>[])
        if (normalize(item) case final String valid
            when seen.add(identity(valid)))
          valid,
    ];
  }

  static List<String> decodeAdditional(Object? value) {
    if (value is List)
      return value.take(maxLinks - 1).whereType<String>().toList();
    if (value is! Map) return const [];
    return [
      for (var index = 0; index < maxLinks - 1; index++)
        if ((value[index] ?? value['$index']) case final String url) url,
    ];
  }
}
