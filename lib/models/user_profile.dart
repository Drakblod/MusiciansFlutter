import '../utils/secondary_skills_utils.dart';
import '../utils/profile_social_links.dart';
import 'city_location.dart';

class UserProfile {
  final String? userType;
  final String? userId;
  final String? displayName;
  final String? nickname;
  final String? email;
  final List<String> instruments;
  final List<String> styles;
  final List<String> genres;
  final String? level;
  final String? location;
  final CityLocation? publicLocation;
  /// Save intent only; never serialized into the profile or catalogue.
  final bool clearPublicLocation;
  final String? about;
  final String? contact;
  final String? history;
  final String? projects;
  final String? profilePictureUrl;
  final String? spotifyUrl;
  final String? youtubeUrl;
  // Null leaves the saved additional links untouched on a partial update.
  final List<String>? additionalSpotifyUrls;
  final List<String>? additionalYoutubeUrls;

  List<String> get spotifyUrls =>
      ProfileSocialService.spotify.combined(spotifyUrl, additionalSpotifyUrls);
  List<String> get youtubeUrls =>
      ProfileSocialService.youtube.combined(youtubeUrl, additionalYoutubeUrls);
  final String? audioSnippetUrl;
  final String? audioSnippetTitle;

  static const audioSnippetTitleMaxLength = 80;
  static final _titleControls = RegExp(r'[\\\x00-\x1f\x7f-\x9f\u2028\u2029]');
  static final _titleSpaces = RegExp(r'[ \u00a0\u1680\u2000-\u200a\u202f\u205f\u3000\ufeff]+');

  static String? normalizeAudioSnippetTitle(Object? value) {
    if (value is! String || _titleControls.hasMatch(value)) return null;
    final title = value.replaceAll(_titleSpaces, ' ').trim();
    final words = title.split(' ');
    final hasPathSeparator = words.first == '/' || words.last == '/' ||
        title.contains(' / / ') ||
        words.any((word) => word != '/' && word.contains('/'));
    return title.isNotEmpty &&
            title.length <= audioSnippetTitleMaxLength &&
            !hasPathSeparator
        ? title
        : null;
  }

  String get audioSnippetDisplayTitle =>
      normalizeAudioSnippetTitle(audioSnippetTitle) ?? 'Music snippet';

  final List<String> collabRoles;
  final bool collabRemote;
  final String? collabBio;
  final String? mainInstrument;

  UserProfile({
    this.userType,
    this.userId,
    this.displayName,
    this.nickname,
    this.email,
    List<String> instruments = const [],
    this.styles = const [],
    this.genres = const [],
    this.level,
    this.location,
    this.publicLocation,
    this.clearPublicLocation = false,
    this.about,
    this.contact,
    this.history,
    this.projects,
    this.profilePictureUrl,
    this.spotifyUrl,
    this.youtubeUrl,
    this.additionalSpotifyUrls,
    this.additionalYoutubeUrls,
    this.audioSnippetUrl,
    this.audioSnippetTitle,
    this.collabRoles = const [],
    this.collabRemote = false,
    this.collabBio,
    this.mainInstrument,
  }) : instruments = List.unmodifiable(SecondarySkillsUtils.normalize(instruments));

  factory UserProfile.fromJson(
    Map<dynamic, dynamic> json, [
    String? keyUserId,
  ]) {
    final Map<dynamic, dynamic> infoMap = (json['info'] is Map)
        ? (json['info'] as Map)
        : json;

    return UserProfile(
      userId:
          keyUserId ??
          json['UserId']?.toString() ??
          json['userId']?.toString() ??
          infoMap['UserId']?.toString() ??
          infoMap['userId']?.toString(),
      userType:
          infoMap['UserType']?.toString() ??
          json['UserType']?.toString() ??
          infoMap['userType']?.toString() ??
          json['userType']?.toString(),
      nickname:
          infoMap['Nickname']?.toString() ??
          json['Nickname']?.toString() ??
          infoMap['nickname']?.toString() ??
          json['nickname']?.toString(),
      displayName:
          infoMap['DisplayName']?.toString() ??
          json['DisplayName']?.toString() ??
          infoMap['displayName']?.toString() ??
          json['displayName']?.toString(),
      email:
          infoMap['Email']?.toString() ??
          json['Email']?.toString() ??
          infoMap['email']?.toString() ??
          json['email']?.toString() ??
          infoMap['Contact']?.toString() ??
          infoMap['contact']?.toString(),
      instruments: _toSkillList(
        infoMap['Instruments'] ??
            json['Instruments'] ??
            infoMap['instruments'] ??
            json['instruments'],
      ),
      styles: _toList(
        infoMap['Styles'] ??
            json['Styles'] ??
            infoMap['styles'] ??
            json['styles'],
      ),
      genres: _toList(
        infoMap['Genres'] ??
            json['Genres'] ??
            infoMap['genres'] ??
            json['genres'],
      ),
      level: (infoMap['Level'] ?? json['Level'] ?? infoMap['level'] ?? json['level'])?.toString(),
      location: (infoMap['Location'] ?? json['Location'] ?? infoMap['location'] ?? json['location'])?.toString(),
      publicLocation: CityLocation.fromJson(infoMap['PublicLocation'] ?? json['PublicLocation']),
      about: (infoMap['About'] ?? json['About'] ?? infoMap['about'] ?? json['about'])?.toString(),
      contact: (infoMap['Contact'] ?? json['Contact'] ?? infoMap['contact'] ?? json['contact'])?.toString(),
      history: (infoMap['History'] ?? json['History'] ?? infoMap['history'] ?? json['history'])?.toString(),
      projects: (infoMap['Projects'] ?? json['Projects'] ?? infoMap['projects'] ?? json['projects'])?.toString(),
      profilePictureUrl:
          (infoMap['ProfilePictureUrl'] ??
                  json['ProfilePictureUrl'] ??
                  infoMap['profilePictureUrl'] ??
                  json['profilePictureUrl'])
              ?.toString(),
      spotifyUrl: (infoMap['SpotifyUrl'] ?? json['SpotifyUrl'] ?? infoMap['spotifyUrl'] ?? json['spotifyUrl'])?.toString(),
      youtubeUrl: (infoMap['YoutubeUrl'] ?? json['YoutubeUrl'] ?? infoMap['youtubeUrl'] ?? json['youtubeUrl'])?.toString(),
      audioSnippetUrl: (infoMap['AudioSnippetUrl'] ??
              json['AudioSnippetUrl'] ??
              infoMap['audioSnippetUrl'] ??
              json['audioSnippetUrl'])
          ?.toString(),
      additionalSpotifyUrls: ProfileSocialService.decodeAdditional(infoMap['AdditionalSpotifyUrls']),
      additionalYoutubeUrls: ProfileSocialService.decodeAdditional(infoMap['AdditionalYoutubeUrls']),
      audioSnippetTitle: normalizeAudioSnippetTitle(infoMap['AudioSnippetTitle']),
      collabRoles: _toList(
        infoMap['CollabRoles'] ??
            json['CollabRoles'] ??
            infoMap['collabRoles'] ??
            json['collabRoles'],
      ),
      collabRemote: (infoMap['CollabRemote'] ?? json['CollabRemote'] ?? infoMap['collabRemote'] ?? json['collabRemote']) == true,
      collabBio: (infoMap['CollabBio'] ?? json['CollabBio'] ?? infoMap['collabBio'] ?? json['collabBio'])?.toString(),
      mainInstrument: (infoMap['MainInstrument'] ??
              json['MainInstrument'] ??
              infoMap['mainInstrument'] ??
              json['mainInstrument'])
          ?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'UserType': userType,
      'UserId': userId,
      'DisplayName': displayName,
      'Nickname': nickname,
      'Email': email,
      'Instruments': SecondarySkillsUtils.buildInstrumentsList(primarySkill, secondarySkills),
      'Styles': styles,
      'Genres': genres,
      'Level': level,
      'Location': location,
      'PublicLocation': publicLocation?.toJson(),
      'About': about,
      'Contact': contact,
      'History': history,
      'Projects': projects,
      'ProfilePictureUrl': profilePictureUrl,
      'SpotifyUrl': spotifyUrl,
      'YoutubeUrl': youtubeUrl,
      if (additionalSpotifyUrls != null) 'AdditionalSpotifyUrls': additionalSpotifyUrls,
      if (additionalYoutubeUrls != null) 'AdditionalYoutubeUrls': additionalYoutubeUrls,
      'AudioSnippetUrl': audioSnippetUrl,
      'AudioSnippetTitle': audioSnippetUrl?.trim().isNotEmpty == true
          ? normalizeAudioSnippetTitle(audioSnippetTitle)
          : null,
      'CollabRoles': collabRoles,
      'CollabRemote': collabRemote,
      'CollabBio': collabBio,
      'MainInstrument': mainInstrument,
    };
  }

  String get instrumentsStr => instruments.join(', ');
  String get stylesStr => styles.join(', ');
  bool get canMixMaster =>
      styles.contains('Mixing') || styles.contains('Mastering');

  /// Returns primary main skill parsed from mainInstrument or fallback to first instrument
  List<String> get mainSkills {
    List<String> result = [];
    if (mainInstrument != null && mainInstrument!.isNotEmpty) {
      final parsed = mainInstrument!
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final valid = parsed
          .where((item) => instruments.isEmpty || instruments.contains(item))
          .take(1)
          .toList();
      if (valid.isNotEmpty) result = valid;
    }
    if (result.isEmpty && instruments.isNotEmpty) {
      result = [instruments.first];
    }
    if (result.isEmpty && userType != null && userType!.isNotEmpty) {
      result = [userType!];
    }
    return result
        .where(
          (s) =>
              s != 'Browse Musicians' &&
              s != 'Browse Profiles' &&
              s != 'browse_musicians',
        )
        .toList();
  }

  /// Returns remaining selected instruments/skills excluding mainSkills.
  ///
  /// Normalized per REGISTRATION-SECONDARY-SKILLS-01: trimmed, placeholder-free,
  /// case-insensitively deduplicated, never containing the Primary Skill, and
  /// ordered by the user's selection. Legacy profiles without additional
  /// skills return an empty list.
  List<String> get secondarySkills {
    final mains = mainSkills;
    final raw = <String>[];
    if (mainInstrument != null && mainInstrument!.isNotEmpty) {
      raw.addAll(mainInstrument!.split(','));
    }
    raw.addAll(instruments);
    final excludedLower = mains.map((m) => m.trim().toLowerCase()).toSet();
    return SecondarySkillsUtils.normalize(
      raw,
      primarySkill: mains.isNotEmpty ? mains.first : null,
    ).where((s) => !excludedLower.contains(s.toLowerCase())).toList();
  }

  /// Complete skill set used for musician matching: Primary ∪ Secondary.
  ///
  /// Combines the legacy primary sources (`UserType`, `MainInstrument`) with
  /// the persisted `Instruments` list, deduplicated case-insensitively so a
  /// request matched by both primary and secondary skills is counted once.
  List<String> get matchingSkills {
    final raw = <String?>[
      userType,
      ...?mainInstrument?.split(','),
      ...instruments,
    ];
    return SecondarySkillsUtils.normalize(raw);
  }

  String get primarySkill =>
      mainSkills.isNotEmpty ? mainSkills.first : (mainInstrument?.split(',').first.trim() ?? userType ?? '');

  bool get hasSecondarySkills => secondarySkills.isNotEmpty;

  /// Single formatted string of main skills for headers and subtitles
  String get mainSkillsSubtitle {
    final skills = mainSkills;
    if (skills.isNotEmpty) {
      return skills.join(' • ');
    }
    if (userType != null &&
        userType!.isNotEmpty &&
        userType != 'Browse Musicians' &&
        userType != 'Browse Profiles' &&
        userType != 'browse_musicians') {
      return userType!;
    }
    return 'Musician';
  }

  static List<String> _toSkillList(dynamic value) {
    final Iterable<dynamic> raw;
    if (value is List) {
      raw = value;
    } else if (value is Map) {
      raw = value.values;
    } else if (value is String) {
      raw = value.split(',');
    } else {
      return const [];
    }
    return SecondarySkillsUtils.normalize(raw.whereType<String>());
  }

  static List<String> _toList(dynamic val) {
    if (val == null) return [];
    if (val is List) {
      return val
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (val is Map) {
      return val.values
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    final str = val.toString().trim();
    if (str.isEmpty) return [];
    if (str.contains(',')) {
      return str
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return [str];
  }
}
