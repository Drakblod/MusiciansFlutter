'use strict';

const { effectiveRsvpDeadlineMs, isBeforeRsvpDeadline, rsvpInteger,
  rsvpTimelineStage, stagedRsvpTimeline } = require('./rsvp_deadline');
const { eventIsOpen, scheduleObligations, eligible, owesRsvp } = require('./event_readiness');

function audience(event, members) {
  return [...new Set([...Object.keys(members || {}), ...Object.keys(event.externalInvitees || {})])];
}

function stageFor(event, now) {
  if (event?.requireResponse !== true || !eventIsOpen(event, now) ||
      !isBeforeRsvpDeadline(effectiveRsvpDeadlineMs(event), now)) return null;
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

module.exports = { audience, eligible, owesRsvp, sendReminders };
