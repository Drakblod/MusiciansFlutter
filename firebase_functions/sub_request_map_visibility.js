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

const validPoint = (latitude, longitude) =>
  Number.isFinite(latitude) && Number.isFinite(longitude) &&
  Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180 &&
  (latitude !== 0 || longitude !== 0);

// Only a deliberate selection may override the city on the map. The
// underlying recruitment location and every list projection stay city-only.
function validateMemberPin(pin, city) {
  if (!pin || typeof pin !== 'object' || Array.isArray(pin) ||
      Object.keys(pin).some(k => !['city', 'latitude', 'longitude'].includes(k)) ||
      typeof city !== 'string' || !city.trim() || city !== pin.city ||
      !validPoint(pin.latitude, pin.longitude)) {
    throw new HttpsError('invalid-argument', 'Invalid recruitment map pin.');
  }
  return {city, latitude: pin.latitude, longitude: pin.longitude};
}

function memberMapFields(row) {
  if (row.showOnMapView !== true) return {};
  if (row.memberMapPin) return {memberPinRevision: row.mapVisibilityRevision ?? 0};
  return row.useBandMapAddress === true ? {useBandMapAddress: true} : {};
}

function isCityPoint(request) {
  return [request.LocationPrecision, request.locationPrecision]
    .some(value => authority.normalize(value) === 'city');
}

function exactStreetAddress(request, isNewMemberRequest) {
  if (isNewMemberRequest(request) || request.ScheduleItemId || request.scheduleItemId ||
      (isCityPoint(request) && request.mapAddressResolved !== true)) {
    return null;
  }
  const address = request.Location ?? request.location ?? request.Address ?? request.address;
  if (typeof address !== 'string' || /[\r\n]|:\/\/|\bwww\.|@/i.test(address)) return null;
  const street = address.split(',')[0].trim();
  return /\p{L}/u.test(street) && /(?:^|\s)\d{1,5}\p{L}?(?:\s|$)/u.test(street) &&
    !/^\d{3}\s?\d{2}\s+[\p{L}\p{M}\s.'-]+$/u.test(street) ? address.trim() : null;
}

function exactPoint(request) {
  if (isCityPoint(request)) return null;
  const latitude = request.Latitude ?? request.latitude;
  const longitude = request.Longitude ?? request.longitude;
  return validPoint(latitude, longitude) ? { latitude, longitude } : null;
}

function preserveExactPoint(previous, slot, isNewMemberRequest) {
  if (previous?.mapPinConfirmedByManager !== true || exactPoint(slot)) return slot;
  const address = exactStreetAddress(previous, isNewMemberRequest);
  const point = exactPoint(previous);
  if (!point || !address || address !== exactStreetAddress(slot, isNewMemberRequest)) return slot;
  return { ...slot, ...coordinateFields(point) };
}

function coordinateFields(point) {
  return {
    ...point, Latitude: point.latitude, Longitude: point.longitude,
    LocationPrecision: 'exact', locationPrecision: 'exact',
    LocationStatus: 'resolved', locationStatus: 'resolved',
    mapPinConfirmedByManager: true,
  };
}

async function setMapVisibility(db, uid, data, isNewMemberRequest) {
  const { subRequestId, showOnMapView, pin } = data;
  const allowed = ['action', 'subRequestId', 'showOnMapView', 'pin', 'memberMapPin'];
  const editingMemberPin = data.memberMapPin !== undefined;
  if (typeof showOnMapView !== 'boolean' || Object.keys(data).some(key => !allowed.includes(key))) {
    throw new HttpsError('invalid-argument', 'Invalid map visibility update.');
  }
  if (pin !== undefined && (!pin || typeof pin !== 'object' || Array.isArray(pin) ||
      Object.keys(pin).some(key => !['address', 'latitude', 'longitude'].includes(key)) ||
      typeof pin.address !== 'string' || !validPoint(pin.latitude, pin.longitude))) {
    throw new HttpsError('invalid-argument', 'Invalid map pin.');
  }
  authority.key(subRequestId, 'request ID');
  const ref = db.ref(`SubRequests/${subRequestId}`);
  const before = (await ref.get()).val();
  if (!isOpenStaffingRequest(before)) {
    throw new HttpsError('failed-precondition', 'This request is no longer open.');
  }
  const owner = await authority.authorizeRequest(db, uid, before);
  if (showOnMapView) await authority.requireMapPermission(db, owner.bandId);
  if (editingMemberPin && (!owner.bandId || !isNewMemberRequest(before) || !showOnMapView || pin)) {
    throw new HttpsError('invalid-argument', 'A visible band recruitment request is required.');
  }
  // An explicit null restores automatic placement. An omitted field only toggles visibility.
  const memberPin = editingMemberPin && data.memberMapPin !== null
    ? validateMemberPin(data.memberMapPin, before.City ?? before.city) : null;
  const sameAuthorization = row =>
    ['BandId','bandId','EventId','eventId','CreatorUserId','creatorUserId','UserId','userId','createdBy']
      .every(key => row[key] === before[key]);
  // A retry repairs projection copies at the same revision. Never replace a
  // previously confirmed point or reuse a selection after the address changed.
  const next = await ref.transaction(current => {
    if (current === null) return null;
    if (!isOpenStaffingRequest(current) || !sameAuthorization(current)) return undefined;
    const point = exactPoint(current);
    if (pin && (exactStreetAddress(current, isNewMemberRequest) !== pin.address ||
        (point && (point.latitude !== pin.latitude || point.longitude !== pin.longitude)))) {
      return undefined;
    }
    if (editingMemberPin && (!isNewMemberRequest(current) ||
        (current.City ?? current.city) !== (before.City ?? before.city))) return undefined;
    const savedPin = current.memberMapPin;
    const changed = editingMemberPin && (memberPin
      ? savedPin?.city !== memberPin.city || savedPin?.latitude !== memberPin.latitude ||
        savedPin?.longitude !== memberPin.longitude
      : !!savedPin);
    const previous = mapVisibilityFields(current);
    if (!changed && previous.showOnMapView === showOnMapView && (!pin || point)) return current;
    return {
      ...current, showOnMapView,
      ...(editingMemberPin ? {memberMapPin: memberPin} : {}),
      ...(pin && !point ? coordinateFields({ latitude: pin.latitude, longitude: pin.longitude }) : {}),
      mapVisibilityRevision: (previous.mapVisibilityRevision ?? 0) + 1,
    };
  });
  if (!next.committed || !next.snapshot.exists()) {
    throw new HttpsError('failed-precondition', 'This request changed. Reopen it and try again.');
  }
  const saved = next.snapshot.val();
  const fields = mapVisibilityFields(saved);
  const confirmedAddress = saved.mapPinConfirmedByManager === true
    ? exactStreetAddress(saved, isNewMemberRequest) : null;
  const point = confirmedAddress && exactPoint(saved);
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
    return {
      ...current, ...fields,
      ...(isNewMemberRequest(saved) ? {
        memberPinRevision: null, useBandMapAddress: null, ...memberMapFields(saved),
      } : {}),
      ...(point && exactStreetAddress(current, isNewMemberRequest) === confirmedAddress ? {
        ...point, locationPrecision: 'exact', locationStatus: 'resolved',
        Latitude: null, Longitude: null, LocationPrecision: null, LocationStatus: null,
      } : {}),
    };
  })));
  return { success: true };
}

module.exports = {
  mapVisibilityFields, preserveExactPoint, setMapVisibility,
  validateMemberPin, memberMapFields, isOpenStaffingRequest,
};
