import '../models/canonical_location.dart';
import '../models/sub_request.dart';

/// Preserves feed order so the existing active policy can deduplicate positions.
Iterable<SubRequest> manageRequestCandidates({
  required Iterable<SubRequest> ownRequests,
  required Iterable<SubRequest> visibleRequests,
  required String bandId,
}) sync* {
  yield* ownRequests.where((request) => request.bandId == bandId);
  yield* visibleRequests.where((request) => request.bandId == bandId);
}

/// Recruitment includes the canonical request type and older role-only rows.
bool isManageMemberRecruitment(SubRequest request) =>
    request.isNewMember || request.role == 'New Member' || request.role == 'Member';

String? manageRecruitmentCity(SubRequest request) {
  if (!isManageMemberRecruitment(request)) return null;
  final location = request.location?.trim() ?? '';
  if (request.locationPrecision == LocationPrecision.city && location.isNotEmpty) {
    return location;
  }
  final city = request.city?.trim() ?? '';
  return city.isEmpty ? null : city;
}
