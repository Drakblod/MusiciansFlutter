'use strict';

const { effectiveRsvpDeadlineMs, isBeforeRsvpDeadline, rsvpInteger,
  rsvpTimelineStage, stagedRsvpTimeline } = require('./rsvp_deadline');
const { eventIsOpen, scheduleObligations, eligible, owesRsvp } = require('./event_readiness');

const { verifiedAssignments, requestsFor } = require('./event_read_models');
const { normalize } = require('./membership_authority');

function audience(event, members) {
  return [...new Set([...Object.keys(members || {}), ...Object.keys(event.externalInvitees || {})])];
}

function stageFor(event, now) {
  if (event?.requireResponse !== true || !eventIsOpen(event, now)) return null;
  // An open-ended RSVP can still accept replies, but must not trigger catch-up sends.
  const deadline = effectiveRsvpDeadlineMs(event);
  if (deadline == null || !isBeforeRsvpDeadline(deadline, now)) return null;
  if (event.rsvpTimeline === stagedRsvpTimeline) return rsvpTimelineStage(event, now);
  if (event.startDateTime && Date.parse(event.startDateTime) <= now) return null;

  const createdAt = rsvpInteger(event.createdAt);
  if (!(createdAt > 0)) return null;
  const elapsed = (now - createdAt) / 3_600_000;
  const hours = elapsed >= 84 ? 84 : elapsed >= 72 ? 72 : elapsed >= 48 ? 48 : null;
  return hours && !event[`sentReminder${hours}h`] ? `${hours}h` : null;
}

async function sendReminders(db, publish, clock = Date.now) {
  const bands = (await db.ref('Bands').get()).val() || {};
  for (const [bandId, band] of Object.entries(bands)) {
    const bandRef = db.ref(`Bands/${bandId}`);
    for (const [eventId, event] of Object.entries(band?.Events || {})) {
      const stage = stageFor(event, clock());
      if (!stage) continue;
      const isStaged = event.rsvpTimeline === stagedRsvpTimeline;
      const eventRef = bandRef.child(`Events/${eventId}`);
      const membersRef = bandRef.child('Members_band');
      const schedule = scheduleObligations(event);
      const recipients = audience(event, band.Members_band)
        .filter(uid => owesRsvp(event, band.Members_band, uid, schedule));
      const canPublish = async uid => {
        const [current, member] = await Promise.all([eventRef.get(), membersRef.child(uid).get()]);
        const live = current.val();
        return stageFor(live, clock()) === stage && live.createdAt === event.createdAt &&
          live.rsvpTimeline === event.rsvpTimeline && owesRsvp(live, { [uid]: member.val() }, uid);
      };
      // Even if dispatch is delayed after the first eligibility read, the
      // earlier stage must never claim a delivery during the final window.
      const deadlineMs = isStaged && stage === '48h'
        ? rsvpInteger(event.createdAt) + 72 * 3_600_000
        : effectiveRsvpDeadlineMs(event);
      const results = await Promise.all(recipients.map(uid => publish(uid, 'event_reminder',
        [bandId, eventId, stage],
        { bandId, eventId, ...(isStaged ? { reminderStage: stage } : {}) },
        { deadlineMs, canPublish: () => canPublish(uid) })));
      if (!isStaged && results.some(Boolean)) {
        await eventRef.child(`sentReminder${stage}`).set(true);
      }
    }
  }
}

function attending(event, members, uid) {
  if (!eligible(event, members, uid)) return false;
  const { hasSchedule, ids } = scheduleObligations(event);
  const responses = event.ScheduleResponses ?? event.scheduleResponses;
  const parts = ids.map(id => responses?.[id]?.[uid]).filter(Boolean);
  const main = (event.Responses ?? event.responses)?.[uid] ?? event.externalInvitees?.[uid];
  // A decline on one date must neither veto a Yes on another, nor be
  // overridden by an older event-wide Yes.
  const answers = hasSchedule && parts.length ? parts : [main];
  return answers.some(reply => ['yes', 'attending'].includes(normalize(reply?.status))) ||
    (event.requireResponse === false && !answers.some(reply =>
      ['no', 'declined'].includes(normalize(reply?.status))));
}

function confirmedSubs(event, requests, bandId, eventId) {
  const { ids } = scheduleObligations(event);
  return verifiedAssignments(event, requests, bandId, eventId)
    .filter(slot => !slot.scheduleItemId || ids.includes(slot.scheduleItemId));
}

// Check again both before dispatch and when opening the notification.
// A substitute assignment grants access to the request only, never the band.
async function finalizationTarget(db, uid, { bandId, eventId, lockedAt }) {
  const band = db.ref(`Bands/${bandId}`);
  const event = (await band.child(`Events/${eventId}`).get()).val();
  if (!event?.isLocked || !lockedAt || event.lockedAt !== lockedAt || event.lockedBy === uid ||
      event.isDeleted || event.isCancelled || event.isCanceled || event.isActive === false ||
      ['cancelled', 'canceled', 'archived', 'deleted', 'inactive'].includes(normalize(event.status ?? event.Status))) return null;
  const member = (await band.child(`Members_band/${uid}`).get()).val();
  if (attending(event, { [uid]: member }, uid)) return { kind: 'event' };
  const requests = await requestsFor(db, event);
  const slot = confirmedSubs(event, requests, bandId, eventId).find(item => item.assignedUserId === uid);
  if (!slot) return null;
  const id = event.substituteAssignments[slot.slotId].subRequestId;
  return { kind: 'request', id, request: requests[id] };
}

async function notifyFinalized(db, bandId, eventId, before, after, publish) {
  if (!before || before.isLocked || after?.isLocked !== true || !after.lockedAt) return;
  const members = (await db.ref(`Bands/${bandId}/Members_band`).get()).val();
  const recipients = new Set(audience(after, members).filter(uid => attending(after, members, uid)));
  const requests = await requestsFor(db, after);
  for (const slot of confirmedSubs(after, requests, bandId, eventId)) recipients.add(slot.assignedUserId);
  recipients.delete(after.lockedBy);
  const route = { bandId, eventId, lockedAt: after.lockedAt };
  await Promise.all([...recipients].map(uid => publish(uid, 'event_finalized',
    [bandId, eventId, after.lockedAt], route,
    { canPublish: async () => !!await finalizationTarget(db, uid, route) })));
}

module.exports = { audience, eligible, owesRsvp, sendReminders, notifyFinalized, finalizationTarget };
