'use strict';

const {createHash} = require('node:crypto');
const {HttpsError} = require('firebase-functions/v2/https');
const {key, manualInvite, memberEvent, excludedIds} = require('./event_read_models');
const {currentMember, authorizedEvent} = require('./notification_access');
const authority = require('./membership_authority');
const {openAudioReport, currentModerator} = require('./moderation_alerts');
const {withContentWrite} = require('./account_deletion');

// This small denylist is a first-line filter. Reports and human review handle
// meaning, obfuscation and languages outside the list.
const objectionable = /\b(?:kike|nigger|faggot)\b/iu;
const removed = 'Content removed by moderation.';
const reasons = new Set(['harassment', 'offensive', 'spam', 'fraud', 'privacy', 'other']);
const rsvpNoteKinds = new Set(['event_rsvp_note', 'schedule_rsvp_note', 'guest_rsvp_note']);
const mediaKinds = new Set(['profilePicture', 'profileAudio', 'listingImage', 'eventImage', 'band', 'map', 'mapTrack']);
const at = async (db, path) => (await db.ref(path).get()).val();
const unavailable = () => new HttpsError('not-found', 'This content is unavailable.');
const denied = () => new HttpsError('permission-denied', 'This action is unavailable.');
const badInput = () => new HttpsError('invalid-argument', 'Check the report details and try again.');
function stable(value) {
  if (Array.isArray(value)) return value.map(stable);
  if (!value || typeof value !== 'object') return value;
  return Object.fromEntries(Object.keys(value).sort().map(key => [key, stable(value[key])]));
}
const digest = value => createHash('sha256').update(JSON.stringify(stable(value))).digest('hex');

function filterText(...values) {
  for (const value of values.flat(Infinity)) {
    if (typeof value !== 'string') continue;
    const normalized = value.normalize('NFKC').replace(/[\p{Cf}\p{Mn}]/gu, '');
    if (objectionable.test(normalized)) {
      throw new HttpsError('invalid-argument', 'Please remove the objectionable wording and try again.');
    }
  }
}

async function requireReviewedUpload(db, uid, value, kind, previous) {
  if (!value || value === previous) return;
  let url;
  try { url = new URL(value); } catch { throw badInput(); }
  const project = process.env.GCLOUD_PROJECT || 'musiciansapp-35f70';
  const productionOrigin = 'https://europe-west1-' + project + '.cloudfunctions.net';
  const production = url.origin === productionOrigin && url.pathname === '/storageMedia';
  const local = project.startsWith('demo-') && url.protocol === 'http:' &&
    url.hostname === '127.0.0.1' && url.pathname === '/' + project + '/europe-west1/storageMedia';
  const id = url.searchParams.get('id');
  if ((!production && !local) || url.username || url.password || url.hash ||
      url.search !== '?id=' + id || !/^[a-f0-9]{32}$/.test(id || '')) throw badInput();
  const upload = await at(db, 'storageMediaObjects/' + id);
  if (!upload || upload.ownerId !== uid || upload.kind !== kind || !['pending','ready'].includes(upload.state)) {
    throw badInput();
  }
}

function filterFields(record, fields) {
  filterText(fields.map(field => {
    const value = record?.[field];
    return value && typeof value === 'object' && !Array.isArray(value) ? Object.values(value) : value;
  }));
}

async function assertActive(db, uid) {
  if (await at(db, 'moderationSuspensions/' + uid) === true) throw denied();
}

async function contactAllowed(db, uid, other) {
  if (!key(uid) || !key(other) || uid === other) return false;
  const [outgoing, incoming, suspended] = await Promise.all([
    at(db, 'userBlocks/' + uid + '/' + other),
    at(db, 'userBlocks/' + other + '/' + uid),
    at(db, 'moderationSuspensions/' + other),
  ]);
  return !outgoing && !incoming && suspended !== true;
}

async function requireContact(db, uid, other) {
  if (!await contactAllowed(db, uid, other)) {
    throw new HttpsError('permission-denied', 'Direct contact is unavailable for this conversation.');
  }
}

// Match the band chat read rule, which checks both aliases independently.
function chatMember(value) {
  return value && typeof value === 'object' && Object.keys(value).length > 0 &&
    ['Status', 'status'].every(field => value[field] == null ||
      (typeof value[field] === 'string' && /^ *(active|on_hold|temporarily_off) *$/i.test(value[field])));
}

// Use the canonical event and room, never a client-provided list of participants.
async function eventChat(db, uid, bandId, eventId) {
  if (!key(bandId) || !key(eventId)) throw badInput();
  const base = 'Bands/' + bandId + '/';
  const member = await at(db, base + 'Members_band/' + uid);
  if (!chatMember(member)) throw unavailable();
  const event = await at(db, base + 'Events/' + eventId);
  const roomId = event?.temporaryRoomId;
  if (!key(roomId) || excludedIds(event).includes(uid)) throw unavailable();
  const room = await at(db, base + 'eventRooms/' + roomId);
  if (room?.eventId !== eventId || room.bandId !== bandId || room.isClosed !== false) throw unavailable();
  return {roomId, path: 'eventRoomChats/' + bandId + '/' + eventId + '/' + roomId,
    audience: event.chatAudienceVersion ?? 'original'};
}

const categories = {
  profile: {root: 'publicUserProfiles', fields: ['DisplayName', 'Nickname', 'About', 'CollabBio',
    'ProfilePictureUrl', 'AudioSnippetUrl', 'SpotifyUrl', 'YoutubeUrl', 'AdditionalSpotifyUrls', 'AdditionalYoutubeUrls']},
  band_profile: {root: 'publicBandProfiles', fields: ['Name', 'About', 'Description']},
  listing: {root: 'marketplaceListings', owner: 'userId', fields: ['title', 'description', 'imageUrls']},
  public_event: {root: 'PublicEvents', owner: 'createdBy', fields: ['title', 'description', 'venueName',
    'address', 'shortDescription', 'imageUrl']},
  session: {root: 'Collabs/Sessions', owner: 'CreatorId', fields: ['Title', 'Description', 'Location']},
  studio: {root: 'Collabs/Studios', owner: 'CreatorId', fields: ['Name', 'Description', 'Location']},
};
const messageFields = ['text', 'Text', 'replyToText', 'ReplyToText', 'timestamp', 'Timestamp'];
const requestFields = ['Title', 'title', 'Description', 'description', 'Location', 'location',
  'VenueName', 'venueName', 'EventType', 'eventType', 'audioSnippetUrl', 'AudioSnippetUrl', 'PayDetails', 'payDetails'];
const eventFields = ['title', 'Name', 'name', 'EventName', 'eventName', 'Description', 'description',
  'Venue', 'venue', 'Address', 'address', 'location', 'additionalNotes'];
const scheduleFields = ['title', 'date', 'startTime', 'endTime', 'description', 'venue', 'location', 'type'];

function excerpt(value) {
  if (typeof value === 'string') return value.slice(0, 4000);
  if (typeof value === 'number' || typeof value === 'boolean') return value;
  if (Array.isArray(value)) return value.filter(entry => typeof entry === 'string').slice(0, 12).map(excerpt);
  return undefined;
}

const snapshot = (record, fields) => Object.fromEntries(fields
  .map(field => [field, excerpt(record?.[field])])
  .filter(([, value]) => value !== undefined));

function rsvpNoteEvidence(kind, row) {
  const status = authority.normalize(row?.status);
  const uncertain = ['uncertain', 'maybe'].includes(status);
  if (!status || (kind !== 'event_rsvp_note' && !uncertain)) return {};
  const max = kind === 'guest_rsvp_note' ? 200 : 4000;
  const visible = field => {
    const value = typeof row?.[field] === 'string' ? row[field].trim() : '';
    return value && value.length <= max ? value : null;
  };
  if (uncertain && kind !== 'guest_rsvp_note') {
    const reason = visible('uncertainReason');
    if (reason) return {uncertainReason: reason};
  }
  const comment = visible('comment');
  return comment ? {comment} : {};
}

async function rsvpNoteTarget(db, uid, input) {
  const {kind, id, containerId: bandId, eventId, scheduleItemId} = input;
  if (!key(bandId) || !key(eventId) || (kind === 'schedule_rsvp_note' && !key(scheduleItemId))) {
    throw badInput();
  }
  if (!authority.manager(await at(db, 'Bands/' + bandId + '/Members_band/' + uid))) throw unavailable();
  const base = 'Bands/' + bandId + '/Events/' + eventId;
  const event = await at(db, base);
  const eventView = memberEvent(bandId, eventId, null, event);
  if (!eventView) throw unavailable();

  const context = {eventTitle: eventView.title};
  let suffix, row;
  if (kind === 'schedule_rsvp_note') {
    const matching = eventView.rehearsals?.filter(item => item.id === scheduleItemId) || [];
    if (matching.length !== 1) throw unavailable();
    const [performance] = matching;
    if (performance.title) context.performanceTitle = performance.title;
    if (performance.date) context.performanceDate = performance.date;
    const field = event.ScheduleResponses != null ? 'ScheduleResponses' : 'scheduleResponses';
    suffix = field + '/' + scheduleItemId;
    row = event[field]?.[scheduleItemId]?.[id];
  } else if (kind === 'guest_rsvp_note') {
    suffix = 'externalInvitees';
    row = event.externalInvitees?.[id];
    if (!manualInvite(row)) throw unavailable();
  } else {
    suffix = event.Responses != null ? 'Responses' : 'responses';
    row = event[suffix]?.[id];
  }
  const evidence = rsvpNoteEvidence(kind, row);
  if (uid === id || !Object.values(evidence).some(note => typeof note === 'string' && note.trim() && note !== removed)) {
    throw unavailable();
  }
  return {path: base + '/' + suffix + '/' + id, ownerId: id, evidence, context};
}

async function target(db, uid, input) {
  const {kind, id, containerId} = input;
  if (!key(id)) throw badInput();
  if (kind === 'map_audio') {
    if (!key(containerId) || !/^[a-f0-9]{32}$/.test(id) ||
        !['public_calendar', 'substitute'].includes(input.source)) throw badInput();
    // Require the same published pin, audience, track and expiry as playback.
    const {readable} = require('./storage_media');
    const track = await readable(db, uid, id, false, {source: input.source, targetId: containerId});
    if (track.kind !== 'mapTrack' || track.ownerId === uid) throw unavailable();
    return {ownerId: track.ownerId, source: input.source, evidence: {
      trackTitle: track.trackTitle, trackInfo: track.trackInfo || '', contentType: track.contentType,
    }};
  }
  if (rsvpNoteKinds.has(kind)) return rsvpNoteTarget(db, uid, input);
  const category = Object.hasOwn(categories, kind) ? categories[kind] : null;
  let path, fields, record, ownerId;

  if (category) {
    path = category.root + '/' + id;
    record = await at(db, path);
    ownerId = kind === 'profile' ? id : record?.[category.owner];
    if (kind === 'band_profile') {
      const band = await at(db, 'Bands/' + id);
      ownerId = Object.keys(band?.Members_band || {}).find(memberId =>
        currentMember(band.Members_band[memberId]) && authority.leader(band.Members_band[memberId]));
    }
    fields = category.fields;
  } else if (kind === 'message') {
    if (!key(containerId)) throw badInput();
    const conversation = await at(db, 'conversations/' + containerId);
    if (conversation?.participants?.[uid] !== true) throw unavailable();
    if (conversation.conversationType === 'band_section' &&
        (!key(conversation.bandId) || !chatMember(await at(db,
          'Bands/' + conversation.bandId + '/Members_band/' + uid)))) throw unavailable();
    path = 'conversations/' + containerId + '/messages/' + id;
    record = conversation.messages?.[id];
    ownerId = record?.senderId ?? record?.SenderId;
    fields = messageFields;
  } else if (kind === 'event_message') {
    const chat = await eventChat(db, uid, containerId, input.eventId);
    path = chat.path + '/messages/' + id;
    record = await at(db, path);
    ownerId = record?.SenderId;
    fields = messageFields;
  } else if (kind === 'band_message' || kind === 'band_file') {
    if (!key(containerId)) throw badInput();
    if (!chatMember(await at(db, 'Bands/' + containerId + '/Members_band/' + uid))) throw unavailable();
    path = kind === 'band_file' ? 'files/' + containerId + '/' + id :
      'bandconversations/' + containerId + '/messages/' + id;
    record = await at(db, path);
    ownerId = kind === 'band_file' ? record?.UploadedBy : record?.senderId ?? record?.SenderId;
    fields = kind === 'band_file' ? ['FileName', 'Category'] : messageFields;
  } else if (kind === 'band_news') {
    if (!key(containerId)) throw badInput();
    if (!chatMember(await at(db, 'Bands/' + containerId + '/Members_band/' + uid))) throw unavailable();
    path = 'Bands/' + containerId + '/GigsNews/' + id;
    record = await at(db, path);
    ownerId = record?.authorId;
    fields = ['title', 'content'];
  } else if (kind === 'band_event') {
    if (!key(containerId)) throw badInput();
    const {event} = await authorizedEvent(db, uid, containerId, id);
    path = 'Bands/' + containerId + '/Events/' + id;
    record = event;
    ownerId = event.createdBy ?? event.CreatedBy ?? event.eventCreatorId;
    fields = eventFields;
  } else if (kind === 'request' || kind === 'map_pin') {
    path = 'SubRequests/' + id;
    const visibilityRoots = kind === 'request' ? ['publicSubRequests/' + id, 'userSubRequestFeed/' + uid + '/' + id] :
      ['publicMapPinFeed/' + id];
    const visible = await Promise.all(visibilityRoots.map(root => at(db, root)));
    record = await at(db, path);
    ownerId = record?.CreatorUserId ?? record?.creatorUserId;
    if (!visible.some(Boolean) && ownerId !== uid) throw unavailable();
    fields = requestFields;
  } else {
    throw badInput();
  }
  if (!record || ownerId === uid || record.moderated === true) throw unavailable();
  const evidence = snapshot(record, fields);
  if (kind === 'band_event') {
    const schedule = Object.values(record.rehearsals || {}).slice(0, 100)
      .map(item => JSON.stringify(snapshot(item, scheduleFields)));
    if (schedule.length) evidence.schedule = schedule;
  }
  return {path, ownerId: key(ownerId) ? ownerId : null, evidence};
}

async function report(db, uid, input) {
  const copyright = input.kind === 'map_audio' && input.reason === 'copyright';
  if ((!copyright && !reasons.has(input.reason)) || (input.note != null &&
      (typeof input.note !== 'string' || input.note.length > 500))) throw badInput();
  const item = await target(db, uid, input);
  // One recording can be shared by multiple Substitute positions.
  const id = input.kind === 'map_audio' ? digest([uid, input.kind, input.id]) :
    rsvpNoteKinds.has(input.kind) ? digest([uid, input.kind, item.path, item.evidence]) :
    digest([uid, input.kind, input.containerId ?? null, input.id]);
  // One queue item per reporter/target. Retrying preserves the first report.
  await db.ref('moderationReports/' + id).transaction(existing => existing || {
    type: 'report', status: 'pending', createdAt: Date.now(), kind: input.kind,
    itemId: input.id, containerId: input.containerId ?? null, ...item,
    reporterId: uid, reason: input.reason, ...(input.note?.trim() ? {note: input.note.trim()} : {}),
  });
  return {received: true};
}

async function redactMessage(db, row) {
  const root = row.path.split('/');
  const conversations = root[0] === 'conversations';
  const original = row.evidence || {};
  const result = await db.ref(row.path).transaction(current => {
    if (current == null) return current;
    if ((current.senderId ?? current.SenderId) !== row.ownerId) return;
    if (current.moderated === true) return current;
    if (digest(snapshot(current, messageFields)) !== digest(original)) return;
    const updated = {...current, text: removed, Text: removed, moderated: true};
    for (const field of ['replyToText', 'ReplyToText', 'replyToSenderName', 'ReplyToSenderName']) delete updated[field];
    return updated;
  });
  if (!result.committed || !result.snapshot.exists()) throw unavailable();
  if (!conversations) return;
  const participants = await at(db, 'conversations/' + root[1] + '/participants');
  await Promise.all(Object.keys(participants || {}).filter(key).map(uid =>
    db.ref('userConversations/' + uid + '/' + root[1]).transaction(current => {
      if (current == null) return current;
      if (current.lastMessageText !== (original.text ?? original.Text) ||
          current.lastMessageTimestamp !== (original.timestamp ?? original.Timestamp)) return;
      return {...current, lastMessageText: removed};
    })));
}

async function hideOwnedMedia(db, row, updates) {
  const values = Object.values(row.evidence || {}).flat();
  const ids = new Set();
  for (const value of values) {
    if (typeof value !== 'string') continue;
    const match = /\/storageMedia\?id=([a-f0-9]{32})$/.exec(value);
    if (match) ids.add(match[1]);
  }
  await Promise.all([...ids].map(async id => {
    const object = await at(db, 'storageMediaObjects/' + id);
    if (object && object.ownerId === row.ownerId) updates['storageMediaObjects/' + id + '/state'] = 'hidden';
  }));
}

async function redactRsvpNote(db, row) {
  const fields = Object.keys(row.evidence || {}).filter(field => ['comment', 'uncertainReason'].includes(field));
  const result = await db.ref(row.path).transaction(current => {
    if (current == null) return current;
    if (fields.length && fields.every(field => current[field] === removed)) return current;
    if (digest(rsvpNoteEvidence(row.kind, current)) !== digest(row.evidence)) return;
    return {...current, ...Object.fromEntries(fields.map(field => [field, removed]))};
  });
  if (!result.committed || !result.snapshot.exists()) throw unavailable();
}

async function hide(db, row) {
  const {kind, itemId: id, path} = row;
  if (kind === 'message' || kind === 'band_message' || kind === 'event_message') return redactMessage(db, row);
  if (rsvpNoteKinds.has(kind)) return redactRsvpNote(db, row);
  if (kind === 'band_file') {
    const media = await at(db, 'storageMediaObjects/' + id);
    await db.ref().update({[path]: null, ...(media ? {['storageMediaObjects/' + id + '/state']: 'hidden'} : {})});
    return;
  }
  if (kind === 'listing' || kind === 'public_event') {
    const current = await at(db, path);
    const category = categories[kind];
    if (current && (current[category.owner] !== row.ownerId ||
        digest(snapshot(current, category.fields)) !== digest(row.evidence || {}))) throw unavailable();
    const updates = {[path]: null};
    if (kind === 'public_event' && row.ownerId) updates['users/' + row.ownerId + '/PublicEvents/' + id] = null;
    await hideOwnedMedia(db, row, updates);
    await db.ref().update(updates);
    return;
  }
  // Protected workflow records stay in place. Remove only the reported text and
  // public media/link fields; keep participants, schedule IDs, dates and RSVP.
  const sourcePath = kind === 'profile' ? 'users/' + id : kind === 'band_profile' ? 'Bands/' + id : path;
  const source = await at(db, sourcePath);
  if (!source) return;
  const updates = {};
  const fields = Object.keys(row.evidence || {});
  if (kind === 'band_event') {
    // Set only display content. RSVP, event identities, times and staffing stay intact.
    for (const field of eventFields) {
      if (source[field] != null) updates[path + '/' + field] = field.toLowerCase().includes('name') ||
        field === 'title' ? removed : null;
    }
    for (const [partKey, part] of Object.entries(source.rehearsals || {})) {
      if (!key(partKey) || !part || typeof part !== 'object') continue;
      for (const field of ['title', 'venue', 'location', 'description']) {
        if (part[field] != null) updates[path + '/rehearsals/' + partKey + '/' + field] =
          field === 'title' ? removed : null;
      }
    }
    if (Object.keys(updates).length) await db.ref().update(updates);
    return;
  }
  for (const field of fields) {
    if (['timestamp', 'Timestamp', 'EventType', 'eventType'].includes(field)) continue;
    const lower = field.charAt(0).toLowerCase() + field.slice(1);
    // Public-facing values need to be removed at their source as well.
    for (const subpath of kind === 'profile' || kind === 'band_profile'
      ? [field, lower, 'info/' + field, 'info/' + lower] : [field]) {
      updates[sourcePath + '/' + subpath] = null;
    }
  }
  if (kind === 'profile') updates['publicUserProfiles/' + id] = null;
  if (kind === 'band_profile') updates['publicBandProfiles/' + id] = null;
  if (kind === 'request' || kind === 'map_pin') {
    updates[path + '/Status'] = 'inactive';
    updates[path + '/moderated'] = true;
    for (const root of ['publicSubRequests', 'publicMapPinFeed']) updates[root + '/' + id] = null;
    const audience = await at(db, 'subRequestAudience/' + id);
    for (const uid of Object.keys(audience || {}).filter(key)) updates['userSubRequestFeed/' + uid + '/' + id] = null;
    updates['subRequestAudience/' + id] = null;
  }
  await hideOwnedMedia(db, row, updates);
  if (Object.keys(updates).length) await db.ref().update(updates);
}

async function suspend(admin, db, uid) {
  await db.ref('moderationSuspensions/' + uid).set(true);
  await admin.auth().updateUser(uid, {disabled: true});
  await admin.auth().revokeRefreshTokens(uid);
}

async function review(admin, db, uid, input) {
  if (!key(input.reportId) || !['dismiss', 'hide', 'suspend', 'approve', 'reject'].includes(input.decision)) {
    throw badInput();
  }
  const ref = db.ref('moderationReports/' + input.reportId);
  const candidate = (await ref.get()).val();
  if (candidate?.kind === 'map_audio' && !openAudioReport(candidate, uid)) throw unavailable();
  const apply = () => applyReview(admin, db, uid, input, ref);
  const personalHide = input.decision === 'hide' &&
    ['profile', 'listing', 'public_event', 'map_audio'].includes(candidate?.kind);
  return (candidate?.type === 'media' || personalHide) && candidate.ownerId
    ? withContentWrite(db, candidate.ownerId, apply)
    : apply();
}

async function applyReview(admin, db, uid, input, ref) {
  const lock = await ref.transaction(current => current == null ? current : current.status === 'pending' ?
    {...current, status: 'reviewing', reviewedBy: uid} : undefined);
  if (!lock.committed || !lock.snapshot.exists()) throw unavailable();
  const row = lock.snapshot.val();
  try {
    if (input.decision === 'suspend') {
      if (!row.ownerId || row.ownerId === uid) throw badInput();
      await suspend(admin, db, row.ownerId);
    } else if (row.type === 'media') {
      if (['approve', 'reject'].includes(input.decision)) {
        const {reviewMedia} = require('./storage_media');
        await reviewMedia(db, row, input.decision === 'approve');
      } else if (input.decision !== 'dismiss') throw badInput();
    } else if (row.kind === 'map_audio' && input.decision === 'hide') {
      // Revoke the immutable recording, not the event, slot or any replacement.
      const media = db.ref('storageMediaObjects/' + row.itemId);
      const change = await media.transaction(record => {
        // A cold RTDB transaction can start with null. Return null to retry
        // against the server value, never create a missing object.
        if (record == null) return null;
        if (record?.kind !== 'mapTrack' || record.ownerId !== row.ownerId ||
            !['ready', 'hidden'].includes(record.state)) return;
        return {...record, state: 'hidden'};
      });
      if (!change.committed || !change.snapshot.exists()) throw unavailable();
    } else if (input.decision === 'hide') await hide(db, row);
    else if (input.decision !== 'dismiss') throw badInput();
    await ref.update({status: input.decision, reviewedAt: Date.now()});
  } catch (error) {
    await ref.update({status: 'pending', reviewedBy: null});
    throw error;
  }
  return {ok: true};
}

async function handler(admin, request) {
  const uid = request.auth?.uid;
  if (!uid) throw new HttpsError('unauthenticated', 'Sign in to continue.');
  const db = admin.database();
  await assertActive(db, uid);
  const input = request.data || {};
  if (['queue', 'review'].includes(input.action) &&
      (request.auth.token?.ugcModerator !== true || !await currentModerator(admin, uid))) throw denied();
  switch (input.action) {
    case 'report': return report(db, uid, input);
    case 'block':
    case 'unblock': {
      if (!key(input.userId) || uid === input.userId) throw badInput();
      if (input.action === 'block') {
        try {
          await admin.auth().getUser(input.userId);
        } catch (error) {
          if (error?.code === 'auth/user-not-found') throw unavailable();
          throw error;
        }
      }
      await db.ref('userBlocks/' + uid + '/' + input.userId).set(
        input.action === 'block' ? {createdAt: Date.now()} : null);
      return {ok: true};
    }
    case 'blocks': {
      const rows = await at(db, 'userBlocks/' + uid);
      return {users: await Promise.all(Object.keys(rows || {}).filter(key).map(async userId => {
        const profile = await at(db, 'publicUserProfiles/' + userId);
        return {userId, name: profile?.DisplayName || profile?.Nickname || 'Unavailable profile'};
      }))};
    }
    case 'status': {
      const moderator = request.auth.token?.ugcModerator === true;
      const hasPending = moderator && (await db.ref('moderationReports').orderByChild('status')
        .equalTo('pending').limitToFirst(1).get()).exists();
      return {moderator, hasPending};
    }
    case 'queue': {
      const focus = input.reportId;
      if (focus != null && !key(focus)) throw badInput();
      const pending = focus ? {[focus]: await at(db, 'moderationReports/' + focus)} :
        (await db.ref('moderationReports').orderByChild('status').equalTo('pending').limitToFirst(100).get()).val();
      return {items: Object.entries(pending || {}).filter(([, row]) =>
        (!focus && row?.kind !== 'map_audio') || openAudioReport(row, uid)).map(([id, row]) => ({
        id, type: row.type, kind: row.kind, createdAt: row.createdAt, evidence: row.evidence,
        itemId: row.itemId, reason: row.reason, note: row.note, context: row.context,
        canSuspend: Boolean(row.ownerId && row.ownerId !== uid),
      }))};
    }
    case 'review':
      return review(admin, db, uid, input);
    default: throw badInput();
  }
}

module.exports = {eventChat, assertActive, contactAllowed, filterFields, filterText, handler, mediaKinds, requireContact, requireReviewedUpload};
