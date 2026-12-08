import '../models/agreement.dart';

String? conversationText(Object? value) {
  if (value is! String || value.trim().isEmpty) return null;
  return value.trim();
}

String? conversationType(Map row) =>
    (conversationText(row['conversationType']) ??
            conversationText(row['ConversationType']))
        ?.toLowerCase();

Agreement? conversationAgreement(Map row) {
  for (final value in [row['Agreement'], row['agreement']]) {
    if (value is Map && value.isNotEmpty) return Agreement.fromJson(value);
  }
  return null;
}

bool isAgreementThread(Map row) =>
    row['agreement'] is Agreement ||
    conversationType(row) == 'agreement' ||
    conversationAgreement(row) != null;

({String id, String? name})? agreementCounterpart(
  Agreement agreement,
  String? selfId,
) {
  final organizer = conversationText(agreement.choirLeaderId);
  final applicant = conversationText(agreement.vocalistId);
  if (organizer == null || applicant == null || organizer == applicant) {
    return null;
  }
  if (selfId == organizer) {
    return (id: applicant, name: conversationText(agreement.vocalistName));
  }
  if (selfId == applicant) {
    return (id: organizer, name: conversationText(agreement.choirLeaderName));
  }
  return null;
}

String? agreementBandName(Agreement agreement) {
  final name = conversationText(agreement.bandName);
  const placeholders = {
    'null',
    'n/a',
    'gig agreement',
    'band / project',
    'unknown band',
    'band',
  };
  return placeholders.contains(name?.toLowerCase()) ? null : name;
}

const messagesGroupType = 'messages_group';

bool isBandGroupThread(Map row) =>
    !isAgreementThread(row) && conversationType(row) == 'band_section';

bool isMessagesGroupThread(Map row) =>
    !isAgreementThread(row) && conversationType(row) == messagesGroupType;

bool isGroupThread(Map row) =>
    isBandGroupThread(row) || isMessagesGroupThread(row);

bool canOpenMessagesGroup(Map? row, String userId) {
  final participants = row?['participants'];
  return row != null &&
      isMessagesGroupThread(row) &&
      participants is Map &&
      participants[userId] == true;
}

bool canOpenBandGroup(Map? row, String bandId, String userId) {
  final participants = row?['participants'];
  return row != null &&
      isBandGroupThread(row) &&
      row['bandId'] == bandId &&
      participants is Map &&
      participants[userId] == true;
}

bool needsConversationMetadata(Map index) {
  final type = conversationType(index);
  return isAgreementThread(index) ||
      !const {'direct', 'band_section', 'session_chat'}.contains(type) ||
      (type == 'direct' && conversationText(index['otherUserId']) == null);
}

Map<String, dynamic> resolveConversationMetadata({
  required Map index,
  required String selfId,
  Map? canonical,
}) {
  final canonicalType = canonical == null ? null : conversationType(canonical);
  final agreement = canonical == null ? null : conversationAgreement(canonical);
  if (agreement != null ||
      canonicalType == 'agreement' ||
      isAgreementThread(index)) {
    return {
      'conversationType': 'agreement',
      'agreement': agreement,
      'otherUserId': agreement == null
          ? null
          : agreementCounterpart(agreement, selfId)?.id,
      'bandId':
          conversationText(agreement?.bandId) ??
          conversationText(canonical?['bandId']) ??
          conversationText(canonical?['BandId']),
    };
  }

  final type = canonicalType ?? conversationType(index);
  var counterpart = conversationText(index['otherUserId']);
  if (counterpart == null &&
      type != 'band_section' && type != messagesGroupType && type != 'session_chat') {
    final participants = canonical?['participants'];
    if (participants is Map && participants[selfId] == true) {
      final others = participants.entries
          .where((entry) => entry.key != selfId && entry.value == true)
          .map((entry) => conversationText(entry.key))
          .whereType<String>();
      counterpart = others.singleOrNull;
    }
  }
  return {
    'conversationType': type,
    'agreement': null,
    'otherUserId': counterpart,
    'bandId':
        conversationText(canonical?['bandId']) ??
        conversationText(canonical?['BandId']) ??
        conversationText(index['bandId']) ??
        conversationText(index['BandId']),
  };
}
