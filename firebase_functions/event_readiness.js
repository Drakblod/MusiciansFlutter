'use strict';

const { createHash } = require('node:crypto');
const { isDeepStrictEqual } = require('node:util');
const { validMember } = require('./band_membership_index');
const { bandKey, manager, normalize } = require('./membership_authority');
const { excludedIds, key, verifiedAssignments, manualInvite } = require('./event_read_models');
const { canonicalField } = require('./membership_authority');
const { stagedRsvpTimeline } = require('./rsvp_deadline');

const type = 'event_ready_to_finalize';
const responses = new Set(['yes', 'no', 'maybe', 'uncertain', 'attending', 'declined']);
const inactive = new Set(['cancelled', 'canceled', 'deleted', 'inactive', 'archived',
  'finalized', 'completed', 'complete', 'closed', 'removed', 'revoked', 'withdrawn']);
// A hold pauses RSVP obligations while preserving canonical band access.
const eligibleMember = member => validMember(member) &&
  [member.Status, member.status].every(status => status == null || normalize(status) === 'active');

function eventCanFinalize(event) {
  return !!event && event.isLocked !== true && event.isActive !== false && event.IsActive !== false &&
    event.isFinalized !== true && event.IsFinalized !== true &&
    event.isCancelled !== true && event.isCanceled !== true && event.isDeleted !== true &&
    ![event.Status, event.status].some(status => inactive.has(normalize(status)));
}

function eventIsOpen(event, now) {
  if (!eventCanFinalize(event) || event.requireResponse === false) return false;
  const end = event.endDateTime || event.startDateTime;
  if (typeof end !== 'string' || !/^\d{4}-\d\d-\d\dT/.test(end)) return false;
  // Legacy wall-clock values have no authoritative time zone. Once an event
  // could have ended anywhere, do not advertise it as ready to finalize.
  const zoned = /(?:Z|[+-]\d\d:?\d\d)$/i.test(end);
  const boundary = Date.parse(zoned ? end : `${end}Z`) - (zoned ? 0 : 14 * 3_600_000);
  return boundary > now;
}

function eligibleGuest(invite) {
  return ['manual', 'direct'].includes(normalize(invite?.source)) &&
    invite.isActive !== false && !inactive.has(normalize(invite.status));
}

const answered = response => responses.has(normalize(response?.status));

function scheduleObligations(event) {
  const raw = event.rehearsals ?? event.Rehearsals;
  const items = raw && typeof raw === 'object' ? Object.values(raw).filter(Boolean) : [];
  const counts = new Map();
  for (const item of items) {
    if (key(item.id) && item.id.trim()) counts.set(item.id, (counts.get(item.id) || 0) + 1);
  }
  return { hasSchedule: items.length > 0, ids: [...counts].filter(([, n]) => n === 1).map(([id]) => id) };
}

function eligible(event, members, uid) {
  return key(uid) && !excludedIds(event).includes(uid) &&
    (eligibleMember(members?.[uid]) ||
      (manualInvite(event.externalInvitees?.[uid]) && eligibleGuest(event.externalInvitees[uid])));
}

function owesRsvp(event, members, uid, { hasSchedule, ids } = scheduleObligations(event)) {
  if (!eligible(event, members, uid)) return false;
  if (hasSchedule) {
    const replies = event.ScheduleResponses ?? event.scheduleResponses;
    return ids.some(id => !answered(replies?.[id]?.[uid]));
  }
  const guest = event.externalInvitees?.[uid];
  return !answered((event.Responses ?? event.responses)?.[uid]) &&
    !(manualInvite(guest) && answered(guest));
}

function readiness(event, members, now = Date.now()) {
  if (!eventIsOpen(event, now)) return null;
  const excluded = new Set(excludedIds(event));
  const eligible = new Map();
  const persistedResponses = event.Responses ?? event.responses;
  const schedule = scheduleObligations(event);
  const usesSchedule = event.rsvpTimeline === stagedRsvpTimeline && schedule.hasSchedule;
  if (usesSchedule && !schedule.ids.length) return null;
  const hasResponded = uid => usesSchedule
    ? !owesRsvp(event, members, uid, schedule)
    : answered(persistedResponses?.[uid]);
  for (const [uid, member] of Object.entries(members || {})) {
    if (key(uid) && !excluded.has(uid) && eligibleMember(member)) {
      eligible.set(uid, hasResponded(uid));
    }
  }
  for (const [uid, invite] of Object.entries(event.externalInvitees || {})) {
    if (key(uid) && !excluded.has(uid) && (usesSchedule ? manualInvite(invite) && eligibleGuest(invite) : eligibleGuest(invite))) {
      eligible.set(uid, hasResponded(uid) || (!usesSchedule && answered(invite)));
    }
  }
  if (!eligible.size || [...eligible.values()].some(answered => !answered)) return null;
  const createdAt = Number.isSafeInteger(event.createdAt) ? event.createdAt : null;
  return createHash('sha256').update(JSON.stringify([createdAt, [...eligible.keys()].sort()])).digest('hex');
}

function eventAudienceChanged(before, after) {
  if (!after) return false;
  if (after.rsvpTimeline === stagedRsvpTimeline &&
      ['ScheduleResponses', 'scheduleResponses', 'rehearsals'].some(field =>
        !isDeepStrictEqual(before?.[field], after[field]))) return true;
  return ['externalInvitees', 'excludedMemberIds', 'ExcludedMemberIds', 'requireResponse', 'responses', 'createdAt',
    'status', 'Status', 'isActive', 'IsActive', 'isLocked', 'IsFinalized', 'isFinalized', 'isCancelled', 'isCanceled',
    'isDeleted', 'startDateTime', 'endDateTime']
    .some(field => !isDeepStrictEqual(before?.[field], after[field]));
}

function memberEligibilityChanged(before, after) {
  return eligibleMember(before) !== eligibleMember(after);
}

function validBandId(bandId) {
  if (!key(bandId)) return false;
  try {
    return bandKey(bandId) === bandId;
  } catch (_) {
    return false;
  }
}

// Include saved staffing drafts and scheduled declines that already identify
// an unstaffed place, even before that place has a published request.
async function substitutePositions(db, bandId, eventId, event, members) {
  const ref = db.ref('SubRequests');
  const snapshots = await Promise.all(['EventId', 'eventId'].map(field =>
    ref.orderByChild(field).equalTo(eventId).get()));
  const requests = Object.create(null);
  const rawParts = event.rehearsals ?? event.Rehearsals ?? {};
  const schedule = Object.values(rawParts).filter(Boolean);
  const matchingRequests = new Map(snapshots.flatMap(row => Object.entries(row.val() || {})));
  for (const [id, request] of matchingRequests) {
    if (!key(id) || !request) continue;
    try {
      if (canonicalField(request, 'BandId', 'bandId') !== bandId ||
          canonicalField(request, 'EventId', 'eventId') !== eventId ||
          normalize(request.NotificationMode ?? request.notificationMode) === 'map_pin') continue;
      const requestType = normalize(request.RequestType ?? request.requestType)
        .replace(/[\s_-]+/g, '');
      // Older linked requests can predate RequestType.
      if (requestType && !['substitute', 'sub'].includes(requestType)) continue;
      if (!requestType && ['newmember', 'newbandmember'].includes(
        normalize(request.Role ?? request.role).replace(/[\s_-]+/g, ''))) continue;
      const status = normalize(request.Status ?? request.status ?? 'published');
      if (!['draft', 'published', 'open', 'active', 'assigned', 'filled'].includes(status)) continue;
      const partId = canonicalField(request, 'ScheduleItemId', 'scheduleItemId');
      if (partId != null && (!key(partId) ||
          schedule.filter(part => part.id === partId).length !== 1)) continue;
      requests[id] = request;
    } catch (error) {
      if (error.code !== 'invalid-argument' && error.code !== 'failed-precondition') throw error;
    }
  }
  const ids = Object.keys(requests).sort();
  const confirmed = new Set();
  const replacementsByPerformance = new Map();
  for (const assignment of verifiedAssignments(event, requests, bandId, eventId)) {
    const requestId = event.substituteAssignments[assignment.slotId].subRequestId;
    confirmed.add(requestId);
    const request = requests[requestId];
    const replacedMemberId = request.ReplacedMemberId ?? request.replacedMemberId;
    if (assignment.scheduleItemId == null || !key(replacedMemberId)) continue;
    if (!replacementsByPerformance.has(assignment.scheduleItemId)) {
      replacementsByPerformance.set(assignment.scheduleItemId, new Set());
    }
    replacementsByPerformance.get(assignment.scheduleItemId).add(replacedMemberId);
  }
  // Staffing treats an explicit No as a required place. Uncertain and
  // unanswered RSVPs are suggestions until an actual request is saved.
  const exclusions = new Set(excludedIds(event));
  const replies = event.ScheduleResponses ?? event.scheduleResponses;
  const pendingScheduledPlace = event.requireResponse !== false &&
    scheduleObligations(event).ids.some(partId => Object.entries(replies?.[partId] || {})
      .some(([uid, response]) => key(uid) && !exclusions.has(uid) && eligibleMember(members?.[uid]) &&
        ['no', 'declined'].includes(normalize(response?.status)) &&
        !replacementsByPerformance.get(partId)?.has(uid)));
  const complete = ids.length > 0 && !pendingScheduledPlace && ids.every(id => confirmed.has(id));
  return {
    ids, pendingScheduledPlace,
    generation: complete ? createHash('sha256').update(JSON.stringify([
      event.createdAt, ids.map(id => [id, requests[id].AssignedUserId, requests[id].AssignedAt]),
    ])).digest('hex') : null,
  };
}

async function substituteReadiness(db, uid, bandId, eventId) {
  if (!key(uid) || !validBandId(bandId) || !key(eventId)) return null;
  const band = db.ref(`Bands/${bandId}`);
  const [eventSnap, membersSnap] = await Promise.all([
    band.child(`Events/${eventId}`).get(), band.child('Members_band').get(),
  ]);
  const event = eventSnap.val();
  const members = membersSnap.val() || {};
  if (!event || !manager(members[uid])) return null;
  const recipient = key(event.createdBy) && manager(members[event.createdBy]) ? event.createdBy :
    Object.keys(members).filter(id => key(id) && manager(members[id])).sort()[0];
  const positions = eventCanFinalize(event) ?
    await substitutePositions(db, bandId, eventId, event, members) : { ids: [], generation: null };
  return { event, recipient, ...positions };
}

async function notifySubstituteAssignment(db, callerId, bandId, eventId, subRequestId, publish) {
  const ready = await substituteReadiness(db, callerId, bandId, eventId);
  if (!ready?.generation || !ready.ids.includes(subRequestId)) return;
  const { recipient, generation } = ready;
  await publish(recipient, type, [bandId, eventId, 'substitutes', generation],
    { bandId, eventId, generation, reason: 'substitutes' }, {
      canPublish: async () => {
        const live = await substituteReadiness(db, recipient, bandId, eventId);
        return live?.generation === generation && live.recipient === recipient;
      },
    });
}

async function read(db, bandId, eventId) {
  if (!validBandId(bandId) || !key(eventId)) return null;
  const band = db.ref(`Bands/${bandId}`);
  const [eventSnap, membersSnap, nameSnap] = await Promise.all([
    band.child(`Events/${eventId}`).get(), band.child('Members_band').get(), band.child('Name').get(),
  ]);
  const event = eventSnap.val();
  const members = membersSnap.val();
  const generation = readiness(event, members);
  if (!generation) return null;
  const positions = await substitutePositions(db, bandId, eventId, event, members);
  if (positions.ids.length || positions.pendingScheduledPlace) return null;
  return { event, members, generation, bandName: nameSnap.val() };
}

async function canFinalizeReadyEvent(db, uid, bandId, eventId, generation) {
  if (!key(uid) || uid.trim() !== uid) return null;
  const ready = await read(db, bandId, eventId);
  // The lock action calls requireManager, which uses this same predicate.
  return ready?.generation === generation && manager(ready?.members?.[uid]) ? ready : null;
}

async function notify(db, bandId, eventId, publish, entersReadiness) {
  const ready = await read(db, bandId, eventId);
  if (!ready || !entersReadiness(ready)) return;
  const { generation, members } = ready;
  const recipients = Object.keys(members || {}).filter(uid => key(uid) && manager(members[uid]));
  await Promise.all(recipients.map(uid => publish(uid, type, [bandId, eventId, generation],
    { bandId, eventId, generation },
    { canPublish: () => canFinalizeReadyEvent(db, uid, bandId, eventId, generation) })));
}

function changedGeneration(generation, before, after) {
  return after === generation && before !== generation;
}

function notifyEventChange(db, bandId, eventId, before, after, publish) {
  return notify(db, bandId, eventId, publish, ({ members, generation }) =>
    changedGeneration(generation, readiness(before, members), readiness(after, members)));
}

function notifyResponseChange(db, bandId, eventId, uid, before, after, publish) {
  if (!key(uid)) return;
  return notify(db, bandId, eventId, publish, ({ event, members, generation }) => {
    const withResponse = response => ({
      ...event, Responses: { ...event.Responses, [uid]: response },
    });
    return changedGeneration(generation, readiness(withResponse(before), members),
      readiness(withResponse(after), members));
  });
}

async function notifyBand(db, bandId, uid, before, after, publish) {
  if (!validBandId(bandId)) return;
  const band = db.ref(`Bands/${bandId}`);
  const [events, members] = await Promise.all([band.child('Events').get(), band.child('Members_band').get()]);
  const roster = members.val();
  const priorRoster = { ...roster, [uid]: before };
  const changedRoster = { ...roster, [uid]: after };
  for (const [eventId, event] of Object.entries(events.val() || {})) {
    const current = readiness(event, roster);
    if (current && changedGeneration(current, readiness(event, priorRoster), readiness(event, changedRoster))) {
      await notify(db, bandId, eventId, publish, ({ generation }) => generation === current);
    }
  }
}

module.exports = {
  readiness, eventIsOpen, eventCanFinalize, scheduleObligations, eligible, owesRsvp,
  eventAudienceChanged, memberEligibilityChanged, canFinalizeReadyEvent,
  notifyEventChange, notifyResponseChange, notifyBand, notifySubstituteAssignment, substituteReadiness,
};
