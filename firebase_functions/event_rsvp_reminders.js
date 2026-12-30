'use strict';

const { effectiveRsvpDeadlineMs, isBeforeRsvpDeadline, rsvpInteger,
  rsvpTimelineStage, timelineFor, isShortTimeline } = require('./rsvp_deadline');
const { eventCanFinalize, eventIsOpen, scheduleObligations, eligible, owesRsvp } = require('./event_readiness');

const { key, verifiedAssignments, requestsFor } = require('./event_read_models');
const { leader, manager, normalize } = require('./membership_authority');

function audience(event, members) {
  return [...new Set([...Object.keys(members || {}), ...Object.keys(event.externalInvitees || {})])];
}

// A publication belongs to the creator. A dispatch receipt belongs to the
// current bandleader, who may be a different person from the publishing admin.
function canReadReceipt(type, uid, event, member, eventCreatedAt) {
  if (!event || event.createdAt !== eventCreatedAt ||
      event.isDeleted || event.isCancelled || event.isCanceled || event.isActive === false ||
      normalize(member?.Status ?? member?.status ?? 'active') !== 'active') return false;
  return type === 'event_published'
    ? uid === event.createdBy && manager(member)
    : type === 'event_reminder_sent' && leader(member);
}

async function publishReceipt(bandRef, bandId, eventId, event, members, publish,
    { stage, reminded = [], deadlineMs, clock = Date.now } = {}) {
  const type = stage ? 'event_reminder_sent' : 'event_published';
  const uid = stage ? Object.keys(members || {}).find(id => leader(members[id])) : event.createdBy;
  if (!key(uid) || !canReadReceipt(type, uid, event, members?.[uid], event.createdAt)) return;
  if (stage && !reminded.some(id => id !== uid)) return;
  const route = { bandId, eventId, ...(event.createdAt != null ? { eventCreatedAt: event.createdAt } : {}),
    ...(stage ? { reminderStage: stage } : {}) };
  await publish(uid, type, [bandId, eventId, event.createdAt ?? null, stage ?? null], route, {
    deadlineMs,
    canPublish: async () => {
      const [current, member] = await Promise.all([
        bandRef.child(`Events/${eventId}`).get(), bandRef.child(`Members_band/${uid}`).get(),
      ]);
      const live = current.val();
      return canReadReceipt(type, uid, live, member.val(), event.createdAt) &&
        (stage ? eventIsOpen(live, clock()) && live.requireResponse === true &&
          live.rsvpTimeline === event.rsvpTimeline &&
          isBeforeRsvpDeadline(effectiveRsvpDeadlineMs(live), clock()) : eventCanFinalize(live));
    },
  });
}

function stageFor(event, now) {
  if (event?.requireResponse !== true || !eventIsOpen(event, now)) return null;
  // An open-ended RSVP can still accept replies, but must not trigger catch-up sends.
  const deadline = effectiveRsvpDeadlineMs(event);
  if (deadline == null || !isBeforeRsvpDeadline(deadline, now)) return null;
  if (timelineFor(event)) return rsvpTimelineStage(event, now);
  if (event.startDateTime && Date.parse(event.startDateTime) <= now) return null;

  const createdAt = rsvpInteger(event.createdAt);
  if (!(createdAt > 0)) return null;
  const elapsed = (now - createdAt) / 3_600_000;
  const hours = elapsed >= 84 ? 84 : elapsed >= 72 ? 72 : elapsed >= 48 ? 48 : null;
  return hours && !event[`sentReminder${hours}h`] ? `${hours}h` : null;
}

async function sendStage(bandRef, bandId, eventId, event, members, stage, publish, clock) {
  const plan = timelineFor(event);
  const eventRef = bandRef.child(`Events/${eventId}`);
  const membersRef = bandRef.child('Members_band');
  const schedule = scheduleObligations(event);
  const recipients = audience(event, members)
    .filter(uid => owesRsvp(event, members, uid, schedule));
  const canPublish = async uid => {
    const [current, member] = await Promise.all([eventRef.get(), membersRef.child(uid).get()]);
    const live = current.val();
    return stageFor(live, clock()) === stage && live.createdAt === event.createdAt &&
      live.rsvpTimeline === event.rsvpTimeline && owesRsvp(live, { [uid]: member.val() }, uid);
  };
  // Even if dispatch is delayed after the first eligibility read, the
  // earlier stage must never claim a delivery during the final window.
  const deadlineMs = plan && stage === plan.firstStage
    ? rsvpInteger(event.createdAt) + plan.final
    : effectiveRsvpDeadlineMs(event);
  const results = await Promise.all(recipients.map(uid => publish(uid, 'event_reminder',
    [bandId, eventId, stage],
    { bandId, eventId, ...(plan ? { reminderStage: stage } : {}) },
    { deadlineMs, canPublish: () => canPublish(uid) })));
  // publish resolves after writing the in-app feed. A device token isn't
  // required. A skipped recipient or a replay alone isn't a new dispatch.
  const reminded = recipients.filter((_, i) => results[i] && !results[i].duplicate);
  if (reminded.length) {
    await publishReceipt(bandRef, bandId, eventId, event, members, publish,
      { stage, reminded, deadlineMs, clock });
  }
  if (!plan && results.some(Boolean)) {
    await eventRef.child(`sentReminder${stage}`).set(true);
  }
}

async function sendReminders(db, publish, clock = Date.now) {
  const bands = (await db.ref('Bands').get()).val() || {};
  for (const [bandId, band] of Object.entries(bands)) {
    const bandRef = db.ref(`Bands/${bandId}`);
    for (const [eventId, event] of Object.entries(band?.Events || {})) {
      if (isShortTimeline(event)) continue;
      const stage = stageFor(event, clock());
      if (stage) await sendStage(bandRef, bandId, eventId, event, band.Members_band, stage, publish, clock);
    }
  }
}

async function sendShortReminders(db, publish, clock = Date.now) {
  const queue = db.ref('shortRsvpJobs');
  const due = await queue.orderByKey().endAt(`${clock()}_~`).limitToFirst(250).get();
  const jobs = Object.entries(due.val() || {});
  // Keep failed jobs for retry. A delayed first job cannot take the final job's slot.
  const failures = [];
  for (let i = 0; i < jobs.length; i += 10) {
    const batch = await Promise.allSettled(jobs.slice(i, i + 10).map(async ([id, job]) => {
      const { bandId, eventId, createdAt } = job;
      const band = db.ref(`Bands/${bandId}`);
      const event = (await band.child(`Events/${eventId}`).get()).val();
      if (isShortTimeline(event) && event.createdAt === createdAt) {
        const plan = timelineFor(event);
        const stage = stageFor(event, clock());
        const expected = job.due === createdAt + plan.first ? plan.firstStage : plan.finalStage;
        if (stage === expected) {
          const members = (await band.child('Members_band').get()).val();
          await sendStage(band, bandId, eventId, event, members, stage, publish, clock);
        }
      }
      await queue.child(id).remove();
    }));
    failures.push(...batch.filter(result => result.status === 'rejected'));
  }
  if (failures.length) throw new Error(`${failures.length} short RSVP jobs failed`);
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

module.exports = { canReadReceipt, publishReceipt, audience, eligible, owesRsvp, sendReminders, sendShortReminders, notifyFinalized, finalizationTarget };
