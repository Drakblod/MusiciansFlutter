class EventResponse {
  final String
  status; // 'YES', 'NO', 'UNCERTAIN' (legacy: 'attending', 'declined', 'maybe')
  final DateTime timestamp;
  final String? comment;
  final String? uncertainReason;

  EventResponse({
    required this.status,
    required this.timestamp,
    this.comment,
    this.uncertainReason,
  });

  factory EventResponse.fromJson(Map<dynamic, dynamic> json) {
    return EventResponse(
      status: json['status']?.toString() ?? 'NO',
      timestamp: json['timestamp'] != null
          ? DateTime.tryParse(json['timestamp'].toString()) ?? DateTime.now()
          : DateTime.now(),
      comment: json['comment']?.toString(),
      uncertainReason: json['uncertainReason']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'status': status,
      'timestamp': timestamp.toUtc().toIso8601String(),
      if (comment != null) 'comment': comment,
      if (uncertainReason != null) 'uncertainReason': uncertainReason,
    };
  }
}

class ExternalInvitee {
  final String userId;
  final String status; // 'pending', 'attending', 'maybe', 'declined'
  final String? instrument;
  final int invitedAt; // epoch millis
  final String? source; // e.g. 'subRequest'
  final String? subRequestId;
  final String? displayName;
  final String? comment;

  ExternalInvitee({
    required this.userId,
    required this.status,
    this.instrument,
    required this.invitedAt,
    this.source,
    this.subRequestId,
    this.displayName,
    this.comment,
  });

  factory ExternalInvitee.fromJson(Map<dynamic, dynamic> json, String userId) {
    return ExternalInvitee(
      userId: userId,
      status: json['status']?.toString() ?? 'pending',
      instrument: json['instrument']?.toString(),
      invitedAt: json['invitedAt'] is int
          ? json['invitedAt'] as int
          : int.tryParse(json['invitedAt']?.toString() ?? '') ??
                DateTime.now().millisecondsSinceEpoch,
      source: json['source']?.toString(),
      subRequestId: json['subRequestId']?.toString(),
      displayName: json['displayName']?.toString(),
      comment: json['comment']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'status': status,
      'instrument': instrument,
      'invitedAt': invitedAt,
      'source': source,
      'subRequestId': subRequestId,
      'displayName': displayName,
      if (comment != null) 'comment': comment,
    };
  }
}enum EventResponseStatus {
  yes,
  no,
  uncertain,
  noAnswer,
}

EventResponseStatus classifyEventResponse(String? rawStatus) {
  if (rawStatus == null || rawStatus.trim().isEmpty) {
    return EventResponseStatus.noAnswer;
  }
  final s = rawStatus.trim().toLowerCase();
  if (s == 'yes' || s == 'attending') {
    return EventResponseStatus.yes;
  }
  if (s == 'no' || s == 'declined') {
    return EventResponseStatus.no;
  }
  if (s == 'uncertain' || s == 'maybe') {
    return EventResponseStatus.uncertain;
  }
  return EventResponseStatus.noAnswer;
}

class SubstituteAssignment {
  final String slotId;
  final String? subRequestId;
  final String? scheduleItemId;
  final String assignedUserId;
  final String? assignedUserName;
  final String? instrument;
  final String? replacedMemberId;
  final String? replacedMemberName;
  final String status;
  final int? assignedAt;
  final String? assignedBy;

  SubstituteAssignment({
    required this.slotId,
    this.subRequestId,
    this.scheduleItemId,
    required this.assignedUserId,
    this.assignedUserName,
    this.instrument,
    this.replacedMemberId,
    this.replacedMemberName,
    required this.status,
    this.assignedAt,
    this.assignedBy,
  });

  factory SubstituteAssignment.fromJson(Map<dynamic, dynamic> json, String slotId) {
    return SubstituteAssignment(
      slotId: json['slotId']?.toString() ?? slotId,
      subRequestId: json['subRequestId']?.toString(),
      scheduleItemId: json['scheduleItemId'] as String?,
      assignedUserId: json['assignedUserId']?.toString() ?? '',
      assignedUserName: json['assignedUserName']?.toString(),
      instrument: json['instrument']?.toString(),
      replacedMemberId: json['replacedMemberId']?.toString(),
      replacedMemberName: json['replacedMemberName']?.toString(),
      status: json['status']?.toString() ?? 'assigned',
      assignedAt: json['assignedAt'] is int
          ? json['assignedAt'] as int
          : int.tryParse(json['assignedAt']?.toString() ?? ''),
      assignedBy: json['assignedBy']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'slotId': slotId,
      if (subRequestId != null) 'subRequestId': subRequestId,
      if (scheduleItemId != null) 'scheduleItemId': scheduleItemId,
      'assignedUserId': assignedUserId,
      if (assignedUserName != null) 'assignedUserName': assignedUserName,
      if (instrument != null) 'instrument': instrument,
      if (replacedMemberId != null) 'replacedMemberId': replacedMemberId,
      if (replacedMemberName != null) 'replacedMemberName': replacedMemberName,
      'status': status,
      if (assignedAt != null) 'assignedAt': assignedAt,
      if (assignedBy != null) 'assignedBy': assignedBy,
    };
  }

  bool get isConfirmedAssignment {
    final uid = assignedUserId.trim();
    if (uid.isEmpty) return false;
    final s = status.trim().toLowerCase();
    if (s == 'revoked' ||
        s == 'cancelled' ||
        s == 'canceled' ||
        s == 'unassigned' ||
        s == 'published' ||
        s == 'draft' ||
        s == 'open' ||
        s == 'accepted' ||
        s == 'selected' ||
        s == 'favorite' ||
        s == 'applicant') {
      return false;
    }
    return s == 'assigned' || s == 'filled';
  }
}

class EventRehearsal {
  static const List<String> standardSessionTypes = [
    'Rehearsal',
    'Concert',
    'Tour',
    'Festival',
    'Club Gig',
    'Show',
    'Private Event',
    'Other',
  ];

  static const List<String> gigTypes = standardSessionTypes;
  static const List<String> sessionTypes = standardSessionTypes;

  final String id;
  final String title; // Sub-event custom title/name
  final String date; // 'YYYY-MM-DD' or ISO-8601 string
  final String startTime; // 'HH:mm'
  final String endTime; // 'HH:mm'
  final String location;
  final String venue;
  final String description;
  final String type; // e.g. 'Rehearsal', 'Club gig', 'Show', 'Tour', etc.
  final double? latitude;
  final double? longitude;
  final String? locationPrecision;
  final String? city;
  final String? placeId;
  final String? locationStatus;

  EventRehearsal({
    required this.id,
    this.title = '',
    required this.date,
    required this.startTime,
    required this.endTime,
    this.location = '',
    this.venue = '',
    this.description = '',
    this.type = 'Rehearsal',
    this.latitude,
    this.longitude,
    this.locationPrecision,
    this.city,
    this.placeId,
    this.locationStatus,
  });

  factory EventRehearsal.fromJson(Map<dynamic, dynamic> json, [String? id]) {
    return EventRehearsal(
      id: json['id']?.toString() ?? id ?? '',
      title: json['title']?.toString() ?? json['name']?.toString() ?? '',
      date: json['date']?.toString() ?? '',
      startTime: json['startTime']?.toString() ?? '',
      endTime: json['endTime']?.toString() ?? '',
      location: json['location']?.toString() ?? '',
      venue: json['venue'] is String ? json['venue'] as String : '',
      description: json['description']?.toString() ?? '',
      type: json['type']?.toString() ?? 'Rehearsal',
      latitude: (json['latitude'] ?? json['Latitude']) is num ? ((json['latitude'] ?? json['Latitude']) as num).toDouble() : double.tryParse((json['latitude'] ?? json['Latitude'])?.toString() ?? ''),
      longitude: (json['longitude'] ?? json['Longitude']) is num ? ((json['longitude'] ?? json['Longitude']) as num).toDouble() : double.tryParse((json['longitude'] ?? json['Longitude'])?.toString() ?? ''),
      locationPrecision: json['locationPrecision']?.toString() ?? json['LocationPrecision']?.toString(),
      city: json['city']?.toString() ?? json['City']?.toString(),
      placeId: json['placeId']?.toString(),
      locationStatus: json['locationStatus']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      if (title.isNotEmpty) 'title': title,
      'date': date,
      'startTime': startTime,
      'endTime': endTime,
      'type': type,
      if (location.isNotEmpty) 'location': location,
      if (venue.isNotEmpty) 'venue': venue,
      if (description.isNotEmpty) 'description': description,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (locationPrecision != null) 'locationPrecision': locationPrecision,
      if (city != null && city!.isNotEmpty) 'city': city,
      if (placeId != null && placeId!.isNotEmpty) 'placeId': placeId,
      if (locationStatus != null && locationStatus!.isNotEmpty) 'locationStatus': locationStatus,
    };
  }

  EventRehearsal copyWith({
    String? id,
    String? title,
    String? date,
    String? startTime,
    String? endTime,
    String? location,
    String? venue,
    String? description,
    String? type,
    double? latitude,
    double? longitude,
    String? locationPrecision,
    String? city,
    String? placeId,
    String? locationStatus,
  }) {
    return EventRehearsal(
      id: id ?? this.id,
      title: title ?? this.title,
      date: date ?? this.date,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      location: location ?? this.location,
      venue: venue ?? this.venue,
      description: description ?? this.description,
      type: type ?? this.type,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      locationPrecision: locationPrecision ?? this.locationPrecision,
      city: city ?? this.city,
      placeId: placeId ?? this.placeId,
      locationStatus: locationStatus ?? this.locationStatus,
    );
  }
}

typedef EventSession = EventRehearsal;


/// One amount for the entire schedule, independent of substitute agreements.
class BandEventPayment {
  const BandEventPayment({required this.amount, this.details = ''});

  final int amount;
  final String details;

  static BandEventPayment? fromJson(Object? value) {
    if (value is! Map || value['currency'] != 'SEK') return null;
    final amount = value['amount'];
    if (amount is! int || amount <= 0 || amount > 999999999) return null;
    final details = value['details'];
    return BandEventPayment(
      amount: amount,
      details: details is String ? details.trim() : '',
    );
  }

  Map<String, dynamic> toJson() => {
    'amount': amount,
    'currency': 'SEK',
    if (details.trim().isNotEmpty) 'details': details.trim(),
  };
}

class BandEvent {
  /// Standard active creation choices for newly created events in owner-approved order.
  static const List<String> standardEventTypes = [
    'Rehearsal',
    'Concert',
    'Tour',
    'Festival',
    'Club Gig',
    'Show',
    'Private Event',
    'Other',
  ];

  final String? id;
  final String title;
  final String description;
  /// Active creation choices: 'Rehearsal', 'Concert', 'Club gig', 'Private Event', 'Tour', 'Show', 'Other'.
  /// Legacy values: 'Recording Session', 'Meeting', 'Gig', 'Event'.
  final String eventType;
  final String location;
  final String venue;
  final String startDateTime; // ISO 8601 string
  final String endDateTime; // ISO 8601 string
  final String additionalNotes;
  final BandEventPayment? payment;
  final String createdBy;
  final int createdAt; // epoch millis
  final int updatedAt; // epoch millis
  final bool requireResponse;
  final Map<String, EventResponse> responses;
  final bool isLocked;
  final int? lockedAt;
  final String? lockedBy;
  final bool creatorThresholdNotified;
  final bool sentReminder24h;
  final bool sentReminder48h;
  final bool sentReminder72h;
  final bool sentReminder84h;
  final Map<String, ExternalInvitee> externalInvitees;
  final Map<String, SubstituteAssignment> substituteAssignments;
  final int? rsvpDeadline; // epoch millis
  static const stagedRsvpTimeline = '48h-72h-84h-v1';
  static const shortTimelines = {
    20: '10m-15m-20m-v1',
    40: '20m-30m-40m-v1',
  };
  final String? rsvpTimeline;
  int? get shortRsvpMinutes {
    for (final entry in shortTimelines.entries) {
      if (entry.value == rsvpTimeline) return entry.key;
    }
    return null;
  }

  bool get hasRsvpTimeline =>
      rsvpTimeline == stagedRsvpTimeline || shortRsvpMinutes != null;

  final int? reminderIntervalHours; // e.g. 24, 48, 72
  final String? temporaryRoomId;
  final String? parentEventId;
  final int? subEventSequence;
  final List<EventRehearsal> rehearsals;
  final Map<String, Map<String, EventResponse>> scheduleResponses;
  final List<String> excludedMemberIds;
  final double? latitude;
  final double? longitude;
  final String locationPrecision;
  final String? city;
  final String? placeId;
  final String? locationStatus;

  BandEvent({
    this.id,
    required this.title,
    required this.description,
    this.eventType = 'Event',
    required this.location,
    this.venue = '',
    required this.startDateTime,
    required this.endDateTime,
    required this.additionalNotes,
    this.payment,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
    required this.requireResponse,
    this.responses = const {},
    this.isLocked = false,
    this.lockedAt,
    this.lockedBy,
    this.creatorThresholdNotified = false,
    this.sentReminder24h = false,
    this.sentReminder48h = false,
    this.sentReminder72h = false,
    this.sentReminder84h = false,
    this.externalInvitees = const {},
    this.substituteAssignments = const {},
    this.rsvpDeadline,
    this.reminderIntervalHours,
    this.rsvpTimeline,
    this.temporaryRoomId,
    this.parentEventId,
    this.subEventSequence,
    this.rehearsals = const [],
    this.scheduleResponses = const {},
    this.excludedMemberIds = const [],
    this.latitude,
    this.longitude,
    this.locationPrecision = 'exact',
    this.city,
    this.placeId,
    this.locationStatus,
  });

  /// Robust parsed start DateTime for strict chronological sorting across the app.
  DateTime get parsedStartDateTime {
    final parsed = DateTime.tryParse(startDateTime);
    if (parsed != null) return parsed.toLocal();
    if (rehearsals.isNotEmpty) {
      for (final reh in rehearsals) {
        if (reh.date.isNotEmpty) {
          final timeStr = reh.startTime.isNotEmpty ? reh.startTime : '00:00:00';
          final rehParsed = DateTime.tryParse('${reh.date}T$timeStr');
          if (rehParsed != null) return rehParsed.toLocal();
          final dateOnly = DateTime.tryParse(reh.date);
          if (dateOnly != null) return dateOnly.toLocal();
        }
      }
    }
    if (createdAt > 0) {
      return DateTime.fromMillisecondsSinceEpoch(createdAt).toLocal();
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  factory BandEvent.fromJson(Map<dynamic, dynamic> json, String keyId) {
    final Map<String, EventResponse> parsedResponses = {};
    final responsesRaw = json['Responses'];
    if (responsesRaw is Map) {
      responsesRaw.forEach((k, v) {
        if (v is Map) {
          parsedResponses[k.toString()] = EventResponse.fromJson(v);
        }
      });
    }

    final Map<String, ExternalInvitee> parsedExternalInvitees = {};
    final externalInviteesRaw = json['externalInvitees'];
    if (externalInviteesRaw is Map) {
      externalInviteesRaw.forEach((k, v) {
        if (v is Map) {
          parsedExternalInvitees[k.toString()] = ExternalInvitee.fromJson(
            v,
            k.toString(),
          );
        }
      });
    }

    final Map<String, SubstituteAssignment> parsedSubstituteAssignments = {};
    for (final field in ['substituteAssignments', 'scheduleSubstituteAssignments']) {
      final raw = json[field];
      if (raw is! Map) continue;
      raw.forEach((key, value) {
        if (value is! Map) return;
        if (value['scheduleItemId'] != null && value['scheduleItemId'] is! String) return;
        if (field == 'scheduleSubstituteAssignments' && value['scheduleItemId'] == null) return;
        final slotId = key.toString();
        parsedSubstituteAssignments.putIfAbsent(
          slotId, () => SubstituteAssignment.fromJson(value, slotId),
        );
      });
    }

    final List<EventRehearsal> parsedRehearsals = [];
    final rehearsalsRaw = json['rehearsals'] ?? json['Rehearsals'];
    if (rehearsalsRaw is List) {
      for (final item in rehearsalsRaw) {
        if (item is Map) {
          parsedRehearsals.add(EventRehearsal.fromJson(item));
        }
      }
    } else if (rehearsalsRaw is Map) {
      rehearsalsRaw.forEach((k, v) {
        if (v is Map) {
          parsedRehearsals.add(EventRehearsal.fromJson(v, k.toString()));
        }
      });
    }

    final Map<String, Map<String, EventResponse>> parsedScheduleResponses = {};
    final scheduleResponsesRaw = json['ScheduleResponses'] ?? json['scheduleResponses'];
    if (scheduleResponsesRaw is Map) {
      scheduleResponsesRaw.forEach((scheduleId, userResponsesMap) {
        if (userResponsesMap is Map) {
          final Map<String, EventResponse> userMap = {};
          userResponsesMap.forEach((uid, respVal) {
            if (respVal is Map) {
              userMap[uid.toString()] = EventResponse.fromJson(respVal);
            }
          });
          parsedScheduleResponses[scheduleId.toString()] = userMap;
        }
      });
    }

    final List<String> parsedExcludedMemberIds = [];
    final excludedRaw = json['excludedMemberIds'] ?? json['ExcludedMemberIds'];
    if (excludedRaw is List) {
      for (final item in excludedRaw) {
        if (item != null) {
          parsedExcludedMemberIds.add(item.toString());
        }
      }
    } else if (excludedRaw is Map) {
      excludedRaw.forEach((k, v) {
        if (v == true || v == 1 || v == 'true') {
          parsedExcludedMemberIds.add(k.toString());
        } else if (v is String && v.isNotEmpty) {
          parsedExcludedMemberIds.add(v);
        }
      });
    }

    return BandEvent(
      id: keyId,
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      eventType: json['eventType']?.toString() ?? 'Event',
      location: json['location']?.toString() ?? '',
      venue: json['venue'] is String ? json['venue'] as String : '',
      startDateTime: json['startDateTime']?.toString() ?? '',
      endDateTime: json['endDateTime']?.toString() ?? '',
      additionalNotes: json['additionalNotes']?.toString() ?? '',
      payment: BandEventPayment.fromJson(json['payment']),
      createdBy: json['createdBy']?.toString() ?? '',
      createdAt: json['createdAt'] is int
          ? json['createdAt'] as int
          : int.tryParse(json['createdAt']?.toString() ?? '') ?? 0,
      updatedAt: json['updatedAt'] is int
          ? json['updatedAt'] as int
          : int.tryParse(json['updatedAt']?.toString() ?? '') ?? 0,
      requireResponse: json['requireResponse'] == true,
      responses: parsedResponses,
      isLocked: json['isLocked'] == true,
      lockedAt: json['lockedAt'] is int
          ? json['lockedAt'] as int
          : int.tryParse(json['lockedAt']?.toString() ?? ''),
      lockedBy: json['lockedBy']?.toString(),
      creatorThresholdNotified: json['creatorThresholdNotified'] == true,
      sentReminder24h: json['sentReminder24h'] == true,
      sentReminder48h: json['sentReminder48h'] == true,
      sentReminder72h: json['sentReminder72h'] == true,
      sentReminder84h: json['sentReminder84h'] == true,
      externalInvitees: parsedExternalInvitees,
      substituteAssignments: parsedSubstituteAssignments,
      rsvpDeadline: json['rsvpDeadline'] is int
          ? json['rsvpDeadline'] as int
          : int.tryParse(json['rsvpDeadline']?.toString() ?? ''),
      rsvpTimeline: json['rsvpTimeline'] == stagedRsvpTimeline ||
              shortTimelines.containsValue(json['rsvpTimeline'])
          ? json['rsvpTimeline'] as String
          : null,
      reminderIntervalHours: json['reminderIntervalHours'] is int
          ? json['reminderIntervalHours'] as int
          : int.tryParse(json['reminderIntervalHours']?.toString() ?? ''),
      temporaryRoomId: json['temporaryRoomId']?.toString(),
      parentEventId: json['parentEventId']?.toString(),
      subEventSequence: json['subEventSequence'] is int
          ? json['subEventSequence'] as int
          : int.tryParse(json['subEventSequence']?.toString() ?? ''),
      rehearsals: parsedRehearsals,
      scheduleResponses: parsedScheduleResponses,
      excludedMemberIds: parsedExcludedMemberIds,
      latitude: (json['latitude'] ?? json['Latitude']) is num ? ((json['latitude'] ?? json['Latitude']) as num).toDouble() : double.tryParse((json['latitude'] ?? json['Latitude'])?.toString() ?? ''),
      longitude: (json['longitude'] ?? json['Longitude']) is num ? ((json['longitude'] ?? json['Longitude']) as num).toDouble() : double.tryParse((json['longitude'] ?? json['Longitude'])?.toString() ?? ''),
      locationPrecision: json['locationPrecision']?.toString() ?? json['LocationPrecision']?.toString() ?? 'exact',
      city: json['city']?.toString() ?? json['City']?.toString(),
      placeId: json['placeId']?.toString(),
      locationStatus: json['locationStatus']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> responsesMap = {};
    responses.forEach((k, v) {
      responsesMap[k] = v.toJson();
    });

    final Map<String, dynamic> externalInviteesMap = {};
    externalInvitees.forEach((k, v) {
      externalInviteesMap[k] = v.toJson();
    });

    final Map<String, dynamic> subAssignmentsMap = {};
    substituteAssignments.forEach((k, v) {
      subAssignmentsMap[k] = v.toJson();
    });

    final List<Map<String, dynamic>> rehearsalsList =
        rehearsals.map((r) => r.toJson()).toList();

    final Map<String, dynamic> scheduleResponsesMap = {};
    scheduleResponses.forEach((schedId, userMap) {
      final Map<String, dynamic> innerMap = {};
      userMap.forEach((uid, resp) {
        innerMap[uid] = resp.toJson();
      });
      if (innerMap.isNotEmpty) {
        scheduleResponsesMap[schedId] = innerMap;
      }
    });

    return {
      'title': title,
      'description': description,
      'eventType': eventType,
      'location': location,
      if (venue.isNotEmpty) 'venue': venue,
      'startDateTime': startDateTime,
      'endDateTime': endDateTime,
      'additionalNotes': additionalNotes,
      if (payment != null) 'payment': payment!.toJson(),
      'createdBy': createdBy,
      'createdAt': createdAt,
      'updatedAt': updatedAt,
      'requireResponse': requireResponse,
      'Responses': responsesMap,
      'isLocked': isLocked,
      'lockedAt': lockedAt,
      'lockedBy': lockedBy,
      'creatorThresholdNotified': creatorThresholdNotified,
      'sentReminder24h': sentReminder24h,
      'sentReminder48h': sentReminder48h,
      'sentReminder72h': sentReminder72h,
      'sentReminder84h': sentReminder84h,
      'externalInvitees': externalInviteesMap,
      if (subAssignmentsMap.isNotEmpty) 'substituteAssignments': subAssignmentsMap,
      if (rehearsalsList.isNotEmpty) 'rehearsals': rehearsalsList,
      if (scheduleResponsesMap.isNotEmpty) 'ScheduleResponses': scheduleResponsesMap,
      if (excludedMemberIds.isNotEmpty) 'excludedMemberIds': excludedMemberIds,
      if (rsvpDeadline != null) 'rsvpDeadline': rsvpDeadline,
      if (rsvpTimeline != null) 'rsvpTimeline': rsvpTimeline,
      if (reminderIntervalHours != null)
        'reminderIntervalHours': reminderIntervalHours,
      if (temporaryRoomId != null) 'temporaryRoomId': temporaryRoomId,
      if (parentEventId != null) 'parentEventId': parentEventId,
      if (subEventSequence != null) 'subEventSequence': subEventSequence,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      'locationPrecision': locationPrecision,
      if (city != null && city!.isNotEmpty) 'city': city,
      if (placeId != null && placeId!.isNotEmpty) 'placeId': placeId,
      if (locationStatus != null && locationStatus!.isNotEmpty) 'locationStatus': locationStatus,
    };
  }
}
