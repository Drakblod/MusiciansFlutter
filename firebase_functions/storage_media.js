'use strict';

const crypto = require('node:crypto');
const {Readable} = require('node:stream');
const {pipeline} = require('node:stream/promises');
const {HttpsError} = require('firebase-functions/v2/https');
const authority = require('./membership_authority');
const {validMember} = require('./band_membership_index');
const {assertActive, filterText, mediaKinds} = require('./user_safety');
const {openAudioReport, currentModerator} = require('./moderation_alerts');
const {withContentWrite} = require('./account_deletion');

const publicKind = kind => ['profilePicture', 'profileAudio', 'listingImage', 'eventImage'].includes(kind);
const imageTypes = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'];
const audioTypes = ['audio/mpeg', 'audio/mp4', 'audio/wav', 'audio/aac', 'audio/ogg'];

const CHUNK_BYTES = 4 * 1024 * 1024;
const SESSION_MS = 60 * 60 * 1000;
const objectId = value => typeof value === 'string' && /^[a-f0-9]{32}$/.test(value);
const denied = () => { throw new HttpsError('permission-denied', 'Media access denied.'); };

// A track is never public by URL. Verify the current publication AND its
// server-owned viewer feed on every read, including range and metadata reads.
async function authorizeTrack(db, uid, id, record, target) {
  if (!uid || !target?.targetId) denied();
  const key = authority.key(target.targetId);
  const event = target.source === 'public_calendar';
  if (!event && target.source !== 'substitute') denied();
  const get = async path => (await db.ref(path).get()).val();
  const {isValidCoordinate, isEventPast} = require('./event_projection');
  if (event) {
    const row = await get('PublicEvents/' + key);
    if (!row || row.mapTrackId !== id || row.createdBy !== record.ownerId || record.bandId ||
        row.status !== 'published' || row.moderated || row.isMock ||
        ['failed','unresolved'].includes(row.locationStatus) ||
        !isValidCoordinate(row.latitude, row.longitude) || isEventPast(row)) denied();
    if ((await get('publicMapEventFeed/event:public:' + key))?.mapTrackId !== id) denied();
    return;
  }
  const row = await get('SubRequests/' + key);
  if (!row || row.mapTrackId !== id || row.CreatorUserId !== record.ownerId ||
      !record.bandId || row.BandId !== record.bandId || row.showOnMapView !== true ||
      row.moderated || !['substitute', 'sub'].includes(authority.normalize(row.RequestType)) ||
      !['published','active','open'].includes(authority.normalize(row.Status)) ||
      row.IsSelected || row.AssignedUserId || row.NotificationMode === 'map_pin') denied();
  const own = uid === row.CreatorUserId;
  const privateFeed = row.SearchSource === 'favorites' || row.searchSource === 'favorites' ||
      row.IsFavoritesOnly === true || row.isFavoritesOnly === true;
  const feed = (own ? await get('creatorSubRequestFeed/' + uid + '/' + key) : null) ||
      await get('userSubRequestFeed/' + uid + '/' + key) ||
      (!privateFeed && await get('publicSubRequests/' + key));
  if (!feed || feed.mapTrackId !== id || feed.showOnMapView !== true ||
      !isValidCoordinate(feed.latitude, feed.longitude)) denied();
  const day = String(feed.date || '').split('T')[0];
  const end = feed.endTime || feed.startTime;
  if (day && end) {
    let cutoff = Date.parse(day + 'T' + end);
    if (feed.startTime && end < feed.startTime) cutoff += 86400000;
    if (Number.isFinite(cutoff) && cutoff <= Date.now()) denied();
  }
}

async function validateSubTrack(db, uid, bandId, slot) {
  if (slot.mapTrackId == null) return;
  if (!objectId(slot.mapTrackId) || !bandId || slot.showOnMapView !== true ||
      !['substitute','sub'].includes(authority.normalize(slot.RequestType || slot.requestType)) ||
      (slot.NotificationMode || slot.notificationMode) === 'map_pin') denied();
  const track = (await db.ref('storageMediaObjects/' + slot.mapTrackId).get()).val();
  if (track?.kind !== 'mapTrack' || track.ownerId !== uid || track.bandId !== bandId ||
      !['pending','ready'].includes(track.state)) denied();
}

async function authorize(db, uid, record, action) {
  if (!uid || !record || !mediaKinds.has(record.kind)) denied();
  if (record.kind === 'mapTrack') {
    if (record.ownerId !== uid || action === 'read') denied();
    // Match publishSubRequestGroup's explicit standalone sentinels. An
    // absent band is reserved for Event Calendar, never for a substitute.
    if (record.bandId != null && !['freelance','standalone'].includes(record.bandId)) {
      await authority.requireManager(db, record.bandId, uid);
    }
    return;
  }
  if (publicKind(record.kind)) {
    if (uid !== record.ownerId) denied();
    return;
  }
  if (record.kind === 'band') {
    authority.bandKey(record.bandId);
    const member = (await db.ref(`Bands/${record.bandId}/Members_band/${uid}`).get()).val();
    const aliasesAgree = !(member?.Status != null && member?.status != null &&
      authority.normalize(member.Status) !== authority.normalize(member.status));
    if (!validMember(member) || !aliasesAgree) denied();
    if (action === 'delete' && record.ownerId !== uid && !authority.manager(member)) denied();
    if (action === 'write' && record.ownerId !== uid) denied();
    return;
  }
  await authority.authorizeMapPin(db, uid, {
    CreatorUserId: record.ownerId,
    ...(record.bandId == null ? {} : {BandId: record.bandId}),
  });
  if (action === 'read' && record.ownerId !== uid) denied();
}

async function publicMap(db, id, record) {
  if (record?.kind !== 'map' || !record.pinId) return false;
  const pin = (await db.ref(`SubRequests/${record.pinId}`).get()).val();
  return pin?.NotificationMode === 'map_pin' && pin?.MediaObjectId === id &&
    ['open', 'active', 'published'].includes(String(pin.Status || '').toLowerCase());
}

// Binding is committed in the same multi-location write as the canonical pin.
// An opaque upload ID never authorizes publication by itself.
async function bindMap(db, uid, pinId, bandId, value, projectId) {
  if (typeof value !== 'string') return null;
  let id = value.startsWith('secure-media:') ? value.slice(13) : null;
  const base = `https://europe-west1-${projectId}.cloudfunctions.net/storageMedia`;
  if (!id && value.startsWith(base)) {
    const url = new URL(value);
    if (url.origin + url.pathname !== base) denied();
    id = url.searchParams.get('id');
  }
  if (!id) return null; // Legacy remote URLs are handled separately by the publisher.
  if (!objectId(id)) denied();
  const record = (await db.ref(`storageMediaObjects/${id}`).get()).val();
  if (record?.kind !== 'map' || !['ready', 'pending'].includes(record.state) ||
      (record.bandId ?? null) !== (bandId ?? null) ||
      (record.pinId && record.pinId !== pinId)) denied();
  await authorize(db, uid, record, 'delete');
  if (!record.pinId && record.ownerId !== uid) denied();
  return {id, url:`${base}?id=${id}`, path:`storageMediaObjects/${id}/pinId`};
}

async function begin(db, uid, data) {
  if (!uid || !data || !mediaKinds.has(data.kind)) denied();
  await assertActive(db, uid);
  if (publicKind(data.kind) &&
      !(data.kind === 'profileAudio' ? audioTypes : imageTypes).includes(data.contentType)) {
    throw new HttpsError('invalid-argument', 'This media format is not supported.');
  }
  if (data.kind === 'mapTrack') {
    if (!audioTypes.includes(data.contentType) || data.byteLength > 10 * 1024 * 1024 ||
        typeof data.trackTitle !== 'string' || !data.trackTitle.trim() || data.trackTitle.length > 120 ||
        typeof data.trackInfo !== 'string' || data.trackInfo.length > 500) {
      throw new HttpsError('invalid-argument', 'Invalid map audio.');
    }
    filterText(data.trackTitle, data.trackInfo);
  }
  filterText(data.fileName);
  if (typeof data.fileName !== 'string' || !data.fileName.trim() ||
      data.fileName.length > 255 || /[\x00-\x1f]/.test(data.fileName) ||
      !Number.isSafeInteger(data.byteLength) || data.byteLength <= 0 || data.byteLength > 50 * 1024 * 1024 ||
      typeof data.contentType !== 'string' || !/^[\w.+-]+\/[\w.+-]+$/.test(data.contentType)) {
    throw new HttpsError('invalid-argument', 'Invalid media upload.');
  }
  const id = crypto.randomBytes(16).toString('hex');
  const record = {kind:data.kind, ownerId:uid, bandId:data.bandId ?? null,
    ...(data.kind === 'mapTrack' ? {trackTitle:data.trackTitle.trim(), trackInfo:data.trackInfo.trim()} : {}),
    fileName:data.fileName, contentType:data.contentType, byteLength:data.byteLength,
    expiresAt:Date.now() + SESSION_MS, state:'uploading'};
  await authorize(db, uid, record, 'write');
  if (record.kind === 'mapTrack' || record.kind === 'map') {
    await authority.requireMapPermission(db, record.bandId);
  }
  await db.ref(`storageUploadSessions/${id}`).set(record);
  return {id, chunkBytes:CHUNK_BYTES};
}

async function session(db, uid, id) {
  if (!objectId(id)) denied();
  const record = (await db.ref(`storageUploadSessions/${id}`).get()).val();
  if (!record || record.ownerId !== uid || record.expiresAt <= Date.now()) denied();
  await assertActive(db, uid);
  await authorize(db, uid, record, 'write');
  return record;
}

async function part(db, bucket, uid, id, index, bytes) {
  const record = await session(db, uid, id);
  const count = Math.ceil(record.byteLength / CHUNK_BYTES);
  if (record.state !== 'uploading' || !Number.isSafeInteger(index) || index < 0 || index >= count ||
      bytes.length !== Math.min(CHUNK_BYTES, record.byteLength - index * CHUNK_BYTES)) {
    throw new HttpsError('invalid-argument', 'Invalid upload part.');
  }
  const hash = crypto.createHash('sha256').update(bytes).digest('hex');
  const previous = record.parts?.[index];
  if (previous && previous.hash !== hash) {
    throw new HttpsError('failed-precondition', 'Upload part changed.');
  }
  // Content addressing makes retried and concurrent identical parts immutable.
  await bucket.file(`privateMediaParts/${id}/${index}_${hash}`).save(bytes, {resumable:false});
  const result = await db.ref(`storageUploadSessions/${id}/parts/${index}`).transaction(
    current => current && current.hash !== hash ? undefined : {hash, size:bytes.length});
  if (!result.committed) throw new HttpsError('failed-precondition', 'Upload part changed.');
}

async function finish(db, bucket, uid, id) {
  const record = await session(db, uid, id);
  const ready = (await db.ref(`storageMediaObjects/${id}`).get()).val();
  if (ready) return {id};
  const count = Math.ceil(record.byteLength / CHUNK_BYTES);
  if (Object.keys(record.parts || {}).length !== count) {
    throw new HttpsError('failed-precondition', 'Upload is incomplete.');
  }
  const lease = crypto.randomBytes(16).toString('hex');
  const lock = await db.ref(`storageUploadSessions/${id}/lease`).transaction(current =>
    current && current.expiresAt > Date.now() ? undefined : {id:lease, expiresAt:Date.now()+SESSION_MS});
  if (!lock.committed) throw new HttpsError('aborted', 'Upload finalization is in progress.');
  const path = `privateMedia/${id}/${lease}`;
  try {
    async function* chunks() {
      for (let index = 0; index < count; index++) {
        const info = record.parts[index];
        if (!info || info.size !== Math.min(CHUNK_BYTES, record.byteLength-index*CHUNK_BYTES)) {
          throw new HttpsError('failed-precondition', 'Upload is incomplete.');
        }
        yield* bucket.file(`privateMediaParts/${id}/${index}_${info.hash}`).createReadStream();
      }
    }
    await pipeline(Readable.from(chunks()), bucket.file(path).createWriteStream({
      resumable:false, metadata:{contentType:record.contentType, cacheControl:'private, no-store'},
    }));
    await authorize(db, uid, record, 'write');
    const current = (await db.ref(`storageUploadSessions/${id}/lease`).get()).val();
    if (current?.id !== lease) throw new HttpsError('aborted', 'Upload lease changed.');
    const {parts, lease:unusedLease, ...metadata} = record;
    const updates = {
      ['storageMediaObjects/' + id]: {...metadata, path, state: 'pending'},
      ['storageUploadSessions/' + id + '/state']: 'ready',
    };
    if (record.kind !== 'band') updates['moderationReports/media_' + id] = mediaReview(id, record);
    await db.ref().update(updates);
    // A completed upload is immutable; retries return its ready object. Parts
    // are implementation intermediates, not retained copies of private files.
    for (const [index, info] of Object.entries(parts)) {
      await bucket.file(`privateMediaParts/${id}/${index}_${info.hash}`).delete({ignoreNotFound:true});
    }
    return {id};
  } finally {
    await db.ref(`storageUploadSessions/${id}/lease`).transaction(value => value?.id === lease ? null : undefined);
  }
}

function mediaReview(id, record) {
  return {type: 'media', status: 'pending', kind: record.kind, itemId: id,
    ownerId: record.ownerId, createdAt: Date.now(),
    evidence: {fileName: record.fileName, contentType: record.contentType, byteLength: record.byteLength,
      ...(record.kind === 'mapTrack' ? {trackTitle:record.trackTitle, trackInfo:record.trackInfo} : {})}};
}

async function reviewMedia(db, row, approve) {
  const id = row.itemId;
  if (!objectId(id)) denied();
  const record = (await db.ref('storageMediaObjects/' + id).get()).val();
  const state = approve ? 'ready' : 'hidden';
  if (!record || record.ownerId !== row.ownerId || record.kind !== row.kind) denied();
  if (record.state === state) return;
  if (record.state !== 'pending') denied();
  const updates = {['storageMediaObjects/' + id + '/state']: state};
  if (approve && record.kind === 'band') {
    await authorize(db, record.ownerId, record, 'write');
    if (typeof record.category !== 'string') denied();
    updates['files/' + record.bandId + '/' + id] = {
      FileName: record.fileName, FileUrl: 'secure-media:' + id, UploadedBy: record.ownerId,
      UploadedAt: Date.now(), Category: record.category,
    };
  }
  await db.ref().update(updates);
}

async function readable(db, uid, id, moderator = false, target = null, ownerStatus = false) {
  if (!objectId(id)) denied();
  const record = (await db.ref(`storageMediaObjects/${id}`).get()).val();
  if (moderator && target?.reportId != null) {
    if (typeof target.reportId !== 'string' || !/^[a-f0-9]{64}$/.test(target.reportId)) denied();
    const row = (await db.ref('moderationReports/' + target.reportId).get()).val();
    if (!openAudioReport(row, uid) || row.itemId !== id || record?.kind !== 'mapTrack' ||
        record.state !== 'ready' || record.ownerId !== row.ownerId) denied();
    return record;
  }
  if (moderator && record?.state === 'pending') return record;
  // A metadata-only owner request may see a decision for this exact
  // publication, never a path, title, size or content of an unapproved file.
  if (ownerStatus && uid && record?.kind === 'mapTrack' && uid === record.ownerId &&
      ['pending', 'hidden'].includes(record.state)) {
    await authorizeTrack(db, uid, id, record, target);
    return {reviewStatus: record.state === 'pending' ? 'pending' : 'rejected'};
  }
  if (!record || record.state !== 'ready') denied();
  if (record.kind === 'mapTrack') {
    await authorizeTrack(db, uid, id, record, target);
    return record;
  }
  if (publicKind(record.kind)) return record;
  if (!await publicMap(db, id, record)) await authorize(db, uid, record, 'read');
  return record;
}

function handler(admin) {
  return async (request, response) => {
    try {
      const db = admin.database();
      const bucket = admin.storage().bucket();
      const bearer = request.get('authorization');
      const identity = bearer?.startsWith('Bearer ')
        ? await admin.auth().verifyIdToken(bearer.slice(7), true) : null;
      const uid = identity?.uid;
      if (uid) await assertActive(db, uid);
      const id = request.query.id;
      const action = request.query.action;
      response.set('Cache-Control', 'private, no-store');
      // Deploy storageMedia last so older servers keep the optional picker off.
      if (request.method === 'GET' && action === 'capabilities') {
        if (!uid) denied();
        response.json({mapTrack: true});
        return;
      }
      if (request.method === 'GET' || request.method === 'HEAD') {
        const isReview = request.query.review === 'true';
        if (isReview && (identity?.ugcModerator !== true || !await currentModerator(admin, uid))) denied();
        const ownerStatus = action === 'metadata' && request.method === 'GET' &&
          !isReview && request.query.includeReviewStatus === 'true';
        const record = await readable(db, uid, id, isReview, request.query, ownerStatus);
        if (action === 'metadata') {
          if (ownerStatus && record.reviewStatus) {
            response.json({reviewStatus: record.reviewStatus});
            return;
          }
          response.json({byteLength:record.byteLength, contentType:record.contentType,
            ...(ownerStatus && record.kind === 'mapTrack' && uid === record.ownerId
              ? {reviewStatus: 'approved'} : {}),
            ...(record.kind === 'mapTrack' ? {trackTitle:record.trackTitle, trackInfo:record.trackInfo} : {})});
          return;
        }
        response.type(record.contentType);
        response.set('X-Content-Type-Options', 'nosniff');
        response.set('Accept-Ranges', 'bytes');
        response.set('Content-Disposition', `attachment; filename*=UTF-8''${encodeURIComponent(record.fileName)}`);
        if (request.method === 'HEAD') {
          response.set('Content-Length', String(record.byteLength));response.end();return;
        }
        let start = 0, end = record.byteLength - 1;
        const range = request.get('range');
        if (range) {
          const match = /^bytes=(\d*)-(\d*)$/.exec(range);
          if (!match || (!match[1] && !match[2])) {
            response.status(416).end();return;
          }
          if (!match[1]) start = Math.max(0, record.byteLength - Number(match[2]));
          else {
            start = Number(match[1]);
            if (match[2]) end = Math.min(end, Number(match[2]));
          }
          if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start > end || start >= record.byteLength) {
            response.set('Content-Range',`bytes */${record.byteLength}`);response.status(416).end();return;
          }
        }
        // Stay below the Functions streaming response ceiling. Audio clients
        // use byte ranges; private file downloads explicitly fetch each chunk.
        end = Math.min(end, start + CHUNK_BYTES - 1);
        if (range || end < record.byteLength - 1) {
          response.status(206).set('Content-Range',`bytes ${start}-${end}/${record.byteLength}`);
        }
        response.set('Content-Length',String(end-start+1));
        await pipeline(bucket.file(record.path).createReadStream({start,end}), response);
        return;
      }
      if (!uid) denied();
      const result = await withContentWrite(db, uid, async () => {
        if (request.method === 'POST' && action === 'begin') {
          return begin(db, uid, request.body);
        } else if (request.method === 'PUT' && action === 'part') {
          await part(db, bucket, uid, id, Number(request.query.index), request.rawBody);
          return {success:true};
        } else if (request.method === 'POST' && action === 'finish') {
          return finish(db, bucket, uid, id);
        } else if (request.method === 'POST' && action === 'register-band-file') {
          if (!objectId(id)) denied();
          const record = (await db.ref('storageMediaObjects/' + id).get()).val();
          if (record?.kind !== 'band' || record.ownerId !== uid || record.bandId !== request.body?.bandId) denied();
          await authorize(db, uid, record, 'write');
          const category = request.body?.category;
          if (typeof category !== 'string' || category.length > 100) denied();
          filterText(category);
          if (record.state === 'ready' && record.category === category) {
            return {success:true};
          }
          if (record.state !== 'pending') denied();
          await db.ref('storageMediaObjects/' + id + '/category').set(category);
          await db.ref('moderationReports/media_' + id).transaction(current => current || mediaReview(id, record));
          return {success:true};
        } else if (request.method === 'DELETE' && objectId(id)) {
          const record = (await db.ref(`storageMediaObjects/${id}`).get()).val();
          if (request.query.bandId != null && record?.bandId !== request.query.bandId) denied();
          await authorize(db, uid, record, 'delete');
          await db.ref(`storageMediaObjects/${id}/state`).set('deleting');
          await bucket.file(record.path).delete({ignoreNotFound:true});
          const updates = {[`storageMediaObjects/${id}`]:null};
          if (record.kind === 'band') updates[`files/${record.bandId}/${id}`] = null;
          await db.ref().update(updates);
          return {success:true};
        }
        return null;
      });
      if (result === null) response.status(400).json({error:'Invalid media request.'});
      else response.json(result);
    } catch (error) {
      if (response.headersSent) { response.destroy(); return; }
      const status = error?.code === 'invalid-argument' ? 400 :
        ['permission-denied','unauthenticated'].includes(error?.code) ? 403 : 409;
      response.status(status).json({error:'Media operation unavailable for your current access.'});
    }
  };
}

module.exports = {CHUNK_BYTES, validateSubTrack, authorize, publicMap, bindMap, begin, part, finish, readable, handler, reviewMedia};
