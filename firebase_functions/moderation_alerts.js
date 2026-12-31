'use strict';

const delivery = require('./notification_delivery');

function openAudioReport(row, uid) {
  return row?.type === 'report' && row.kind === 'map_audio' &&
    row.status === 'pending' && row.ownerId !== uid && row.reporterId !== uid;
}

// Auth custom claims are the only moderator roster. Never treat a band role,
// client preference, or a stale ID token as evidence of current access.
async function currentModerator(admin, uid) {
  if (!delivery.safeKey(uid)) return false;
  try {
    const user = await admin.auth().getUser(uid);
    return !user.disabled && user.customClaims?.ugcModerator === true &&
      !(await admin.database().ref('moderationSuspensions/' + uid).get()).val();
  } catch (error) {
    if (error.code === 'auth/user-not-found') return false;
    throw error;
  }
}

function notificationOptions(admin, request, defaults) {
  let check;
  return {...defaults, canModerate: uid => {
    if (request.auth?.uid !== uid || request.auth.token?.ugcModerator !== true) return false;
    return check ??= currentModerator(admin, uid);
  }};
}

async function notifyAudioReport(admin, reportId, row) {
  if (!openAudioReport(row, null) || !delivery.safeKey(reportId)) return;
  const db = admin.database();
  // Page through claims only on a new audio complaint. Do not copy the
  // directory into RTDB or log account details. Delivery claims dedupe retries.
  let pageToken;
  do {
    const page = await admin.auth().listUsers(1000, pageToken);
    for (const user of page.users) {
      const uid = user.uid;
      if (user.disabled || user.customClaims?.ugcModerator !== true || !openAudioReport(row, uid)) continue;
      const canPublish = async () => openAudioReport(
        (await db.ref('moderationReports/' + reportId).get()).val(), uid,
      ) && await currentModerator(admin, uid);
      await delivery.publish(db, admin.messaging(), uid, 'audio_report', reportId, {reportId}, {canPublish});
    }
    pageToken = page.pageToken;
  } while (pageToken);
}

module.exports = {openAudioReport, currentModerator, notificationOptions, notifyAudioReport};
