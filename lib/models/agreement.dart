class Agreement {
  final String? choirLeaderId;
  final String? vocalistId;
  final String? voicePart;
  final String? date;
  final String? startTime;
  final String? endTime;
  final String? location;
  final String? venue;
  final String? additionalTerms;
  final String? bandName;
  final String? subRequestId;
  final int? payAmount;
  final int? payAmountMinor;
  final String? currency;

  // Rich snapshot fields
  final String? bandId;
  final String? requestGroupId;
  final String? eventId;
  final String? scheduleItemId;
  final String? eventTitle;
  final String? requestType;
  final String? eventType;
  final String? description;
  final String? payDetails;
  final String? choirLeaderName;
  final String? vocalistName;
  final String? status;
  bool get assignmentRevoked => status == 'assignment_revoked';
  final dynamic createdAt;

  Agreement({
    this.choirLeaderId,
    this.vocalistId,
    this.voicePart,
    this.date,
    this.startTime,
    this.endTime,
    this.location,
    this.venue,
    this.additionalTerms,
    this.bandName,
    this.subRequestId,
    this.payAmount,
    this.payAmountMinor,
    this.currency,
    this.bandId,
    this.requestGroupId,
    this.eventId,
    this.scheduleItemId,
    this.eventTitle,
    this.requestType,
    this.eventType,
    this.description,
    this.payDetails,
    this.choirLeaderName,
    this.vocalistName,
    this.status,
    this.createdAt,
  });

  factory Agreement.fromJson(Map<dynamic, dynamic> json) {
    // Older snapshots may contain both spellings with an empty value in one.
    String? savedText(List<String> keys) {
      for (final key in keys) {
        final value = json[key];
        if (value is String) {
          final text = value.trim();
          if (text.isNotEmpty && text.toLowerCase() != 'null') return text;
        }
      }
      return null;
    }

    int? savedAmount(Object? value) {
      if (value is num && value.isFinite) return value.toInt();
      return int.tryParse(value?.toString() ?? '');
    }

    return Agreement(
      choirLeaderId:
          json['ChoirLeaderId']?.toString() ??
          json['choirLeaderId']?.toString() ??
          json['CreatorId']?.toString() ??
          json['creatorId']?.toString(),
      vocalistId:
          json['VocalistId']?.toString() ??
          json['vocalistId']?.toString() ??
          json['ApplicantId']?.toString() ??
          json['applicantId']?.toString(),
      voicePart: savedText(const [
        'VoicePart', 'voicePart', 'Role', 'role', 'Instrument', 'instrument',
      ]),
      date: savedText(const ['Date', 'date']),
      startTime: savedText(const ['StartTime', 'startTime']),
      endTime: savedText(const ['EndTime', 'endTime']),
      location: savedText(const ['Location', 'location']),
      venue: savedText(const ['venue', 'Venue']),
      additionalTerms:
          json['AdditionalTerms']?.toString() ??
          json['additionalTerms']?.toString(),
      bandName: json['BandName']?.toString() ?? json['bandName']?.toString(),
      subRequestId:
          json['SubRequestId']?.toString() ?? json['subRequestId']?.toString(),
      payAmount: savedAmount(json['PayAmount'] ?? json['payAmount']),
      payAmountMinor: savedAmount(json['PayAmountMinor'] ?? json['payAmountMinor']),
      currency: json['Currency']?.toString() ?? json['currency']?.toString(),
      bandId: json['bandId']?.toString() ?? json['BandId']?.toString(),
      requestGroupId:
          json['requestGroupId']?.toString() ??
          json['RequestGroupId']?.toString(),
      eventId: json['eventId']?.toString() ?? json['EventId']?.toString(),
      scheduleItemId: savedText(const ['scheduleItemId', 'ScheduleItemId']),
      eventTitle: savedText(const ['eventTitle', 'EventTitle']),
      requestType: savedText(const ['requestType', 'RequestType']),
      eventType: savedText(const ['eventType', 'EventType']),
      description: savedText(const ['description', 'Description']),
      payDetails:
          json['payDetails']?.toString() ?? json['PayDetails']?.toString(),
      choirLeaderName:
          json['choirLeaderName']?.toString() ??
          json['ChoirLeaderName']?.toString() ??
          json['creatorName']?.toString(),
      vocalistName:
          json['vocalistName']?.toString() ??
          json['VocalistName']?.toString() ??
          json['applicantName']?.toString(),
      status: json['status']?.toString() ?? json['Status']?.toString(),
      createdAt: json['createdAt'] ?? json['CreatedAt'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      // Legacy PascalCase keys for backward compatibility
      'ChoirLeaderId': choirLeaderId,
      'VocalistId': vocalistId,
      'VoicePart': voicePart,
      'Date': date,
      'StartTime': startTime,
      'EndTime': endTime,
      'Location': location,
      'AdditionalTerms': additionalTerms,
      'BandName': bandName,
      if (subRequestId != null) 'SubRequestId': subRequestId,
      if (payAmount != null) 'PayAmount': payAmount,
      if (currency != null) 'Currency': currency,

      // CamelCase canonical keys
      'choirLeaderId': choirLeaderId,
      'vocalistId': vocalistId,
      'voicePart': voicePart,
      'date': date,
      'startTime': startTime,
      'endTime': endTime,
      'location': location,
      if (venue != null) 'venue': venue,
      'additionalTerms': additionalTerms,
      'bandName': bandName,
      if (subRequestId != null) 'subRequestId': subRequestId,
      if (payAmount != null) 'payAmount': payAmount,
      if (currency != null) 'currency': currency,
      if (bandId != null) 'bandId': bandId,
      if (requestGroupId != null) 'requestGroupId': requestGroupId,
      if (eventId != null) 'eventId': eventId,
      if (scheduleItemId != null) 'scheduleItemId': scheduleItemId,
      if (eventTitle != null) 'eventTitle': eventTitle,
      if (payAmountMinor != null) 'payAmountMinor': payAmountMinor,
      if (requestType != null) 'requestType': requestType,
      if (eventType != null) 'eventType': eventType,
      if (description != null) 'description': description,
      if (payDetails != null) 'payDetails': payDetails,
      if (choirLeaderName != null) 'choirLeaderName': choirLeaderName,
      if (vocalistName != null) 'vocalistName': vocalistName,
      if (status != null) 'status': status,
      if (createdAt != null) 'createdAt': createdAt,
    };
  }
}
