import '../utils/band_membership_policy.dart';
import 'city_location.dart';
class Band {
  final String? id;
  final String? ensembleType;
  final String? name;
  final List<String> genres;
  final String? qualification;
  final String? rehearsalLocation;
  final String? rehearsalDayOfWeek;
  final String? rehearsalDate; // ISO string
  final String? rehearsalTime;
  final String? rehearsalStartTime;
  final String? rehearsalEndTime;
  final String? description;
  final String? about;
  final String? userRole;
  final String? location;
  final CityLocation? publicLocation;
  final String? rehearsalDateTime;
  final Map<String, BandMember> membersBand;
  final int? activeMemberCount;
  final List<String> styleBand;
  final String? style;
  final String? level;
  final String? address;
  // null omits the change on save, 0 explicitly withdraws permission.
  static const mapPermissionVersion = 1;
  final int? mapViewPermissionVersion;
  bool get hasMapPermission => mapViewPermissionVersion == mapPermissionVersion;
  final String? contact;
  final String? members;
  final String? history;
  final String? concertsProjects;

  Band({
    this.id,
    this.ensembleType,
    this.name,
    this.genres = const [],
    this.qualification,
    this.rehearsalLocation,
    this.rehearsalDayOfWeek,
    this.rehearsalDate,
    this.rehearsalTime,
    this.rehearsalStartTime,
    this.rehearsalEndTime,
    this.description,
    this.about,
    this.userRole,
    this.location,
    this.publicLocation,
    this.rehearsalDateTime,
    this.membersBand = const {},
    this.activeMemberCount,
    this.styleBand = const [],
    this.style,
    this.level,
    this.address,
    this.mapViewPermissionVersion,
    this.contact,
    this.members,
    this.history,
    this.concertsProjects,
  });

  factory Band.fromJson(Map<dynamic, dynamic> json, String keyId) {
    // Parse members
    final membersRaw = json['Members_band'];
    final Map<String, BandMember> parsedMembers = {};
    if (membersRaw is Map) {
      membersRaw.forEach((k, v) {
        if (v is Map) {
          parsedMembers[k.toString()] = BandMember.fromJson(v, k.toString());
        }
      });
    }

    final permission = json['MapViewPermission'];
    final version = permission is Map ? permission['version'] : null;
    return Band(
      mapViewPermissionVersion: version is int ? version : null,
      id: keyId,
      ensembleType: json['EnsembleType']?.toString(),
      name: json['Name']?.toString(),
      genres: _toList(json['Genres']),
      qualification: json['Qualification']?.toString(),
      rehearsalLocation: json['RehearsalLocation']?.toString(),
      rehearsalDayOfWeek: json['RehearsalDayOfWeek']?.toString(),
      rehearsalDate: json['RehearsalDate']?.toString(),
      rehearsalTime: json['RehearsalTime']?.toString(),
      rehearsalStartTime: json['RehearsalStartTime']?.toString(),
      rehearsalEndTime: json['RehearsalEndTime']?.toString(),
      description: json['Description']?.toString(),
      about: json['About']?.toString(),
      userRole: json['UserRole']?.toString(),
      location: json['Location']?.toString(),
      publicLocation: CityLocation.fromJson(json['PublicLocation']),
      rehearsalDateTime: json['RehearsalDateTime']?.toString(),
      membersBand: parsedMembers,
      styleBand: _toList(json['Style_band']),
      style: json['Style']?.toString(),
      level: json['Level']?.toString(),
      address: json['Address']?.toString(),
      contact: json['Contact']?.toString(),
      members: json['Members']?.toString(),
      history: json['History']?.toString(),
      concertsProjects: json['ConcertsProjects']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> membersMap = {};
    membersBand.forEach((k, v) {
      membersMap[k] = v.toJson();
    });

    return {
      'EnsembleType': ensembleType,
      'Name': name,
      'Genres': genres,
      'Qualification': qualification,
      'RehearsalLocation': rehearsalLocation,
      'RehearsalDayOfWeek': rehearsalDayOfWeek,
      'RehearsalDate': rehearsalDate,
      'RehearsalTime': rehearsalTime,
      'RehearsalStartTime': rehearsalStartTime,
      'RehearsalEndTime': rehearsalEndTime,
      'Description': description,
      'About': about,
      'UserRole': userRole,
      'Location': location,
      'PublicLocation': publicLocation?.toJson(),
      'RehearsalDateTime': rehearsalDateTime,
      'Members_band': membersMap,
      'Style_band': styleBand,
      'Style': style,
      'Level': level,
      'Address': address,
      if (mapViewPermissionVersion != null)
        'MapViewPermission': {'version': mapViewPermissionVersion},
      'Contact': contact,
      'Members': members,
      'History': history,
      'ConcertsProjects': concertsProjects,
    };
  }

  bool canUserEdit(String? userId) => BandMembershipPolicy.canStaff(this, userId);

  bool isUserLeader(String? userId) =>
      BandMembershipPolicy.isMember(this,userId) &&
      membersBand[userId]!.role?.trim().toLowerCase() == 'leader';

  static List<String> _toList(dynamic val) {
    if (val == null) return [];
    if (val is List) return val.map((e) => e.toString()).toList();
    if (val is Map) return val.values.map((e) => e.toString()).toList();
    return [val.toString()];
  }
}

class BandMember {
  final String? userId;
  final String? nickname;
  final String? role;
  final String? musicalRole;
  final String? status;

  BandMember({
    this.userId,
    this.nickname,
    this.role,
    this.musicalRole,
    this.status = 'active',
  });

  bool get isOnHold =>
      (status ?? '').toLowerCase() == 'on_hold' ||
      (status ?? '').toLowerCase() == 'temporarily_off' ||
      (status ?? '').toLowerCase() == 'inactive';

  bool get isActive => !isOnHold;

  factory BandMember.fromJson(Map<dynamic, dynamic> json, [String? userId]) {
    bool conflicts(String upper, String lower) => json[upper] != null && json[lower] != null &&
        json[upper].toString().trim().toLowerCase() != json[lower].toString().trim().toLowerCase();
    return BandMember(
      userId: userId,
      nickname: json['Nickname']?.toString() ?? json['nickname']?.toString(),
      role: conflicts('Role','role') ? null : json['Role']?.toString() ?? json['role']?.toString(),
      musicalRole: json['MusicalRole'] is String ? json['MusicalRole'] as String : null,
      status: conflicts('Status','status') ? 'unknown' : json['Status']?.toString() ?? json['status']?.toString() ?? 'active',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'Nickname': nickname,
      'Role': role,
      if (musicalRole != null) 'MusicalRole': musicalRole,
      'Status': status ?? 'active',
    };
  }
}
