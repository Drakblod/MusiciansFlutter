'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const {openAudioReport} = require('./moderation_alerts');
const { randomUUID } = require('node:crypto');
const { validMember } = require('./band_membership_index');
const { authorizeRequest, normalize } = require('./membership_authority');
const { canFinalizeReadyEvent, substituteReadiness } = require('./event_readiness');
const { canReadReceipt, finalizationTarget, owesRsvp } = require('./event_rsvp_reminders');
const { effectiveRsvpDeadlineMs, timelineFor } = require('./rsvp_deadline');
const {
  safeKey, feedPath, routesPath, signalPath, isAccountRevoked, withNotificationWriter,
} = require('./notification_delivery');

const unavailable = () => new HttpsError('not-found', 'This notification is unavailable.');
const at = async (db, path) => (await db.ref(path).get()).val();
const eventTypes = new Set(['event_invite', 'event_reminder', 'event_threshold', 'event_milestone']);
const requestTypes = new Set(['sub_request_invite', 'sub_request', 'grouped_sub_request']);
const genericRequestRoles = new Set([
  'substitute', 'sub', 'newmember', 'newbandmember', 'other', 'musician',
]);
const responseTypes = new Set(['sub_request_response', 'sub_response']);
const genericTitles = {
  band_file_uploaded: 'Band file uploaded',
  direct_message: 'New message',
  band_section_chat: 'New section message',
  band_room_message: 'New Band Room activity',
  session_message: 'New session message',
  session_application: 'New session application',
  session_application_status: 'Session application update',
  gig_finalized: 'Gig confirmed',
};
const field = (data, name) => data?.[name] ?? data?.[name[0].toLowerCase() + name.slice(1)];
const currentMember = member => validMember(member) &&
  (member.Status == null || member.status == null || normalize(member.Status) === normalize(member.status));

function activeRequest(request, now = Date.now()) {
  if (!request || normalize(field(request, 'NotificationMode')) === 'map_pin') return false;
  const status = normalize(field(request, 'Status') ?? 'published');
  if (!['published', 'open', 'active'].includes(status) ||
      field(request, 'IsSelected') === true || field(request, 'AssignedUserId')) return false;
  const explicitEnd = field(request, 'ExpiresAt') ?? field(request, 'EndDateTime');
  const end = typeof explicitEnd === 'number' ? explicitEnd :
    /(?:Z|[+-]\d\d:?\d\d)$/i.test(explicitEnd || '') ? Date.parse(explicitEnd) : NaN;
  if (Number.isFinite(end)) return now < end;
  const day = String(field(request, 'Date') || '').match(/^(\d{4})[-/](\d\d?)[-/](\d\d?)(?:$|T)/);
  if (!day) return true;
  const start = timeOfDay(field(request, 'StartTime'));
  const finish = timeOfDay(field(request, 'EndTime'));
  const crossesMidnight = finish != null && start != null && finish <= start;
  const boundary = Date.UTC(+day[1], +day[2] - 1, +day[3] + Number(crossesMidnight)) +
    (finish ?? 1440) * 60_000;
  // A legacy wall-clock date has no authoritative time zone. At the
  // ambiguous boundary, deny access once it could have expired.
  return now < boundary - 14 * 3_600_000;
}

function timeOfDay(value) {
  const match = String(value || '').trim().match(/^(\d{1,2})[:.](\d{2})(?::\d{2})?$/);
  if (!match) return null;
  const [, hour, minute] = match.map(Number);
  return (hour < 24 && minute < 60) || (hour === 24 && minute === 0)
    ? hour * 60 + minute : null;
}

async function requestFor(db, uid, id, isPrivate) {
  if (!safeKey(id)) throw unavailable();
  const request = await at(db, `SubRequests/${id}`);
  if (!activeRequest(request)) throw unavailable();
  const targets = field(request, 'TargetUserIds');
  const explicitlyTargeted = Array.isArray(targets) && targets.includes(uid);
  if (Array.isArray(targets) && targets.length > 0 && !explicitlyTargeted) throw unavailable();
  const [audience, publicRow] = await Promise.all([
    at(db, `subRequestAudience/${id}/${uid}`),
    at(db, `publicSubRequests/${id}`),
  ]);
  if (!explicitlyTargeted && audience !== true && (isPrivate(request) || !publicRow)) {
    throw unavailable();
  }
  return request;
}

async function authorizedEvent(db, uid, bandId, eventId) {
  if (!safeKey(bandId) || !safeKey(eventId)) throw unavailable();
  const [event, member, bandName] = await Promise.all([
    at(db, `Bands/${bandId}/Events/${eventId}`),
    at(db, `Bands/${bandId}/Members_band/${uid}`),
    at(db, `Bands/${bandId}/Name`),
  ]);
  const invite = event?.externalInvitees?.[uid];
  const directlyInvited = ['manual', 'direct'].includes(invite?.source) &&
    ['pending', 'attending', 'maybe', 'declined'].includes(normalize(invite?.status));
  const memberAccess = currentMember(member);
  if (!event || ['deleted', 'cancelled', 'canceled', 'inactive', 'archived'].includes(normalize(field(event, 'Status'))) ||
      (!memberAccess && !directlyInvited)) throw unavailable();
  return { event, bandName, memberAccess, member };
}

function durationLabel(ms) {
  const totalMinutes = Math.floor(ms / 60_000);
  if (totalMinutes < 1) return 'less than 1 min';
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  return [hours ? `${hours}h` : '', minutes ? `${minutes}m` : ''].filter(Boolean).join(' ');
}

function eventMessage(bandName, event, notice) {
  const heading = [bandName, event.title || event.eventType].filter(Boolean).join(' • ');
  return [heading, notice].filter(Boolean).join('\n');
}

function summaryParts(source, bandName, format, isEvent = false) {
  return [
    bandName || field(source, 'BandName') || (isEvent ? 'Band' : 'Freelance Gig'),
    field(source, 'EventType') || (isEvent ? 'Event' : 'Gig'),
    format(source.startDateTime || field(source, 'Date'), field(source, 'StartTime'), field(source, 'EndTime')),
  ];
}

function summary(source, bandName, format, isEvent = false) {
  return summaryParts(source, bandName, format, isEvent).join(' • ');
}

function requestNotificationTitle(requests, isNewMember) {
  const cleanLabel = value => normalize(value).replace(/[\s_-]+/g, '');
  const labels = new Map();
  for (const request of requests) {
    const role = field(request, 'Role');
    const type = cleanLabel(field(request, 'RequestType')) || cleanLabel(role);
    const label = isNewMember(request) ? 'New Band Member' :
      ['substitute', 'sub'].includes(type) ? 'Substitute' :
      type === 'other' ? 'Other' : 'Gig Request';
    if (!labels.has(label)) labels.set(label, new Map());
    const instrument = [field(request, 'VoicePart'), role].find(value =>
      normalize(value) && !genericRequestRoles.has(cleanLabel(value)));
    if (instrument) {
      labels.get(label).set(normalize(instrument), instrument.trim());
    }
  }
  return [...labels].map(([label, instruments]) =>
    [label, [...instruments.values()].join(', ')].filter(Boolean).join(' · ')
  ).join(' / ');
}

function requestItem(id, request, options) {
  const item = options.buildRequest({ ...request, SubRequestId: id });
  item.id = id;
  item.subRequestId = id;
  return item;
}

async function resolveRoute(db, uid, route, options, { preview = false, slotId } = {}) {
  const { type, subRequestId, responderId, bandId, eventId, publicationId, conversationId,
    sessionId, fileId, messageId, assignedAt, applicantId, decision } = route;
  if (type === 'audio_report') {
    if (!safeKey(route.reportId) || !await options.canModerate?.(uid) ||
        !openAudioReport(await at(db, 'moderationReports/' + route.reportId), uid)) throw unavailable();
    return {kind: 'moderation', title: 'Audio report',
      body: 'A Map View track needs review.', ...(!preview ? {reportId: route.reportId} : {})};
  }
  if (type === 'event_ready_to_finalize' && route.reason === 'substitutes') {
    const current = await substituteReadiness(db, uid, bandId, eventId);
    if (!current) throw unavailable();
    const ready = current.generation != null;
    const body = ready
      ? 'Your substitute(s) have now been confirmed and your band seems complete. Would you like to finalize this event?'
      : 'This event is no longer ready to finalize. Review its current status in Event Details.';
    return { kind: 'event', title: ready ? 'Event Ready to Finalize' : 'Event Status Changed',
      body, eventNotice: body, bandId, eventId, memberAccess: true };
  }
  if (type === 'event_ready_to_finalize') {
    const ready = await canFinalizeReadyEvent(db, uid, bandId, eventId, route.generation);
    if (!ready) throw unavailable();
    return { kind: 'event', title: 'Event Ready to Finalize',
      body: 'All RSVPs received. ' + summary(ready.event, ready.bandName, options.format, true),
      bandId, eventId, memberAccess: true };
  }
  if (type === 'event_published' || type === 'event_reminder_sent') {
    const { event, bandName, member } = await authorizedEvent(db, uid, bandId, eventId);
    if (!canReadReceipt(type, uid, event, member, route.eventCreatedAt)) throw unavailable();
    const published = type === 'event_published';
    const plan = timelineFor(event);
    const title = published ? 'Event Published' :
      plan && route.reminderStage === plan.finalStage ? 'Final RSVP Reminder Sent' :
      plan && route.reminderStage === plan.firstStage ? 'First RSVP Reminder Sent' : 'RSVP Reminder Sent';
    const eventNotice = published ? 'Your event has been published.' : 'Reminder sent to members without an RSVP.';
    return { kind: 'event', title, body: eventMessage(bandName, event, eventNotice),
      eventNotice, bandId, eventId, memberAccess: true };
  }
  if (type === 'event_finalized') {
    if (!safeKey(bandId) || !safeKey(eventId)) throw unavailable();
    const target = await finalizationTarget(db, uid, route);
    if (!target) throw unavailable();
    const title = 'Event Finalized';
    if (target.kind === 'request') {
      return { kind: 'request', title, body: summary(target.request, null, options.format),
        ...(preview ? {} : { request: requestItem(target.id, target.request, options) }) };
    }
    const { event, bandName, memberAccess } = await authorizedEvent(db, uid, bandId, eventId);
    const eventNotice = 'Your Band Event has been Finalized (see more details in "Events").';
    return { kind: 'event', title, body: eventMessage(bandName, event, eventNotice),
      eventNotice, bandId, eventId, memberAccess };
  }
  if (eventTypes.has(type)) {
    const { event, bandName, memberAccess, member } = await authorizedEvent(db, uid, bandId, eventId);
    let title = type === 'event_invite' ? 'Event Request' :
      type === 'event_reminder' ? 'Event RSVP Reminder' : 'Event RSVP Milestone';
    let eventNotice;
    const stage = type === 'event_invite' ? 'invite' : type === 'event_reminder' ? route.reminderStage : null;
    const plan = timelineFor(event);
    const staged = plan && event.requireResponse &&
      ['invite', plan.firstStage, plan.finalStage].includes(stage);
    if (staged) {
      title = stage === 'invite' ? 'EVENT REQUEST' :
        stage === plan.firstStage ? 'EVENT REQUEST REMINDER' : 'EVENT REQUEST - FINAL REMINDER';
      if (!event.isLocked && owesRsvp(event, { [uid]: member }, uid)) {
        const remaining = effectiveRsvpDeadlineMs(event) - Date.now();
        const elapsed = plan.close - remaining;
        // Historical rows must not ask for a reply in a window that has passed.
        const current = elapsed < plan.first ? 'invite' : elapsed < plan.final ? plan.firstStage : plan.finalStage;
        if (remaining <= 0) eventNotice = 'Response deadline passed.';
        else if (stage === current) {
          const closes = `RSVP closes in ${durationLabel(remaining)}.`;
          if (stage === plan.finalStage) {
            eventNotice = 'Please be aware that if you do not respond to your event request before RSVP closes, ' +
              'your Bandleader (or other Event Creator) reserves the right to look for a substitute. ' + closes;
          } else {
            const next = stage === 'invite' ? 'First reminder' : 'Final reminder';
            const until = (stage === 'invite' ? plan.first : plan.final) - elapsed;
            eventNotice = `Please respond before the ${next.toLowerCase()}. ${next} in ${durationLabel(until)}. ${closes}`;
          }
        }
      }
    }
    const body = staged ? eventMessage(bandName, event, eventNotice) : summary(event, bandName, options.format, true);
    return { kind: 'event', title, body, ...(eventNotice ? { eventNotice } : {}), bandId, eventId, memberAccess };
  }
  if (responseTypes.has(type)) {
    if (!safeKey(subRequestId) || !safeKey(responderId)) throw unavailable();
    const request = await at(db, `SubRequests/${subRequestId}`);
    if (!activeRequest(request) || !(request.Responses ?? request.responses)?.[responderId]) throw unavailable();
    await authorizeRequest(db, uid, request);
    return {
      kind: 'response', title: 'Gig Request Response', body: summary(request, null, options.format),
      ...(preview ? {} : { request: requestItem(subRequestId, request, options), responderId }),
    };
  }
  if (requestTypes.has(type)) {
    if (type !== 'grouped_sub_request') {
      if (slotId) throw unavailable();
      const request = await requestFor(db, uid, subRequestId, options.isPrivate);
      return {
        kind: 'request',
        title: requestNotificationTitle([request], options.isNewMember),
        body: summary(request, null, options.format),
        ...(preview ? {} : { request: requestItem(subRequestId, request, options) }),
      };
    }
    if (!safeKey(publicationId)) throw unavailable();
    const publication = await at(db, `subRequestPublications/${publicationId}`);
    const ids = [...new Set(Object.values(publication?.slots || {})
      .map(slot => slot.subRequestId || slot.slotId).filter(safeKey))];
    if (slotId && !ids.includes(slotId)) throw unavailable();
    const matching = await Promise.all((slotId ? [slotId] : ids).map(async id => {
      if (await at(db, `subRequestAudience/${id}/${uid}`) !== true) return null;
      const request = await at(db, `SubRequests/${id}`);
      const targets = field(request, 'TargetUserIds');
      const targetMatches = !Array.isArray(targets) || targets.length === 0 || targets.includes(uid);
      return activeRequest(request) && targetMatches && field(request, 'PublicationId') === publicationId
        ? { id, request } : null;
    }));
    const eligible = matching.filter(Boolean);
    if (eligible.length === 0) throw unavailable();
    const title = requestNotificationTitle(eligible.map(({ request }) => request), options.isNewMember);
    if (eligible.length === 1) {
      const [{ id, request }] = eligible;
      return {
        kind: 'request', title, body: summary(request, null, options.format),
        ...(preview ? {} : { request: requestItem(id, request, options) }),
      };
    }
    const matches = eligible.map(({ id, request }) => ({
      id,
      label: [field(request, 'VoicePart'), summary(request, null, options.format)].filter(Boolean).join(' • '),
    }));
    const summaries = eligible.map(({ request }) => summaryParts(request, null, options.format));
    const common = summaries[0].filter((part, index) => summaries.every(parts => parts[index] === part));
    return {
      kind: 'group', title, body: common.join(' • '),
      ...(preview ? {} : { matches }),
    };
  }
  if (!Object.hasOwn(genericTitles, type)) throw unavailable();
  const result = { kind: 'other', title: genericTitles[type], body: '' };
  if (['direct_message', 'band_section_chat', 'session_message'].includes(type)) {
    if (!safeKey(conversationId)) throw unavailable();
    const [index, participant] = await Promise.all([
      at(db, `userConversations/${uid}/${conversationId}`),
      at(db, `conversations/${conversationId}/participants/${uid}`),
    ]);
    if (!index || participant !== true) throw unavailable();
    if (type === 'band_section_chat') {
      if (!safeKey(bandId) || await at(db, `conversations/${conversationId}/bandId`) !== bandId ||
          !currentMember(await at(db, `Bands/${bandId}/Members_band/${uid}`))) throw unavailable();
    }
    return { ...result, conversationId, ...(bandId ? { bandId } : {}), otherUserId: index.otherUserId || '' };
  }
  if (['band_file_uploaded', 'band_room_message'].includes(type)) {
    if (!safeKey(bandId) || !currentMember(await at(db, `Bands/${bandId}/Members_band/${uid}`))) throw unavailable();
    if (type === 'band_file_uploaded' && (!safeKey(fileId) || !(await at(db, `files/${bandId}/${fileId}`)))) {
      throw unavailable();
    }
    if (type === 'band_room_message') {
      if (!safeKey(messageId) || !(await at(db, `bandconversations/${bandId}/messages/${messageId}`))) {
        throw unavailable();
      }
    }
    return { ...result, bandId };
  }
  if (type === 'gig_finalized') {
    if (!safeKey(subRequestId)) throw unavailable();
    const request = await at(db, `SubRequests/${subRequestId}`);
    if (field(request, 'AssignedUserId') !== uid || field(request, 'AssignedAt') !== assignedAt ||
        !['assigned', 'filled'].includes(normalize(field(request, 'Status')))) throw unavailable();
    result.body = summary(request, null, options.format);
    if (safeKey(bandId) && safeKey(eventId)) {
      const { memberAccess } = await authorizedEvent(db, uid, bandId, eventId);
      return { ...result, kind: 'event', bandId, eventId, memberAccess };
    }
    return { ...result, kind: 'request', ...(preview ? {} : { request: requestItem(subRequestId, request, options) }) };
  }
  if (!safeKey(sessionId)) throw unavailable();
  const session = await at(db, `Collabs/Sessions/${sessionId}`);
  if (!session) throw unavailable();
  if (type === 'session_application') {
    if (field(session, 'CreatorId') !== uid || !safeKey(applicantId) ||
        !(await at(db, `Collabs/Applications/${sessionId}/${applicantId}`))) throw unavailable();
  } else {
    const application = await at(db, `Collabs/Applications/${sessionId}/${uid}`);
    if (!['accepted', 'declined'].includes(decision) ||
        normalize(field(application, 'Status')) !== decision) throw unavailable();
    result.title = decision === 'accepted' ? 'Session application accepted' : 'Session application declined';
  }
  return { ...result, sessionId };
}

async function list(db, uid, options) {
  if (await isAccountRevoked(db, uid)) return [];
  const rows = await at(db, `${feedPath}/${uid}`) || {};
  const views = await Promise.all(Object.entries(rows).map(async ([id, row]) => {
    if (!row || row.cleared === true) return null;
    try {
      const route = await at(db, `${routesPath}/${uid}/${id}`);
      if (!route) return null;
      const { title, body } = await resolveRoute(db, uid, route, options, { preview: true });
      return {
        id, type: route.type, title, body, createdAt: row.createdAt, isRead: row.isRead === true,
        ...(responseTypes.has(route.type) ? { data: { subRequestId: route.subRequestId } } : {}),
      };
    } catch (error) {
      if (['not-found', 'permission-denied', 'failed-precondition', 'invalid-argument'].includes(error.code)) return null;
      throw error;
    }
  }));
  return views.filter(Boolean).sort((a, b) => b.createdAt - a.createdAt);
}

async function resolve(db, uid, id, slotId, options, preview = false) {
  if (!safeKey(id) || (slotId != null && !safeKey(slotId))) throw unavailable();
  if (await isAccountRevoked(db, uid)) throw unavailable();
  const [route, cleared] = await Promise.all([
    at(db, `${routesPath}/${uid}/${id}`),
    at(db, `${feedPath}/${uid}/${id}/cleared`),
  ]);
  if (!route || cleared === true) throw unavailable();
  try {
    return { type: route.type, ...(await resolveRoute(db, uid, route, options, { slotId, preview })) };
  } catch (error) {
    if (['permission-denied', 'failed-precondition', 'invalid-argument'].includes(error.code)) throw unavailable();
    throw error;
  }
}

async function markRead(db, uid, accepts, id, writeAsRecipient = withNotificationWriter) {
  const result = await writeAsRecipient(db, uid, async writer => {
    const feed = writer.ref(`${feedPath}/${uid}`);
    const rows = id ? { [id]: (await feed.child(id).get()).val() } : (await feed.get()).val() || {};
    if (id && !rows[id]) throw unavailable();
    const now = Date.now();
    const results = await Promise.all(Object.entries(rows)
      .filter(([, row]) => row && !row.isRead && accepts(row))
      .map(([key]) => feed.child(key).transaction(row => {
        // Returning null on a cold local cache lets RTDB retry with server data.
        // An actual deletion stays deleted and does not count as an update.
        if (!row) return null;
        if (row.isRead || !accepts(row)) return;
        return { ...row, isRead: true, readAt: now };
      })));
    const updatedCount = results.filter(result => result.committed && result.snapshot.val()?.isRead).length;
    if (updatedCount) await writer.ref(`${signalPath}/${uid}`).set(randomUUID());
    return { success: true, updatedCount };
  });
  if (!result) throw unavailable();
  return result;
}

async function clearFeed(db, uid) {
  const result = await withNotificationWriter(db, uid, async writer => {
    const userFeed = `${feedPath}/${uid}`;
    const rows = await at(writer, userFeed) || {};
    const pending = Object.entries(rows).filter(([, row]) => row && row.cleared !== true);
    if (pending.length) {
      // Keep tombstones so a retry of the original delivery cannot restore a
      // dismissed notification. Atomically invalidate subscribers' feed view.
      const updates = Object.fromEntries(pending.map(([id]) =>
        [`${userFeed}/${id}`, { cleared: true, isRead: true }]));
      updates[`${signalPath}/${uid}`] = randomUUID();
      await writer.ref().update(updates);
    }
    return { success: true };
  });
  if (!result) throw unavailable();
  return result;
}

module.exports = { activeRequest, list, resolve, markRead, clearFeed, authorizedEvent, currentMember };
