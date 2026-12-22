'use strict';

const {createHash, randomUUID} = require('node:crypto');
const {HttpsError} = require('firebase-functions/v2/https');
const {bandKey, canonicalField, key, normalize} = require('./membership_authority');
const {validMember} = require('./band_membership_index');
const eventReadModels = require('./event_read_models');
const musicalRoles = new Set(require('./band_musical_roles.json'));

const prefix = 'self_event_sub_';
const closedStatuses = new Set([
  'cancelled', 'canceled', 'deleted', 'inactive', 'archived', 'finalized',
  'completed', 'complete', 'closed', 'removed', 'revoked', 'withdrawn',
]);
const memberRoles = new Set(['leader', 'admin', 'member', 'mod']);
const datePattern = /^\d{4}-\d{2}-\d{2}$/;
const timePattern = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
const legacyTimePattern =
  /^(\d{4}-\d{2}-\d{2})T((?:[01]\d|2[0-3]):[0-5]\d)(?::[0-5]\d(?:\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?$/i;
const record = value => value !== null && typeof value === 'object' && !Array.isArray(value);
const digest = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');
const requestIdFor = (bandId, eventId, uid, scheduleItemId) => prefix +
  digest(scheduleItemId == null ? [bandId, eventId, uid] : [bandId, eventId, uid, scheduleItemId]);
const reservedId = value => typeof value === 'string' && value.trim().startsWith(prefix);
const clean = value => typeof value === 'string' ? value.trim() : '';
const stableScheduleItemId = value => eventReadModels.key(value) &&
  value === value.trim() && !/^\d+$/.test(value);

function excluded(event, uid) {
  for (const list of [event.excludedMemberIds, event.ExcludedMemberIds]) {
    if (list == null) continue;
    if (Array.isArray(list)) {
      if (list.includes(uid)) return true;
    } else if (record(list)) {
      if ([true, 1, 'true'].includes(list[uid])) return true;
    } else {
      throw new HttpsError('failed-precondition', 'The Event participant list could not be verified.');
    }
  }
  return false;
}

function performance(event, scheduleItemId, allowLegacyScheduled) {
  const raw = event.rehearsals ?? event.Rehearsals;
  const items = raw == null ? [] : Array.isArray(raw) ? raw : record(raw) ? Object.values(raw) : null;
  const conflictingSchedules = event.rehearsals != null && event.Rehearsals != null &&
    !eventReadModels.equal(event.rehearsals, event.Rehearsals);
  if (!items || conflictingSchedules) {
    throw new HttpsError('failed-precondition', 'The saved Event schedule could not be verified.');
  }
  if (scheduleItemId != null) {
    // Positions supplied by the RSVP read model for old arrays are not IDs.
    const matches = items.filter(item => record(item) && clean(item.id) === scheduleItemId);
    if (matches.length !== 1 || matches[0].id !== scheduleItemId) {
      throw new HttpsError('failed-precondition', 'The selected performance is missing or its saved ID is ambiguous.');
    }
    return performanceDetails(matches[0], event.title);
  }
  if (items.length > 1 || (items.length && !allowLegacyScheduled) ||
      /multiple/i.test(clean(event.eventType))) {
    throw new HttpsError('failed-precondition',
      'Select a performance with its own saved ID.');
  }
  if (items.length) {
    const item = items[0];
    if (!record(item)) {
      throw new HttpsError('failed-precondition', 'The performance details could not be verified.');
    }
    return performanceDetails(item, event.title);
  }
  // The legacy event itself is the performance. Keep its saved wall time.
  const start = legacyTimePattern.exec(clean(event.startDateTime));
  const end = legacyTimePattern.exec(clean(event.endDateTime));
  if (!start || !end || start[1] !== end[1] || start[3] !== end[3]) {
    throw new HttpsError('failed-precondition', 'The legacy performance time could not be verified.');
  }
  return {
    title: clean(event.title),
    eventType: clean(event.eventType),
    date: start[1],
    startTime: start[2],
    endTime: end[2],
    venue: clean(event.venue),
    address: clean(event.location),
  };
}

function performanceDetails(item, eventTitle) {
  const performanceTitle = clean(item.title);
  return {
    title: performanceTitle || clean(eventTitle),
    performanceTitle,
    eventType: clean(item.type),
    date: clean(item.date),
    startTime: clean(item.startTime),
    endTime: clean(item.endTime),
    venue: clean(item.venue),
    address: clean(item.location),
  };
}

async function loadScope(db, rawBandId, rawEventId, rawUid, {
  scheduleItemId = null,
  allowLegacyScheduled = false,
} = {}) {
  const bandId = bandKey(rawBandId);
  const eventId = key(rawEventId, 'event ID');
  const uid = key(rawUid, 'caller ID');
  if (scheduleItemId != null && !stableScheduleItemId(scheduleItemId)) {
    throw new HttpsError('failed-precondition', 'The performance needs a stable saved ID.');
  }
  const band = db.ref('Bands/' + bandId);
  const [memberSnapshot, eventSnapshot, nameSnapshot] = await Promise.all([
    band.child('Members_band/' + uid).get(),
    band.child('Events/' + eventId).get(),
    band.child('Name').get(),
  ]);
  const member = memberSnapshot.val();
  const event = eventSnapshot.val();
  if (!validMember(member) ||
      ![member.Status, member.status].every(value => value == null || normalize(value) === 'active') ||
      !memberRoles.has(normalize(member.Role ?? member.role)) ||
      (member.Role != null && member.role != null && normalize(member.Role) !== normalize(member.role)) ||
      !record(event) || excluded(event, uid)) {
    throw new HttpsError('permission-denied', 'An active invitation for this Band Event is required.');
  }
  if (event.isLocked === true || event.IsLocked === true ||
      event.isFinalized === true || event.IsFinalized === true ||
      event.isActive === false || event.IsActive === false || event.isDeleted === true ||
      event.isCancelled === true || event.isCanceled === true ||
      [event.status, event.Status].some(value => closedStatuses.has(normalize(value)))) {
    throw new HttpsError('failed-precondition', 'This Event is no longer open for a substitute request.');
  }
  if (normalize(event.externalInvitees?.[uid]?.source) === 'subrequest') {
    throw new HttpsError('failed-precondition', 'Ask a Bandleader or admin to change an existing substitute assignment.');
  }
  const role = member.MusicalRole;
  if (!musicalRoles.has(role) || role === 'BANDLEADER') {
    throw new HttpsError('failed-precondition',
      'Your band membership needs a saved instrument or musical role for this Event.');
  }
  const bandName = clean(nameSnapshot.val());
  const {performanceTitle, ...details} = performance(event, scheduleItemId, allowLegacyScheduled);
  const dateMs = Date.parse(details.date + 'T00:00:00Z');
  if (!bandName || !details.title || !details.eventType || !details.address ||
      !datePattern.test(details.date) ||
      !timePattern.test(details.startTime) || !timePattern.test(details.endTime) ||
      details.startTime >= details.endTime || !Number.isFinite(dateMs) ||
      new Date(dateMs).toISOString().slice(0, 10) !== details.date) {
    throw new HttpsError('failed-precondition',
      'This performance needs a saved Event Type, date, start and end time, and address.');
  }
  // Wall times have no time zone. Reject dates that have already ended even
  // at the last possible UTC offset; the existing feeds handle local expiry.
  if (Date.parse(details.date + 'T' + details.endTime + ':00Z') + 12 * 3600000 <= Date.now()) {
    throw new HttpsError('failed-precondition', 'This Event has already ended.');
  }
  const requestId = requestIdFor(bandId, eventId, uid, scheduleItemId);
  const preview = {bandName, role, ...details};
  const stamp = digest([requestId, event.createdAt ?? null, preview]);
  return {bandId, eventId, uid, scheduleItemId, requestId, stamp, preview, performanceTitle};
}

function publicationSlot(scope) {
  const {requestId, bandId, eventId, uid, preview} = scope;
  return {
    subRequestId: requestId,
    slotId: requestId,
    bandId,
    eventId,
    ...(scope.scheduleItemId == null ? {} : {ScheduleItemId: scope.scheduleItemId}),
    ...(scope.scheduleItemId != null && scope.performanceTitle
      ? {ScheduleItemTitle: scope.performanceTitle} : {}),
    BandName: preview.bandName,
    EventTitle: preview.title,
    EventType: preview.eventType || null,
    RequestType: 'Substitute',
    Role: 'Substitute',
    VoicePart: preview.role,
    ReplacedMemberId: uid,
    OwnEventStamp: scope.stamp,
    Date: preview.date,
    StartTime: preview.startTime,
    EndTime: preview.endTime,
    Venue: preview.venue,
    Location: preview.address,
    SearchSource: 'search_all',
    LocationStatus: 'unresolved',
  };
}

// Managers may continue staffing after finalization. They use the same
// saved performance IDs, but never acquire a member's self-service binding.
function managerPerformance(event, request) {
  const id = canonicalField(request, 'ScheduleItemId', 'scheduleItemId');
  if (!stableScheduleItemId(id) || !record(event) ||
      event.isDeleted || event.isCancelled || event.isCanceled ||
      ['cancelled', 'canceled', 'deleted', 'removed'].includes(normalize(event.status ?? event.Status)) ||
      normalize(canonicalField(request, 'RequestType', 'requestType')) !== 'substitute') {
    throw new HttpsError('failed-precondition', 'A saved performance is required.');
  }
  const details = performance(event, id);
  const date = clean(canonicalField(request, 'Date', 'date')).split('T')[0];
  if (!datePattern.test(date) || date !== details.date.split('T')[0] ||
      !timePattern.test(details.startTime) || !timePattern.test(details.endTime) ||
      details.startTime !== canonicalField(request, 'StartTime', 'startTime') ||
      details.endTime !== canonicalField(request, 'EndTime', 'endTime')) {
    throw new HttpsError('failed-precondition', 'The performance time changed. Open the request again.');
  }
  return details;
}

function managerBinding(requestId, request) {
  const scheduleItemId = canonicalField(request, 'ScheduleItemId', 'scheduleItemId');
  if (scheduleItemId == null) return null;
  const slotId = canonicalField(request, 'SlotId', 'slotId');
  if (!stableScheduleItemId(scheduleItemId) || slotId !== requestId) {
    throw new HttpsError('failed-precondition', 'The original performance could not be verified.');
  }
  return {
    managerRequest: request,
    bandId: bandKey(canonicalField(request, 'BandId', 'bandId')),
    eventId: key(canonicalField(request, 'EventId', 'eventId'), 'event ID'),
    scheduleItemId, slotId,
    uid: canonicalField(request, 'ReplacedMemberId', 'replacedMemberId') ?? null,
    role: request.VoicePart,
  };
}

function binding(requestId, request) {
  if (!reservedId(requestId)) return managerBinding(requestId, request);
  const bandId = canonicalField(request, 'BandId', 'bandId');
  const eventId = canonicalField(request, 'EventId', 'eventId');
  const uid = canonicalField(request, 'CreatorUserId', 'creatorUserId');
  const replacedMemberId = canonicalField(request, 'ReplacedMemberId', 'replacedMemberId');
  const scheduleItemId = canonicalField(request, 'ScheduleItemId', 'scheduleItemId') ?? null;
  if (!bandId || !eventId || !uid || replacedMemberId !== uid ||
      (scheduleItemId != null && !stableScheduleItemId(scheduleItemId)) ||
      requestId !== requestIdFor(bandId, eventId, uid, scheduleItemId) ||
      canonicalField(request, 'SlotId', 'slotId') !== requestId ||
      typeof request.OwnEventStamp !== 'string' || !/^[a-f0-9]{64}$/.test(request.OwnEventStamp) ||
      !musicalRoles.has(request.VoicePart) || request.VoicePart === 'BANDLEADER') {
    throw new HttpsError('failed-precondition', 'The original Event place could not be verified.');
  }
  return {bandId, eventId, uid, scheduleItemId, slotId: requestId,
    role: request.VoicePart, stamp: request.OwnEventStamp};
}

async function currentPlace(db, place) {
  if (place.managerRequest) {
    const event = (await db.ref('Bands/' + place.bandId + '/Events/' + place.eventId).get()).val();
    return managerPerformance(event, place.managerRequest);
  }
  return loadScope(db, place.bandId, place.eventId, place.uid, {
    scheduleItemId: place.scheduleItemId,
    allowLegacyScheduled: place.scheduleItemId == null,
  });
}

async function verifiedCurrentPlace(db, place) {
  const scope = await currentPlace(db, place);
  if (!place.managerRequest && scope.stamp !== place.stamp) {
    throw new HttpsError('failed-precondition', 'The original Event place has changed.');
  }
  return scope;
}

function agreementPerformanceFields(place, request, verifiedTitle = '') {
  if (place?.scheduleItemId == null) return {};
  const title = clean(request.ScheduleItemTitle) || verifiedTitle;
  const payAmountMinor = request.PayAmountMinor ?? request.payAmountMinor;
  return {
    scheduleItemId: place.scheduleItemId,
    ...(title ? {eventTitle: title} : {}),
    ...(Number.isSafeInteger(payAmountMinor) && payAmountMinor >= 0 ? {payAmountMinor} : {}),
  };
}

async function canRepublish(db, place) {
  try {
    await verifiedCurrentPlace(db, place);
    return true;
  } catch (error) {
    if (['permission-denied', 'failed-precondition'].includes(error.code)) return false;
    throw error;
  }
}

function existingPublication(scope, value) {
  if (value == null) return false;
  if (value.ownEventPublicationClaim && !value.CreatorUserId) {
    throw new HttpsError('aborted', 'A request for this place is already being published.');
  }
  if (binding(scope.requestId, value).stamp !== scope.stamp) {
    throw new HttpsError('failed-precondition',
      'There is a request with older Event details. Ask a Bandleader or admin to review it.');
  }
  return true;
}

async function commitPublication(db, scope, updates) {
  const ref = db.ref('SubRequests/' + scope.requestId);
  const marker = randomUUID();
  // Claim the exact request just before the atomic fan-out. The temporary row
  // has no band, creator or audience, so clients cannot read or act on it.
  const claim = await ref.transaction(current =>
    current == null
      ? {ownEventPublicationClaim: marker, Status: 'draft', NotificationMode: 'grouped'}
      : undefined);
  if (!claim.committed) {
    if (existingPublication(scope, claim.snapshot.val())) return true;
    throw new HttpsError('aborted', 'The request could not be reserved. Try again.');
  }
  try {
    await db.ref().update(updates);
    return false;
  } catch (error) {
    // Never delete an already published canonical row after an unclear reply.
    await ref.transaction(current =>
      current?.ownEventPublicationClaim === marker ? null : undefined);
    throw error;
  }
}

module.exports = {
  managerPerformance, loadScope, publicationSlot, binding, reservedId, existingPublication, commitPublication,
  currentPlace, verifiedCurrentPlace, canRepublish, agreementPerformanceFields,
};
