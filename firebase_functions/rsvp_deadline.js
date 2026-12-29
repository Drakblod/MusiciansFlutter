'use strict';

const millisecondsPerHour = 3_600_000;
const stagedRsvpTimeline = '48h-72h-84h-v1';

const minute = 60_000;
// Only explicit presets opt in. Never infer a schedule from an old timestamp.
const timelines = new Map([
  [stagedRsvpTimeline, { first: 48 * millisecondsPerHour, final: 72 * millisecondsPerHour,
    close: 84 * millisecondsPerHour, firstStage: '48h', finalStage: '72h' }],
  ['10m-15m-20m-v1', { first: 10 * minute, final: 15 * minute,
    close: 20 * minute, firstStage: '10m', finalStage: '15m' }],
  ['20m-30m-40m-v1', { first: 20 * minute, final: 30 * minute,
    close: 40 * minute, firstStage: '20m', finalStage: '30m' }],
]);
const timelineFor = event => timelines.get(event?.rsvpTimeline);
const isShortTimeline = event => !!timelineFor(event) && event.rsvpTimeline !== stagedRsvpTimeline;

function rsvpTimelineStage(event, now = Date.now()) {
  const plan = timelineFor(event);
  if (!plan || event.requireResponse !== true) return null;
  const publishedAt = rsvpInteger(event.createdAt);
  if (!(publishedAt > 0)) return null;
  const elapsed = now - publishedAt;
  if (elapsed < plan.first || elapsed >= plan.close) return null;
  return elapsed >= plan.final ? plan.finalStage : plan.firstStage;
}

// BandEvent.fromJson also accepts integer strings in older records.
function rsvpInteger(value) {
  if (typeof value === 'string') {
    const clean = value.trim();
    if (!/^[+-]?(?:\d+|0x[\da-f]+)$/i.test(clean)) return null;
    value = Number.parseInt(clean);
  }
  return Number.isSafeInteger(value) ? value : null;
}

// Match RsvpDeadlineUtils.calculateEffectiveRsvpDeadlineMs in Flutter.
function effectiveRsvpDeadlineMs(event) {
  if (event.requireResponse !== true) return null;
  const plan = timelineFor(event);
  if (plan) {
    const publishedAt = rsvpInteger(event.createdAt);
    if (publishedAt > 0) return publishedAt + plan.close;
  }
  const interval = rsvpInteger(event.reminderIntervalHours);
  if (interval === 0) return null;

  const createdAt = rsvpInteger(event.createdAt);
  if (createdAt > 0 && interval > 0) {
    const deadline = createdAt + interval * millisecondsPerHour;
    if (Number.isSafeInteger(deadline)) return deadline;
  }

  const stored = rsvpInteger(event.rsvpDeadline);
  return stored > 0 ? stored : null;
}

function isBeforeRsvpDeadline(deadlineMs, nowMs = Date.now()) {
  return deadlineMs == null || nowMs < deadlineMs;
}

module.exports = {
  timelineFor, isShortTimeline,
  effectiveRsvpDeadlineMs, isBeforeRsvpDeadline, rsvpInteger, rsvpTimelineStage, stagedRsvpTimeline,
};
