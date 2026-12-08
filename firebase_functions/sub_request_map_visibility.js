const { HttpsError } = require('firebase-functions/v2/https');
const authority = require('./membership_authority');

function isOpenStaffingRequest(request) {
  if (!request) return false;
  const status = authority.normalize(request.Status ?? request.status ?? 'published');
  const mode = authority.normalize(request.NotificationMode ?? request.notificationMode);
  return ['published', 'open', 'active'].includes(status) && mode !== 'map_pin' &&
    (request.IsSelected ?? request.isSelected) !== true &&
    !(request.AssignedUserId ?? request.assignedUserId);
}

function mapVisibilityFields(request) {
  if (typeof request?.showOnMapView !== 'boolean') return {};
  return {
    showOnMapView: request.showOnMapView,
    mapVisibilityRevision: Number.isSafeInteger(request.mapVisibilityRevision)
      ? request.mapVisibilityRevision : 0,
  };
}

async function setMapVisibility(db, uid, data) {
  const { subRequestId, showOnMapView } = data;
  const allowed = ['action', 'subRequestId', 'showOnMapView'];
  if (typeof showOnMapView !== 'boolean' || Object.keys(data).some(key => !allowed.includes(key))) {
    throw new HttpsError('invalid-argument', 'Invalid map visibility update.');
  }
  authority.key(subRequestId, 'request ID');
  const ref = db.ref(`SubRequests/${subRequestId}`);
  const before = (await ref.get()).val();
  if (!isOpenStaffingRequest(before)) {
    throw new HttpsError('failed-precondition', 'This request is no longer open.');
  }
  const owner = await authority.authorizeRequest(db, uid, before);
  const sameAuthorization = row =>
    ['BandId','bandId','EventId','eventId','CreatorUserId','creatorUserId','UserId','userId','createdBy']
      .every(key => row[key] === before[key]);
  // Only update the preference. Retrying a failed projection sync keeps the
  // same revision, and concurrent edits get distinct, ordered revisions.
  const next = await ref.transaction(current => {
    if (current === null) return null;
    if (!isOpenStaffingRequest(current) || !sameAuthorization(current)) return undefined;
    const previous = mapVisibilityFields(current);
    if (previous.showOnMapView === showOnMapView) return current;
    return {
      ...current, showOnMapView,
      mapVisibilityRevision: (previous.mapVisibilityRevision ?? 0) + 1,
    };
  });
  if (!next.committed || !next.snapshot.exists()) {
    throw new HttpsError('failed-precondition', 'This request changed. Reopen it and try again.');
  }
  const fields = mapVisibilityFields(next.snapshot.val());
  const audience = (await db.ref(`subRequestAudience/${subRequestId}`).get()).val() || {};
  const copies = [
    `publicSubRequests/${subRequestId}`,
    `creatorSubRequestFeed/${owner.creatorId}/${subRequestId}`,
    ...Object.keys(audience).map(member => `userSubRequestFeed/${member}/${subRequestId}`),
  ];
  await Promise.all(copies.map(path => db.ref(path).transaction(current => {
    // Never recreate a removed row or overwrite a newer edit.
    if (current === null) return null;
    if ((current.mapVisibilityRevision ?? 0) > fields.mapVisibilityRevision) {
      return undefined;
    }
    return { ...current, ...fields };
  })));
  return { success: true };
}

module.exports = { mapVisibilityFields, setMapVisibility };
