'use strict';

const {randomUUID} = require('node:crypto');
const {HttpsError} = require('firebase-functions/v2/https');

const statePath = uid => 'accountContentState/' + uid;

// Register the whole write, including Storage writes, before deletion can
// close admission. A failed operation releases its entry; an invocation
// whose outcome is unknown leaves it for operator reconciliation.
async function withContentWrite(db, uid, write) {
  const operation = randomUUID();
  const state = db.ref(statePath(uid));
  const admission = await state.transaction(current => current?.deleting ? undefined : {
    ...current,
    writes: {...current?.writes, [operation]: Date.now()},
  });
  if (!admission.committed) throw new HttpsError('failed-precondition', 'Account deletion has started.');
  try {
    return await write();
  } finally {
    await state.child('writes/' + operation).remove();
  }
}

async function reserveDeletion(db, uid) {
  const reservation = await db.ref(statePath(uid)).transaction(current => {
    if (current?.writes && Object.keys(current.writes).length) return;
    return {...current, deleting: current?.deleting ?? Date.now()};
  });
  if (!reservation.committed) {
    throw new HttpsError('failed-precondition',
      'A content operation is still being processed. Try deleting your account again.',
      {reason:'account-content-busy'});
  }
}

async function ownedRecords(db, path, ownerField, uid) {
  return (await db.ref(path).orderByChild(ownerField).equalTo(uid).get()).val() || {};
}

async function ownedListings(db, uid) {
  const [current, legacy] = await Promise.all(['userId', 'UserId'].map(field =>
    ownedRecords(db, 'marketplaceListings', field, uid)));
  return Object.entries({...legacy, ...current}).filter(([, row]) =>
    (row.userId ?? row.UserId) === uid && (row.UserId == null || row.UserId === uid));
}

async function deleteObjects(bucket, prefix, matches = () => true) {
  const [files] = await bucket.getFiles({prefix});
  for (const file of files) {
    if (matches(file.name.slice(prefix.length))) await file.delete({ignoreNotFound: true});
  }
}

function sharedMedia(row) {
  if (row.state !== 'ready') return false;
  return row.kind === 'band' || (row.kind === 'map' && row.bandId != null);
}

async function cleanupOwnedContent(db, bucket, uid) {
  const [listings, events, media, sessions] = await Promise.all([
    ownedListings(db, uid),
    ownedRecords(db, 'PublicEvents', 'createdBy', uid),
    ownedRecords(db, 'storageMediaObjects', 'ownerId', uid),
    ownedRecords(db, 'storageUploadSessions', 'ownerId', uid),
  ]);
  const updates = {
    ['publicUserProfiles/' + uid]: null,
    ['userMapEventFeed/' + uid]: null,
  };

  // Ownership comes from the object namespace or the canonical parent.
  // Never interpret a user-supplied media URL as authority to delete it.
  for (const kind of ['profilePictures', 'profileAudio', 'marketplaceImages', 'publicEventImages']) {
    await deleteObjects(bucket, 'publicMedia/' + kind + '/' + uid + '/');
  }
  await deleteObjects(bucket, 'profileAudio/' + uid + '/', name => /^snippet_\d+\.mp3$/.test(name));
  await deleteObjects(bucket, 'profilePictures/profile_' + uid + '_', name => /^\d+\.jpg$/.test(name));
  for (const [id] of listings) {
    await deleteObjects(bucket, 'marketplaceImages/' + id + '/', name => /^image_\d+_\d+\.jpg$/.test(name));
    updates['marketplaceListings/' + id] = null;
  }
  for (const id of Object.keys(events)) {
    await deleteObjects(bucket, 'publicEventImages/' + id + '/', name => /^cover_\d+\.jpg$/.test(name));
    updates['PublicEvents/' + id] = null;
    updates['publicMapEventFeed/event:public:' + id] = null;
    updates['mapEventProjectionIndex/public:' + id] = null;
  }

  for (const id of new Set([...Object.keys(media), ...Object.keys(sessions)])) {
    // IDs and prefixes are issued by storageMedia, never taken from an object URL or record path.
    if (!/^[a-f0-9]{32}$/.test(id)) continue;
    if (media[id] && sharedMedia(media[id])) {
      await deleteObjects(bucket, 'privateMediaParts/' + id + '/');
    } else {
      await deleteObjects(bucket, 'privateMedia/' + id + '/');
      await deleteObjects(bucket, 'privateMediaParts/' + id + '/');
      updates['storageMediaObjects/' + id] = null;
      const report = (await db.ref('moderationReports/media_' + id).get()).val();
      if (report?.type === 'media' && report.ownerId === uid && report.itemId === id && report.status === 'pending') {
        updates['moderationReports/media_' + id] = null;
      }
    }
    updates['storageUploadSessions/' + id] = null;
  }
  return updates;
}

module.exports = {withContentWrite, reserveDeletion, cleanupOwnedContent};
