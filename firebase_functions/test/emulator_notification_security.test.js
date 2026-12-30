'use strict';

const assert = require('node:assert/strict');
const { createHash, randomBytes } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const admin = require('firebase-admin');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { initializeApp, deleteApp } = require('firebase/app');
const { getAuth, connectAuthEmulator, signInAnonymously } = require('firebase/auth');
const { getFunctions, connectFunctionsEmulator, httpsCallable } = require('firebase/functions');
const delivery = require('../notification_delivery');

const project = 'demo-musicians-test';
const legacyReminder = { notification: { sound: 'reminder_rsvp', channelId: 'rsvp_reminder_channel' } };
const notFound = error => error.code === 'functions/not-found';
const get = async (db, path) => (await db.ref(path).get()).val();
const idFor = (uid, type, key) => createHash('sha256')
  .update(JSON.stringify([uid, type, key])).digest('hex');

describe('Native notification payloads and sound resources', () => {
  const root = path.join(__dirname, '../..');
  const read = name => fs.readFileSync(path.join(root, name));
  const native = read('android/app/src/main/kotlin/com/musiciansonly/musicians_flutter/MainActivity.kt').toString();
  const ios = read('ios/Runner.xcodeproj/project.pbxproj').toString();
  const mappings = [
    ['gig_request', 'gig_request_channel', ['sub_request_invite', 'grouped_sub_request']],
    ['gig_response', 'gig_response_channel', ['sub_request_response', 'session_application', 'session_application_status']],
    ['event_rsvp', 'rsvp_reminder_channel', ['event_invite', 'event_reminder', 'event_threshold',
      'event_ready_to_finalize', 'event_published', 'event_reminder_sent']],
    ['gig_confirmed', 'finalized_gig_channel', ['gig_finalized']],
  ];
  it('uses fixed activity titles and includes only opaque routing data', () => {
    const titles = [
      ['sub_request_invite', 'Substitute Request'],
      ['grouped_sub_request', 'Substitute Request'],
      ['sub_request_response', 'Substitute Request Response'],
      ['event_published', 'Event Published'],
      ['event_reminder_sent', 'RSVP Reminder Sent'],
      ['event_invite', 'Event Request'],
      ['event_finalized', 'Event Finalized'],
      ['event_reminder', 'Event Request'],
      ['event_ready_to_finalize', 'Event Ready to Finalize'],
      ['gig_finalized', 'Gig Confirmed'],
      ['session_application', 'Collab Application'],
      ['session_application_status', 'Collab Application Update'],
      ['band_section_chat', 'New Band Message'],
      ...['system', 'sound_test', 'event_threshold', 'unknown', '__proto__']
        .map(type => [type, 'New activity in Musicians']),
    ];
    const recipient = {
      token: 'device-token', userId: 'private-user-id', soundProfile: 'ios-v2',
      bandId: 'private-band-id', name: 'private name', date: 'private date',
      description: 'private description', response: 'private response',
    };
    for (const [type, title] of titles) {
      const payload = delivery.messageFor(recipient, 'opaque-id', type);
      assert.deepEqual(payload.notification, { title, body: 'Open the app to view details.' });
      assert.deepEqual(payload.data, { schemaVersion: '2', notificationId: 'opaque-id', type });
      assert.deepEqual(Object.keys(payload).sort(), ['android', 'apns', 'data', 'notification', 'token']);
      assert.doesNotMatch(JSON.stringify(payload), /private/);
    }
  });
  for (const [name, channel, types] of mappings) {
    it(`packages and maps ${name} on both native platforms and the tester`, () => {
      const stem = `notification_${name}_v2`;
      const file = `${stem}.wav`;
      const android = read(`android/app/src/main/res/raw/${file}`);
      assert.equal(android.toString('ascii', 0, 4), 'RIFF');
      assert.equal(android.toString('ascii', 8, 12), 'WAVE');
      assert.equal(android.readUInt16LE(20), 1);
      assert.equal(android.readUInt16LE(22), 1);
      assert.equal(android.readUInt32LE(24), 44100);
      assert.equal(android.readUInt16LE(34), 16);
      assert.deepEqual(read(`ios/Runner/${file}`), android);
      assert.deepEqual(read(`assets/audio/${file}`), android);
      assert.ok(native.includes(`Triple("${channel}_v2",`));
      assert.ok(native.includes(`"${stem}"`));
      assert.equal(ios.split('\n').filter(line =>
        line.trim().endsWith(`/* ${file} in Resources */,`)).length, 1);
      for (const type of types) {
        assert.deepEqual(delivery.messageFor({ soundProfile: 'android-v2' }, 'id', type).android.notification,
          { sound: stem, channelId: `${channel}_v2` });
        assert.equal(delivery.messageFor({ soundProfile: 'ios-v2' }, 'id', type).apns.payload.aps.sound, file);
      }
    });
  }

  it('uses the system sound for unknown mappings and never forwards supplied filenames or channels', () => {
    assert.ok(native.includes('Triple("chat_notifications_v2", "Band Section Messages", null)'));
    assert.ok(native.includes('RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)'));
    assert.ok(native.includes('"event_notifications"'));
    assert.doesNotMatch(read('android/app/src/main/AndroidManifest.xml').toString(),
      /com\.google\.firebase\.messaging\.default_notification_channel_id/);
    const payload = delivery.messageFor({
      soundProfile: 'android-v2', android: { notification: { sound: 'guitarsound', channelId: 'event_notifications' } },
    }, 'id', 'sound_test', 'unapproved.wav');
    assert.deepEqual(payload.android.notification, { sound: 'default', channelId: 'chat_notifications_v2' });
    assert.equal(payload.apns.payload.aps.sound, 'default');
    assert.equal(delivery.testSoundPlatform('reminder_72h', 'android-v2').sound, 'notification_event_rsvp_v2');
    assert.equal(delivery.testSoundPlatform('constructor', 'android-v2'), null);
  });
});

async function waitForRow(db, uid, id, write) {
  const ref = db.ref(`notificationFeedV2/${uid}/${id}`);
  let listener;
  try {
    const arrived = new Promise((resolve, reject) => {
      listener = ref.on('value', snap => { if (snap.exists()) resolve(snap.val()); }, reject);
    });
    await write();
    return await arrived;
  } finally {
    ref.off('value', listener);
  }
}

async function waitForRoute(db, uid, predicate, write) {
  const ref = db.ref(`notificationRoutesV2/${uid}`);
  let listener;
  try {
    const arrived = new Promise((resolve, reject) => {
      listener = ref.on('value', snap => {
        const match = Object.entries(snap.val() || {}).find(([, route]) => predicate(route));
        if (match) resolve(match[0]);
      }, reject);
    });
    await write();
    return await arrived;
  } finally {
    ref.off('value', listener);
  }
}

for (const rules of ['database.rules.json', 'database.transitional.rules.json']) {
  describe(`Notification ownership and routing — ${rules}`, function () {
    this.timeout(90_000);
    let adminApp, db, env, a, b, outsider, suffix;
    const clients = [];

    async function client() {
      const app = initializeApp({ projectId: project, apiKey: 'emulator-only' }, randomBytes(8).toString('hex'));
      clients.push(app);
      const auth = getAuth(app);
      connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
      const { user } = await signInAnonymously(auth);
      const functions = getFunctions(app, 'europe-west1');
      connectFunctionsEmulator(functions, '127.0.0.1', 5001);
      return {
        uid: user.uid,
        call: async (name, data = {}) => (await httpsCallable(functions, name)(
          data.ownEventSubstitute ? data : {accountUid: user.uid, ...data},
        )).data,
        rulesDb: env.authenticatedContext(user.uid).database(),
      };
    }

    before(async () => {
      assert.equal(globalThis.__EMULATOR_ISOLATION_GUARD_ACTIVE__, true);
      assert.equal(process.env.GCLOUD_PROJECT, project);
      suffix = randomBytes(5).toString('hex');
      adminApp = admin.initializeApp({
        projectId: project, databaseURL: `http://127.0.0.1:9000?ns=${project}`,
      }, `notifications_${suffix}`);
      db = adminApp.database();
      env = await initializeTestEnvironment({
        projectId: project, database: {
          host: '127.0.0.1', port: 9000,
          rules: fs.readFileSync(path.join(__dirname, '../..', rules), 'utf8'),
        },
      });
      [a, b, outsider] = await Promise.all([client(), client(), client()]);
    });

    after(async () => {
      await Promise.all(clients.map(deleteApp));
      await env?.cleanup();
      await adminApp?.delete();
    });

    it('atomically transfers one installation without logout and rejects stale operations', async () => {
      const installation = randomBytes(16).toString('hex');
      const proof = randomBytes(32).toString('hex');
      const token = randomBytes(32).toString('base64url');
      const reg = { installation, proof, token, sequence: 1 };
      await a.call('registerNotificationInstallation', reg);
      await a.call('registerNotificationInstallation', reg);
      await assert.rejects(() => b.call('registerNotificationInstallation', {
        ...reg, accountUid: a.uid,
      }), error => error.code === 'functions/permission-denied');
      const [old] = await delivery.recipients(db, [a.uid]);
      assert.ok(old);
      await assert.rejects(() => outsider.call('registerNotificationInstallation', {
        ...reg, installation: randomBytes(16).toString('hex'),
      }), error => error.code === 'functions/failed-precondition');
      await b.call('registerNotificationInstallation', { ...reg, sequence: 2 });
      await assert.rejects(() => a.call('registerNotificationInstallation', reg),
        error => error.code === 'functions/failed-precondition');
      assert.equal((await a.call('unregisterNotificationInstallation', { installation, proof, sequence: 3 })).success, false);
      assert.deepEqual(await delivery.recipients(db, [a.uid]), []);
      const [owner] = await delivery.recipients(db, [b.uid]);
      assert.equal(owner.installation, installation);
      const sent = [];
      const messaging = { send: async payload => { sent.push(payload); return 'accepted'; } };
      assert.deepEqual(await delivery.deliver(db, messaging, old, 'old-id', 'event_invite'),
        { success: false, superseded: true });
      assert.equal(sent.length, 0);
      const next = randomBytes(32).toString('base64url');
      await b.call('registerNotificationInstallation', { ...reg, sequence: 4, token: next });
      assert.equal(await delivery.stillCurrent(db, owner), false);
      await delivery.removeInvalid(db, owner, { code: 'messaging/registration-token-not-registered' });
      assert.equal((await delivery.recipients(db, [b.uid]))[0].token === next, true);
      const remove = { installation, proof, sequence: 5 };
      await b.call('unregisterNotificationInstallation', remove);
      assert.equal((await b.call('unregisterNotificationInstallation', remove)).success, true);
      assert.deepEqual(await delivery.recipients(db, [b.uid]), []);
    });

    it('revokes account bindings and feed on deletion without invalidating transferred generations', async () => {
      const subject = await client();
      const successor = await client();
      const binding = () => ({
        installation: randomBytes(16).toString('hex'),
        proof: randomBytes(32).toString('hex'),
        token: randomBytes(32).toString('base64url'),
        sequence: 1,
      });
      const [sameInstallation, newInstallation, transferred] = Array.from({ length: 3 }, binding);
      for (const row of [sameInstallation, newInstallation, transferred]) {
        await subject.call('registerNotificationInstallation', row);
      }
      await successor.call('registerNotificationInstallation', { ...transferred, sequence: 2 });
      const oldRecipients = await delivery.recipients(db, [subject.uid]);
      assert.equal(oldRecipients.length, 2);
      const registry = 'notificationTokenRegistry';
      const tokenKey = token => createHash('sha256').update(token).digest('hex');
      const legacy = `userNotifications/${subject.uid}/historical`;
      const feedPaths = ['notificationFeedV2', 'notificationRoutesV2', 'notificationFeedSignals'];
      await db.ref().update({
        [`${feedPaths[0]}/${subject.uid}/row`]: { type: 'event_invite' },
        [`${feedPaths[1]}/${subject.uid}/row`]: { type: 'event_invite' },
        [`${feedPaths[2]}/${subject.uid}`]: 'row',
        [legacy]: { type: 'event_invite' },
      });
      assert.deepEqual(await get(db, legacy), { type: 'event_invite' });
      let sendStarted, finishSend;
      const started = new Promise(resolve => { sendStarted = resolve; });
      const hold = new Promise(resolve => { finishSend = resolve; });
      const inFlight = delivery.publish(db, {
        send: async () => {
          sendStarted();
          await hold;
          return 'accepted-before-revocation';
        },
      }, subject.uid, 'event_invite', 'in-flight-deletion', {});
      try {
        await Promise.race([started, inFlight.then(() => assert.fail('delivery did not reach provider'))]);
        // Hold an actual restricted writer across deletion. Each late write
        // must fail at the emulator, even if the sender never cleans up.
        await delivery.withNotificationWriter(db, subject.uid, async writer => {
          const signal = writer.ref(`${feedPaths[2]}/${subject.uid}`);
          assert.equal((await signal.get()).exists(), true);
          assert.deepEqual(await subject.call('deleteUserAccount'), { success: true });
          for (const path of feedPaths) {
            const late = writer.ref(`${path}/${subject.uid}`);
            await assert.rejects(late.set('late'), /permission.denied/i);
          }
          const claim = writer.ref(`${feedPaths[1]}/${subject.uid}/late`);
          await assert.rejects(claim.transaction(() => ({ type: 'event_invite' })), /permission.denied/i);
        });
      } finally {
        finishSend();
        await inFlight;
      }
      await assert.rejects(adminApp.auth().getUser(subject.uid), e => e.code === 'auth/user-not-found');
      for (const tree of feedPaths) assert.equal(await get(db, `${tree}/${subject.uid}`), null);
      assert.equal(await get(db, legacy), null);
      assert.equal(await get(db, `${registry}/owners/${subject.uid}`), null);
      for (const row of [sameInstallation, newInstallation]) {
        const fence = await get(db, `${registry}/installations/${row.installation}`);
        assert.deepEqual(fence, { proofHash: tokenKey(row.proof), sequence: 1 });
        assert.equal(await get(db, `${registry}/tokens/${tokenKey(row.token)}`), null);
      }
      // Broadcast uses this same enumeration. No provider call should be
      // attempted even by a sender that had already obtained the old binding.
      assert.ok((await delivery.recipients(db)).every(row => row.userId !== subject.uid));
      for (const old of oldRecipients) {
        const messaging = { send: () => assert.fail('stale installation was sent a notification') };
        assert.deepEqual(await delivery.deliver(db, messaging, old, 'stale', 'event_invite'),
          { success: false, superseded: true });
      }
      await assert.rejects(successor.call('registerNotificationInstallation', sameInstallation),
        e => e.code === 'functions/failed-precondition');
      const adopted = { ...binding(), token: newInstallation.token };
      await successor.call('registerNotificationInstallation', { ...sameInstallation, sequence: 2 });
      await successor.call('registerNotificationInstallation', adopted);
      // Exercise a retry at the registry boundary after Auth is already gone,
      // and stale in-flight requests that had authenticated before deletion.
      await delivery.revokeAccount(db, subject.uid);
      for (const row of [sameInstallation, newInstallation, transferred, binding()]) {
        const stale = { ...row, accountUid: subject.uid, sequence: 99 };
        await assert.rejects(delivery.changeBinding(db, subject.uid, stale),
          e => e.code === 'failed-precondition');
        assert.deepEqual(await delivery.changeBinding(db, subject.uid, stale, true), { success: false });
      }
      for (const old of oldRecipients) {
        await delivery.removeInvalid(db, old, { code: 'messaging/registration-token-not-registered' });
      }
      const broadcast = await delivery.recipients(db);
      for (const row of [sameInstallation, adopted, transferred]) {
        assert.ok(broadcast.some(dest => dest.userId === successor.uid &&
          dest.installation === row.installation && dest.token === row.token));
        assert.equal(await get(db, `${registry}/tokens/${tokenKey(row.token)}`), row.installation);
      }
      assert.deepEqual(await delivery.recipients(db, [subject.uid]), []);
      assert.equal(await delivery.publish(db, {}, subject.uid, 'event_invite', 'after-deletion', {}), null);
      assert.equal(await get(db, legacy), null);
      for (const tree of feedPaths) assert.equal(await get(db, `${tree}/${subject.uid}`), null);
      for (const row of [sameInstallation, adopted, transferred]) {
        await successor.call('unregisterNotificationInstallation', { ...row, sequence: 3 });
      }
    });

    it('separates admin publication from leader receipts and skips empty or revoked deliveries', async () => {
      const [owner, creator, bandmate] = await Promise.all([client(), client(), client()]);
      const bandId = 'receipts_' + suffix;
      const eventId = 'admin_show';
      const band = db.ref('Bands/' + bandId);
      const eventRef = band.child('Events/' + eventId);
      const role = Role => ({Role, Status:'active'});
      await band.child('Members_band').set({
        [owner.uid]:role('Leader'), [creator.uid]:role('Admin'), [bandmate.uid]:role('Member'),
      });
      const scheduled = require('../event_rsvp_reminders');
      const isPublication = row => row.eventId === eventId && row.type === 'event_published';
      const publication = await waitForRoute(db, creator.uid, isPublication, () =>
        creator.call('mutateBandEvent', {action:'save', bandId, eventId, event:{
          title:'Admin show', requireResponse:true, rsvpTimeline:'48h-72h-84h-v1',
          startDateTime:new Date(Date.now() + 10 * 86400000).toISOString(),
        }}));
      const event = (await eventRef.get()).val();
      const members = (await band.child('Members_band').get()).val();
      const answer = {status:'Yes', timestamp:new Date().toISOString()};
      await eventRef.child('Responses/' + owner.uid).set(answer);
      await eventRef.child('Responses/' + bandmate.uid).set(answer);
      const run = (hours, send) => scheduled.sendReminders(db,
        (uid, type, key, route, options) => route.bandId === bandId
          ? send(uid, type, key, route, options) : null, () => event.createdAt + hours * 3600000);
      await run(48, () => assert.fail('No one owes an RSVP'));
      await eventRef.child('Responses/' + bandmate.uid).remove();
      await run(48, (uid, type) => {
        assert.equal(type, 'event_reminder');
        assert.equal(uid, bandmate.uid);
        return null;
      });
      const payloads = [];
      const messaging = {send: async message => { payloads.push(message); return 'mock'; }};
      const send = (...args) => delivery.publish(db, messaging, ...args);
      await owner.call('registerNotificationInstallation', {
        installation:randomBytes(16).toString('hex'), proof:'b'.repeat(64), sequence:1,
        token:'mock-owner-' + suffix, soundProfile:'ios-v2',
      });
      await run(48, send);
      await run(49, send);
      assert.equal(payloads.length, 1);
      assert.equal(payloads[0].data.type, 'event_reminder_sent');
      const id = payloads[0].data.notificationId;
      const access = require('../notification_access');
      const open = (actor, notification) => access.resolve(db, actor.uid, notification, null, {});
      assert.equal((await open(owner, id)).title, 'First RSVP Reminder Sent');
      assert.equal((await open(creator, publication)).title, 'Event Published');
      await assert.rejects(open(creator, id), {code:'not-found'});
      await assert.rejects(open(owner, publication), {code:'not-found'});
      await band.child('Members_band/' + owner.uid).set(role('Member'));
      await band.child('Members_band/' + creator.uid).set(role('Member'));
      await assert.rejects(open(owner, id), {code:'not-found'});
      await assert.rejects(open(creator, publication), {code:'not-found'});
      await scheduled.publishReceipt(band, bandId, eventId, event, members, send,
        {stage:'72h', reminded:[bandmate.uid]});
      assert.equal(payloads.length, 1);
      await band.remove();
    });

    it('skips automatic catch-up for open-ended legacy events but respects a saved future deadline', async () => {
      const { sendReminders } = require('../event_rsvp_reminders');
      const bandId = 'legacy_clock_' + suffix;
      const hour = 3_600_000;
      const now = Date.now();
      const base = {
        requireResponse: true, createdAt: now - 100 * hour,
        startDateTime: new Date(now + 120 * hour).toISOString(),
      };
      const deadline = now + 24 * hour;
      const events = {
        missing: base,
        disabled: { ...base, reminderIntervalHours: 0, rsvpDeadline: deadline },
        expired: { ...base, reminderIntervalHours: 48 },
        active: { ...base, rsvpDeadline: deadline },
      };
      const member = await client();
      const band = db.ref(`Bands/${bandId}`);
      await band.set({ Members_band: { [member.uid]: { Status: 'active', Role: 'Member' } }, Events: events });
      const published = [];
      const publish = async (uid, type, key, route, options) => {
        if (route.bandId !== bandId) return null;
        assert.equal(await options.canPublish(), true);
        published.push([uid, type, key]);
        return true;
      };
      for (const hours of [48, 72, 84, 100, 101]) {
        await sendReminders(db, publish, () => base.createdAt + hours * hour);
      }
      assert.deepEqual(published, ['48h', '72h', '84h'].map(stage =>
        [member.uid, 'event_reminder', [bandId, 'active', stage]]));
      for (const id of ['disabled', 'missing', 'expired']) {
        assert.deepEqual((await band.child('Events/' + id).get()).val(), events[id]);
      }
    });

    for (const [minutes, first, final] of [[20, 10, 15], [40, 20, 30]]) {
      it(`queues both ${minutes}-minute stages once and only for outstanding dates`, async () => {
        const {sendShortReminders} = require('../event_rsvp_reminders');
        const [leader, member, guest, excluded] = await Promise.all([client(), client(), client(), client()]);
        const bandId = 'minute_' + minutes + suffix;
        const eventId = 'two_dates';
        const path = `Bands/${bandId}/Events/${eventId}`;
        await db.ref(`Bands/${bandId}/Members_band`).set({
          [leader.uid]: {Role:'Leader', Status:'active'},
          [member.uid]: {Role:'Member', Status:'active'},
          [excluded.uid]: {Role:'Member', Status:'active'},
        });
        const event = {
          title: 'Short window', startDateTime: new Date(Date.now() + 86400000).toISOString(),
          requireResponse: true, rsvpTimeline: `${first}m-${final}m-${minutes}m-v1`,
          reminderIntervalHours: 48, rsvpDeadline: 1, excludedMemberIds: [excluded.uid],
          externalInvitees: {[guest.uid]: {source:'manual', status:'pending'}},
          rehearsals: [{id:'first'}, {id:'second'}],
        };
        const save = () => leader.call('mutateBandEvent', {
          action:'save', bandId, eventId, event, createEventChat: minutes === 20,
        });
        const isInvite = row => row.bandId === bandId && row.eventId === eventId && row.type === 'event_invite';
        const guestInvite = await waitForRoute(db, guest.uid, isInvite, save);
        const isPublished = row => row.bandId === bandId && row.eventId === eventId && row.type === 'event_published';
        const publicationId = await waitForRoute(db, leader.uid, isPublished, async () => {});
        const publication = await leader.call('resolveNotification', {notificationId: publicationId});
        assert.equal(publication.title, 'Event Published');
        assert.equal(publication.eventNotice, 'Your event has been published.');
        assert.equal(publication.eventId, eventId);
        await waitForRoute(db, member.uid, isInvite, async () => {});
        const saved = await get(db, path);
        const at = min => saved.createdAt + min * 60000;
        assert.equal(saved.rsvpDeadline, at(minutes));
        assert.equal(saved.reminderIntervalHours, undefined);
        assert.equal(!!saved.temporaryRoomId, minutes === 20);
        await save();
        assert.equal((await get(db, path)).rsvpDeadline, saved.rsvpDeadline);
        for (const actor of [leader, member, guest, excluded]) {
          const routes = Object.values(await get(db, 'notificationRoutesV2/' + actor.uid) || {});
          assert.equal(routes.filter(isInvite).length, [member, guest].includes(actor) ? 1 : 0);
          assert.equal(routes.filter(isPublished).length, actor === leader ? 1 : 0);
        }
        const jobs = async () => Object.entries(await get(db, 'shortRsvpJobs') || {})
          .filter(([, job]) => job.bandId === bandId);
        assert.deepEqual((await jobs()).map(([,job]) => job.due).sort(), [at(first), at(final)]);
        await assertFails(leader.rulesDb.ref('shortRsvpJobs').once('value'));
        await assertFails(leader.rulesDb.ref('shortRsvpJobs/fake').set({bandId}));
        const answer = date => member.rulesDb.ref(`${path}/ScheduleResponses/${date}/${member.uid}`)
          .set({status:'Yes', timestamp:new Date().toISOString()});
        await assertSucceeds(answer('first'));
        const published = [];
        const payloads = [];
        const token = 'mock-iphone-' + minutes + suffix;
        await guest.call('registerNotificationInstallation', {
          installation: randomBytes(16).toString('hex'), proof: 'a'.repeat(64),
          sequence: 1, token, soundProfile: 'ios-v2',
        });
        const messaging = {send: async payload => {
          payloads.push(payload);
          return 'synthetic-only';
        }};
        const publish = async (uid, type, key, route, options) => {
          assert.equal(await options.canPublish(), true);
          const result = await delivery.publish(db, messaging, uid, type, key, route, options);
          if (type === 'event_reminder_sent') {
            assert.equal(uid, leader.uid);
          } else if (result && !result.duplicate) {
            assert.equal(type, 'event_reminder');
            published.push([uid, route.reminderStage, options.deadlineMs]);
          }
          return result;
        };
        const run = ms => sendShortReminders(db, publish, () => ms);
        await run(at(first)-1);
        assert.deepEqual(published, []);
        await Promise.all([run(at(first)), run(at(first)+1)]);
        assert.deepEqual(published.sort(), [member.uid, guest.uid].sort().map(uid => [uid, first+'m', at(final)]));
        await assertSucceeds(answer('second'));
        await run(at(final)-1);
        await run(at(final));
        await run(at(minutes));
        const receipts = async id => Object.values(await get(db, 'notificationRoutesV2/' + leader.uid) || {})
          .filter(row => row.eventId === id && row.type === 'event_reminder_sent')
          .map(row => row.reminderStage).sort();
        assert.deepEqual(await receipts(eventId), [first+'m', final+'m']);
        const feed = await leader.call('listNotificationFeed');
        const sent = feed.filter(row => row.type === 'event_reminder_sent');
        assert.deepEqual(sent.map(row => row.title).sort(), ['Final RSVP Reminder Sent', 'First RSVP Reminder Sent']);
        for (const row of sent) {
          assert.ok(row.body.includes('Reminder sent to members without an RSVP.'));
          const opened = await leader.call('resolveNotification', {notificationId: row.id});
          assert.equal(opened.bandId, bandId);
          assert.equal(opened.eventId, eventId);
          assert.equal(opened.eventNotice, 'Reminder sent to members without an RSVP.');
        }
        assert.equal(published.length, 3);
        assert.deepEqual(published[2], [guest.uid, final+'m', at(minutes)]);
        assert.equal((await jobs()).length, 0);
        assert.equal(payloads.length, 2);
        for (const payload of payloads) {
          assert.equal(payload.token, token);
          assert.deepEqual(payload.notification, {title:'Event Request', body:'Open the app to view details.'});
          assert.deepEqual(Object.keys(payload.data).sort(), ['notificationId','schemaVersion','type']);
          assert.equal(payload.apns.payload.aps.sound, 'notification_event_rsvp_v2.wav');
          assert.equal(payload.data.type, 'event_reminder');
        }
        const access = require('../notification_access');
        const originalNow = Date.now;
        try {
          Date.now = () => at(0);
          const invite = await access.resolve(db, guest.uid, guestInvite, null, {});
          assert.equal(invite.title, 'EVENT REQUEST');
          assert.equal(invite.eventNotice,
            `Please respond before the first reminder. First reminder in ${first}m. RSVP closes in ${minutes}m.`);
          for (const [index, minute] of [first, final].entries()) {
            Date.now = () => at(minute);
            const opened = await access.resolve(db, guest.uid, payloads[index].data.notificationId, null, {});
            assert.equal(opened.title, index ? 'EVENT REQUEST - FINAL REMINDER' : 'EVENT REQUEST REMINDER');
            assert.ok(opened.eventNotice.includes(`RSVP closes in ${minutes-minute}m.`));
            assert.deepEqual([opened.bandId, opened.eventId], [bandId, eventId]);
            assert.equal((await access.resolve(db, guest.uid, guestInvite, null, {})).eventNotice, undefined);
            if (!index) assert.ok(opened.eventNotice.includes(`Final reminder in ${final-first}m.`));
            else assert.ok(opened.eventNotice.includes('look for a substitute'));
          }
          Date.now = () => at(minutes);
          const closed = await access.resolve(db, guest.uid, payloads[1].data.notificationId, null, {});
          assert.equal(closed.eventNotice, 'Response deadline passed.');
        } finally {
          Date.now = originalNow;
        }
        // Simulate missing the first run. Only the final stage is still valid.
        const missed = 'missed';
        await leader.call('mutateBandEvent', {action:'save', bandId, eventId:missed, event: {
          ...event, externalInvitees:{}, excludedMemberIds:[excluded.uid],
        }});
        const delayed = await get(db, `Bands/${bandId}/Events/${missed}`);
        await run(delayed.createdAt + final * 60000);
        assert.deepEqual(await receipts(missed), [final+'m']);
        assert.equal(published.length, 4);
        assert.deepEqual(published.pop(), [member.uid, final+'m', delayed.rsvpDeadline]);
        // A late worker discards both expired jobs without creating any routes.
        const late = 'late';
        await leader.call('mutateBandEvent', {action:'save', bandId, eventId:late, event: {...event, externalInvitees:{}}});
        const latePath = `Bands/${bandId}/Events/${late}`;
        await run((await get(db, latePath)).rsvpDeadline);
        assert.deepEqual(await receipts(late), []);
        assert.equal(published.length, 3);
        assert.equal((await jobs()).length, 0);
        await db.ref(path).update({createdAt:Date.now()-minutes*60000-1000, rsvpDeadline:Date.now()-1000});
        await assertFails(answer('second'));
        await assert.rejects(guest.call('mutateBandEvent', {
          action:'inviteResponse', bandId, eventId, status:'attending',
        }), error => error.code === 'functions/failed-precondition');
        const finalized = row => row.type === 'event_finalized' &&
          row.bandId === bandId && row.eventId === eventId;
        const finalId = await waitForRoute(db, member.uid, finalized,
          () => leader.call('mutateBandEvent', {action:'lock', bandId, eventId}));
        const notice = await member.call('resolveNotification', {notificationId:finalId});
        assert.deepEqual([notice.title, notice.bandId, notice.eventId], ['Event Finalized', bandId, eventId]);
        assert.equal((await get(db, path)).isLocked, true);
        for (const actor of [leader, guest, excluded]) {
          const routes = Object.values(await get(db, 'notificationRoutesV2/' + actor.uid) || {});
          assert.equal(routes.some(finalized), false);
        }
      });
    }

    it('uses the original publication clock, pending schedule obligations and two retry-safe reminder windows', async () => {
      const [leader, member, guest, excluded, pending] =
        await Promise.all([client(), client(), client(), client(), client()]);
      const bandId = 'staged_' + suffix;
      const eventId = 'two_shows_' + suffix;
      const missedId = 'missed_' + suffix;
      const hour = 3_600_000;
      const future = new Date(Date.now() + 240 * hour).toISOString();
      const bandPath = `Bands/${bandId}`;
      const eventPath = `${bandPath}/Events/${eventId}`;
      await db.ref(bandPath).set({
        Name: 'Synthetic timeline',
        Members_band: {
          [leader.uid]: {Role:'Leader', Status:'active'},
          [member.uid]: {Role:'Member', Status:'active'},
          [excluded.uid]: {Role:'Member', Status:'active'},
          [pending.uid]: {Role:'Member', Status:'active'},
        },
      });
      const event = {
        title:'Synthetic concert', startDateTime:future, endDateTime:future, requireResponse:true,
        rsvpTimeline:'48h-72h-84h-v1', reminderIntervalHours:48, rsvpDeadline:42,
        excludedMemberIds:[excluded.uid],
        externalInvitees:{[guest.uid]:{source:'manual',status:'pending'}},
        rehearsals:[{id:'early_show'},{id:'late_show'}],
      };
      const save = (id, value) => leader.call('mutateBandEvent', {
        action:'save', bandId, eventId:id, event:value,
      });
      const invite = row => row.eventId === eventId && row.type === 'event_invite';
      // An immediate invitation must also work for a same-day local event.
      const localTimeIn = hours => new Date(Date.now() + hours * hour).toISOString().slice(0, -1);
      await waitForRoute(db, guest.uid, invite, () => save(eventId, {
        ...event, startDateTime:localTimeIn(1), endDateTime:localTimeIn(2),
      }));
      assert.ok(!Object.values(await get(db, `notificationRoutesV2/${excluded.uid}`) || {}).some(invite));
      await waitForRoute(db, guest.uid, row => invite(row) &&
        row.dispatchState === 'no-current-installation', async () => {});
      const published = await get(db, eventPath);
      assert.equal(published.rsvpDeadline, published.createdAt + 84 * hour);
      assert.equal(published.reminderIntervalHours, undefined);
      await save(eventId, {...event, rsvpDeadline: 1, title:'Updated title'});
      const edited = await get(db, eventPath);
      assert.equal(edited.createdAt, published.createdAt);
      assert.equal(edited.rsvpDeadline, published.rsvpDeadline);

      const response = status => ({status, timestamp:new Date().toISOString(), comment:'Synthetic reply'});
      const part = (id, actor) => actor.rulesDb.ref(`${eventPath}/ScheduleResponses/${id}/${actor.uid}`);
      await assertSucceeds(part('early_show', member).set(response('Yes')));
      assert.equal(published.Responses[leader.uid].status,'YES');
      assert.equal(published.ScheduleResponses.early_show[leader.uid].status,'YES');
      assert.equal(published.ScheduleResponses.late_show[leader.uid].status,'YES');
      const scheduled = require('../event_rsvp_reminders');
      const clock = require('../rsvp_deadline');
      const payloads = [];
      await guest.call('registerNotificationInstallation', {
        installation: randomBytes(16).toString('hex'),
        proof: 'a'.repeat(64), sequence: 1, token: 'synthetic-rsvp-token-' + suffix,
        soundProfile: 'android-v2',
      });
      const messaging = {send: async payload => {
        payloads.push(payload);
        return 'synthetic-only';
      }};
      const runAt = async ms => scheduled.sendReminders(db,
        (uid, type, key, route, options) => delivery.publish(db, messaging,
          uid, type, key, route, options), () => ms);
      const reminders = async (actor, id = eventId) =>
        Object.values(await get(db, `notificationRoutesV2/${actor.uid}`) || {})
          .filter(row => row.eventId === id && row.type === 'event_reminder')
          .map(row => row.reminderStage).sort();
      const at = hours => published.createdAt + hours * hour;
      await runAt(at(48)-1);
      assert.deepEqual(await reminders(member), []);
      await runAt(at(48));
      await runAt(at(48)+1);
      await runAt(at(72)-1);
      assert.deepEqual(await reminders(member), ['48h']);
      assert.deepEqual(await reminders(guest), ['48h']);
      assert.deepEqual(await reminders(leader), []);
      assert.deepEqual(await reminders(excluded), []);
      await assertSucceeds(part('late_show', member).set(response('No')));

      // This event had no scheduler run during its first window.
      await db.ref(`${bandPath}/Events/${missedId}`).set({
        ...edited, createdBy:guest.uid, Responses:{[leader.uid]:response('Yes')}, rehearsals:null,
      });
      await runAt(at(72));
      await runAt(at(72)+1);
      await runAt(at(84)-1);
      assert.deepEqual(await reminders(member), ['48h']);
      assert.deepEqual(await reminders(guest), ['48h','72h']);
      assert.deepEqual(await reminders(guest, missedId), ['72h']);

      const confirmations = Object.values(await get(db, 'notificationRoutesV2/' + leader.uid))
        .filter(row => row.type === 'event_reminder_sent');
      assert.deepEqual(confirmations.filter(row => row.eventId === eventId).map(row => row.reminderStage).sort(),
        ['48h', '72h']);
      assert.deepEqual(confirmations.filter(row => row.eventId === missedId).map(row => row.reminderStage), ['72h']);

      // Resolve the same stored routes at read time, both in the feed and on tap.
      const access = require('../notification_access');
      const originalNow = Date.now;
      const noticeAt = async (stage, ms, expected) => {
        Date.now = () => ms;
        const id = idFor(guest.uid, 'event_reminder', [bandId, eventId, stage]);
        const row = (await access.list(db, guest.uid, {})).find(item => item.id === id);
        const opened = await access.resolve(db, guest.uid, id, null, {});
        assert.equal(opened.eventNotice, expected);
        assert.equal(row.body, opened.body);
        if (expected) assert.ok(row.body.includes(expected));
      };
      try {
        await noticeAt('48h', at(50) + 17 * 60_000,
          'Please respond before the final reminder. Final reminder in 21h 43m. RSVP closes in 33h 43m.');
        await noticeAt('48h', at(72), undefined);
        const finalCopy = 'Please be aware that if you do not respond to your event request before RSVP closes, ' +
          'your Bandleader (or other Event Creator) reserves the right to look for a substitute. ';
        await noticeAt('72h', at(78), finalCopy + 'RSVP closes in 6h.');
        await noticeAt('72h', at(84) - 1, finalCopy + 'RSVP closes in less than 1 min.');
        await noticeAt('72h', at(84), 'Response deadline passed.');
      } finally {
        Date.now = originalNow;
      }

      for (const [ms, expected] of [[at(84)-1,true], [at(84),false], [at(84)+1,false]]) {
        assert.equal(clock.isBeforeRsvpDeadline(clock.effectiveRsvpDeadlineMs(published), ms), expected);
      }
      // A late worker must not reach dispatch if eligibility changes after fan-out.
      await scheduled.sendReminders(db, async (uid, type, key, route, options) => {
        if (route.eventId !== eventId || uid !== pending.uid) return;
        assert.equal(await options.canPublish(), true);
        await part('early_show', pending).set(response('Yes'));
        await part('late_show', pending).set(response('No'));
        assert.equal(await options.canPublish(), false);
      }, () => at(72));
      await runAt(at(84));
      await runAt(at(84)+1);
      assert.deepEqual(await reminders(guest), ['48h','72h']);
      const reminderPayloads = payloads.filter(payload =>
        payload.token === 'synthetic-rsvp-token-' + suffix && payload.data.type === 'event_reminder');
      assert.equal(reminderPayloads.length, 3); // Both stages plus the missed event's final stage.
      assert.equal(new Set(reminderPayloads.map(payload => payload.data.notificationId)).size, 3);
      for (const payload of reminderPayloads) {
        assert.equal(payload.notification.body, 'Open the app to view details.');
        assert.equal(payload.android.notification.sound, 'notification_event_rsvp_v2');
        assert.deepEqual(Object.keys(payload.data).sort(), ['notificationId','schemaVersion','type']);
      }

      const parent = member.rulesDb.ref(`${eventPath}/Responses/${member.uid}`);
      await assertSucceeds(parent.set(response('Yes')));
      const now = Date.now();
      await db.ref(eventPath).update({createdAt:now - 84 * hour, rsvpDeadline:now});
      await assertFails(parent.set(response('No')));
      await assertFails(part('early_show', member).set(response('No')));
      await assertFails(part('early_show', guest).set(response('Yes')));
      await assert.rejects(guest.call('mutateBandEvent', {
        action:'inviteResponse', bandId, eventId, status:'attending',
      }), {code:'functions/failed-precondition'});
      assert.equal((await get(db, `${eventPath}/Responses/${member.uid}`)).status, 'Yes');
      assert.equal((await get(db, `${eventPath}/ScheduleResponses/early_show/${member.uid}`)).status, 'Yes');
    });

    it('notifies attending members and guests once per finalized event, even with vacancies', async () => {
      const [leader, yes, no, guest, uncertain, excluded] =
        await Promise.all(Array.from({length:6}, () => client()));
      const bandId = 'final_' + suffix;
      const eventId = 'concert_' + suffix;
      const path = `Bands/${bandId}/Events/${eventId}`;
      const when = new Date(Date.now() + 10 * 86_400_000).toISOString();
      const member = {Role:'Member', Status:'active'};
      const reply = status => ({status, timestamp:new Date().toISOString()});
      const before = {
        createdBy:leader.uid, title:'Final concert', startDateTime:when, endDateTime:when,
        requireResponse:true, rsvpTimeline:'48h-72h-84h-v1', createdAt:Date.now(),
        excludedMemberIds:[excluded.uid],
        externalInvitees:{[guest.uid]:{source:'manual',status:'pending'}},
        rehearsals:[{id:'early'},{id:'late'}],
        Responses:{[no.uid]:reply('Yes')},
        ScheduleResponses:{
          early:{[yes.uid]:reply('No'), [no.uid]:reply('No'), [uncertain.uid]:reply('Uncertain')},
          late:{[yes.uid]:reply('Yes'), [guest.uid]:reply('Yes'), [no.uid]:reply('No'),
            [excluded.uid]:reply('Yes'), [uncertain.uid]:reply('Maybe')},
        },
      };
      await db.ref(`Bands/${bandId}`).set({
        Name:'Demo', Members_band:{[leader.uid]:{Role:'Leader',Status:'active'},
          [yes.uid]:member,[no.uid]:member,[uncertain.uid]:member,[excluded.uid]:member},
        Events:{[eventId]:before},
      });
      const finalized = row => row.type === 'event_finalized' && row.eventId === eventId;
      const action = action => leader.call('mutateBandEvent',{action,bandId,eventId});
      const id = await waitForRoute(db, yes.uid, finalized, () => action('lock'));
      const guestId = await waitForRoute(db, guest.uid, finalized, async () => {});
      const after = await get(db, path);
      const reminders = require('../event_rsvp_reminders');
      const sent = [];
      const record = async (uid, type, key, route, options) => {
        if (await options.canPublish()) sent.push(uid);
      };
      await reminders.notifyFinalized(db, bandId, eventId, before, after, record);
      assert.deepEqual(sent.sort(), [yes.uid, guest.uid].sort());
      await reminders.notifyFinalized(db, bandId, eventId, before, after,
        (...args) => delivery.publish(db, {}, ...args));
      for (const actor of [leader, yes, no, guest, uncertain, excluded]) {
        const rows = Object.values(await get(db, `notificationRoutesV2/${actor.uid}`) || {}).filter(finalized);
        assert.equal(rows.length, [yes,guest].includes(actor) ? 1 : 0);
      }
      const open = (actor, notificationId) => actor.call('resolveNotification', {notificationId});
      const notice = await open(yes, id);
      assert.deepEqual([notice.kind, notice.bandId, notice.eventId], ['event',bandId,eventId]);
      assert.equal(notice.eventNotice, 'Your Band Event has been Finalized (see more details in "Events").');
      assert.equal((await open(guest, guestId)).memberAccess, false);
      await assert.rejects(open(no, id), notFound);
      await action('unlock');
      await assert.rejects(open(yes, id), notFound);
      sent.length = 0;
      await reminders.notifyFinalized(db, bandId, eventId, before, after, record);
      assert.deepEqual(sent, []);
    });

    it('waits for unpublished scheduled substitute positions and rechecks readiness on open', async () => {
      const [creator, leader, member, substitute] =
        await Promise.all([client(), client(), client(), client()]);
      const bandId = 'sub_ready_' + suffix;
      const eventId = 'performance_' + suffix;
      const date = days => new Date(Date.now() + days * 86_400_000).toISOString().slice(0, 10);
      await db.ref(`Bands/${bandId}`).set({
        Name:'Synthetic staffing',
        Members_band:{
          [creator.uid]:{Role:'Admin',Status:'active'},
          [leader.uid]:{Role:'Leader',Status:'active'},
          [member.uid]:{Role:'Member',Status:'active',MusicalRole:'Trumpet'},
        },
        Events:{[eventId]:{
          title:'Two performances', createdBy:creator.uid, createdAt:Date.now(),
          startDateTime:date(5)+'T19:00:00Z', endDateTime:date(6)+'T21:00:00Z',
          requireResponse:true, rehearsals:[
            {id:'early_show',type:'Concert',date:date(5),startTime:'19:00',endTime:'21:00',location:'First Street 1'},
            {id:'late_show',type:'Concert',date:date(6),startTime:'19:00',endTime:'21:00',location:'Second Street 2'},
          ],
        }},
      });
      const eventPath = `Bands/${bandId}/Events/${eventId}`;
      const response = {status:'No', timestamp:new Date().toISOString()};
      for (const id of ['early_show', 'late_show']) {
        await assertSucceeds(member.rulesDb.ref(`${eventPath}/ScheduleResponses/${id}/${member.uid}`).set(response));
      }
      const preview = async scheduleItemId => {
        const scope = {bandId, eventId, scheduleItemId};
        const draft = await member.call('publishSubRequestGroup', {ownEventSubstitute:'preview', ...scope});
        return {scope, draft};
      };
      const publish = async ({scope, draft}) => {
        await member.call('publishSubRequestGroup', {ownEventSubstitute:'publish', stamp:draft.stamp, ...scope});
        await substitute.call('respondToSubRequest', {subRequestId:draft.requestId});
        return {subRequestId:draft.requestId, candidateUserId:substitute.uid};
      };
      const first = await publish(await preview('early_show'));
      const lastDraft = await preview('late_show');
      assert.equal(await get(db, `SubRequests/${lastDraft.draft.requestId}`), null);
      const readyRows = async actor => Object.entries(await get(db, `notificationRoutesV2/${actor.uid}`) || {})
        .filter(([, row]) => row.eventId === eventId && row.type === 'event_ready_to_finalize');
      assert.deepEqual(await readyRows(creator), []);
      await leader.call('assignSubstitute', first);
      assert.deepEqual(await readyRows(creator), [], 'an unpublished required position still needs a substitute');
      // A saved staffing draft also blocks readiness without a declining RSVP.
      const draftPath = `SubRequests/saved_draft_${suffix}`;
      const lateReply = `${eventPath}/ScheduleResponses/late_show/${member.uid}`;
      await db.ref().update({
        [draftPath]: {BandId:bandId, EventId:eventId, ScheduleItemId:'late_show',
          RequestType:'Substitute', Status:'draft'},
        [lateReply]: {...response, status:'Uncertain', comment:'Synthetic'},
      });
      const { substituteReadiness } = require('../event_readiness');
      assert.equal((await substituteReadiness(db, creator.uid, bandId, eventId)).generation, null);
      await db.ref().update({[draftPath]:null, [lateReply]:response});

      const last = await publish(lastDraft);
      await leader.call('assignSubstitute', last);
      await leader.call('assignSubstitute', last);
      const ready = await readyRows(creator);
      assert.equal(ready.length, 1);
      assert.equal(ready[0][1].reason, 'substitutes');
      assert.deepEqual(await readyRows(leader), []);
      assert.ok(Object.values(await get(db, `notificationRoutesV2/${substitute.uid}`))
        .some(row => row.type === 'gig_finalized' && row.subRequestId === last.subRequestId));
      const resolve = () => creator.call('resolveNotification', {notificationId:ready[0][0]});
      const before = await resolve();
      assert.deepEqual([before.kind,before.bandId,before.eventId], ['event',bandId,eventId]);
      assert.equal(before.body, 'Your substitute(s) have now been confirmed and your band seems complete. Would you like to finalize this event?');
      const revoked = await leader.call('revokeSubstituteAssignment', last);
      assert.equal(revoked.status, 'published');
      assert.equal(await get(db, `${eventPath}/substituteAssignments/${last.subRequestId}`), null);
      assert.equal((await readyRows(creator)).length, 1);
      const after = await resolve();
      assert.deepEqual([after.kind,after.bandId,after.eventId], ['event',bandId,eventId]);
      assert.equal(after.title, 'Event Status Changed');
      assert.match(after.eventNotice, /no longer ready/);
      const refreshed = await creator.call('listNotificationFeed');
      assert.equal(refreshed.find(row => row.id === ready[0][0])?.title, after.title);
      assert.equal((await get(db, `Bands/${bandId}/Events/${eventId}`)).isLocked, undefined);
      await db.ref(`Bands/${bandId}/Members_band/${creator.uid}/Status`).set('removed');
      await assert.rejects(resolve(), notFound);
      await leader.call('assignSubstitute', last);
      const fallback = await readyRows(leader);
      assert.equal(fallback.length, 1);
      const fallbackRoute = await leader.call('resolveNotification', {notificationId:fallback[0][0]});
      assert.equal(fallbackRoute.body, before.body);
      const confirmationId = await waitForRoute(db, substitute.uid,
        row => row.type === 'event_finalized' && row.eventId === eventId,
        () => leader.call('mutateBandEvent', {action:'lock', bandId, eventId}));
      const notice = await substitute.call('resolveNotification', {notificationId:confirmationId});
      assert.equal(notice.kind, 'request');
      assert.ok([first.subRequestId, last.subRequestId].includes(notice.request.id));
      assert.equal(notice.eventId, undefined);
      assert.equal(Object.values(await get(db, `notificationRoutesV2/${substitute.uid}`))
        .filter(row => row.type === 'event_finalized' && row.eventId === eventId).length, 1);
    });

    it('claims ready Events once per canonical RSVP audience and rechecks exact-band manager authority', async () => {
      const band = 'ready_' + suffix;
      const event = 'rsvp_ready';
      const [leader, member, guest, former] = await Promise.all([client(), client(), client(), client()]);
      const [adminMember, held] = await Promise.all([client(), client()]);
      const bandPath = `Bands/${band}`;
      const eventPath = `${bandPath}/Events/${event}`;
      const when = new Date(Date.now() + 86400000).toISOString();
      const rsvp = status => ({ status, timestamp: new Date().toISOString(), comment: 'Private response' });
      await db.ref(bandPath).set({
        Name: 'Ready Band',
        Members_band: {
          [leader.uid]: { Role: 'Leader', Status: 'active' },
          [adminMember.uid]: { Role: 'Admin', Status: 'active' },
          [member.uid]: { Role: 'Member', Status: 'active' },
          [former.uid]: { Role: 'Leader', Status: 'removed' },
          [held.uid]: { Role: 'Member', Status: 'on_hold' },
        },
        Events: { [event]: {
          title: 'Private title', description: 'Private description', eventType: 'Concert',
          startDateTime: when, endDateTime: when, requireResponse: true, createdBy: former.uid,
          excludedMemberIds: [adminMember.uid],
          externalInvitees: { [guest.uid]: { source: 'manual', status: 'pending' } },
        } },
      });
      const readyRoute = row => row.type === 'event_ready_to_finalize' && row.eventId === event;
      const routePath = uid => `notificationRoutesV2/${uid}`;
      const readyRows = async uid => Object.entries(await get(db, routePath(uid)) || {})
        .filter(([, row]) => readyRoute(row));
      const readiness = require('../event_readiness');
      const fakePublish = () => assert.fail('an invalid or missing RSVP must block the readiness claim');

      await leader.rulesDb.ref(`${eventPath}/Responses/${leader.uid}`).set(rsvp('Yes'));
      const invalid = rsvp('invalid');
      const no = rsvp('No');
      await db.ref(`${eventPath}/Responses/${member.uid}`).set(invalid);
      await readiness.notifyResponseChange(db, band, event, member.uid, null, invalid, fakePublish);
      await member.rulesDb.ref(`${eventPath}/Responses/${member.uid}`).set(no);
      await readiness.notifyResponseChange(db, band, event, member.uid, invalid, no, fakePublish);
      assert.deepEqual(await readyRows(leader.uid), []);

      const pendingEvent = await get(db, eventPath);
      const id = await waitForRoute(db, leader.uid, readyRoute, () => guest.call('mutateBandEvent', {
        action: 'inviteResponse', bandId: band, eventId: event, status: 'maybe',
      }));
      await waitForRoute(db, adminMember.uid, readyRoute, async () => {});
      const open = (user, notificationId = id) => user.call('resolveNotification', { notificationId });
      const route = await open(leader);
      assert.equal(route.kind, 'event');
      assert.equal(route.eventId, event);
      assert.equal(route.bandId, band);
      assert.equal(route.title, 'Event Ready to Finalize');
      assert.match(route.body, /Ready Band .* Concert/);
      assert.doesNotMatch(JSON.stringify(route), /Private title|Private description|Private response/);
      await assert.rejects(open(member), notFound);
      assert.deepEqual(await readyRows(member.uid), []);
      assert.deepEqual(await readyRows(former.uid), []);
      assert.deepEqual(await readyRows(guest.uid), []);
      assert.deepEqual(await readyRows(held.uid), []);

      const publish = (uid, type, key, data, options) => delivery.publish(db, {}, uid, type, key, data, options);
      const readyEvent = await get(db, eventPath);
      await Promise.all(Array.from({ length: 4 }, () =>
        readiness.notifyEventChange(db, band, event, pendingEvent, readyEvent, publish)));
      assert.equal((await readyRows(leader.uid)).length, 1);
      const answeredAgain = {
        ...readyEvent, externalInvitees: {
          ...readyEvent.externalInvitees,
          [guest.uid]: { ...readyEvent.externalInvitees[guest.uid], status: 'declined' },
        },
      };
      await readiness.notifyEventChange(db, band, event, answeredAgain, readyEvent,
        () => assert.fail('an RSVP edit within the same ready generation must not publish'));

      const routeGeneration = (await get(db, `${routePath(leader.uid)}/${id}`)).generation;
      // Removing an active member creates a new canonical generation.
      const newId = await waitForRoute(db, leader.uid, row => readyRoute(row) &&
        row.generation !== routeGeneration, () => db.ref(`${bandPath}/Members_band/${member.uid}/Status`).set('removed'));
      assert.notEqual(newId, id);
      await assert.rejects(open(leader), notFound);
      assert.equal((await open(leader, newId)).eventId, event);
      const adminId = (await readyRows(adminMember.uid)).find(([, row]) => row.generation !== routeGeneration)?.[0] ||
        await waitForRoute(db, adminMember.uid, row => readyRoute(row) && row.generation !== routeGeneration, async () => {});
      assert.equal((await adminMember.call('markFeatureNotificationsRead', { featureId: 'band_room' })).success, true);
      assert.equal((await get(db, `notificationFeedV2/${adminMember.uid}/${adminId}`)).isRead, true);
      await db.ref(`${bandPath}/Members_band/${adminMember.uid}/Role`).set('Member');
      await assert.rejects(open(adminMember, adminId), notFound);
      await leader.call('mutateBandEvent', { action: 'lock', bandId: band, eventId: event });
      await assert.rejects(open(leader, newId), notFound);
      await db.ref(eventPath).remove();
      await assert.rejects(open(leader, newId), notFound);
      await db.ref(bandPath).remove();
    });

    it('waits for the final main RSVP and skips empty or unchanged eligible audiences', async () => {
      const band = 'ready_member_' + suffix;
      const event = 'main_rsvp';
      const [leader, member, held] = await Promise.all([client(), client(), client()]);
      const bandPath = `Bands/${band}`;
      const eventPath = `${bandPath}/Events/${event}`;
      const when = new Date(Date.now() + 86400000).toISOString();
      const rsvp = status => ({ status, timestamp: new Date().toISOString(), comment: 'Private' });
      const members = {
        [leader.uid]: { Role: 'Leader', Status: 'active' },
        [member.uid]: { Role: 'Member', Status: 'active' },
        [held.uid]: { Role: 'Member', Status: 'temporarily_off' },
      };
      const base = {
        title: 'Test Event', startDateTime: when, requireResponse: true,
        createdAt: Date.now(),
      };
      const readyRoute = row => row.type === 'event_ready_to_finalize' && row.eventId === event;
      const readiness = require('../event_readiness');
      assert.equal(readiness.readiness({
        ...base, excludedMemberIds: [leader.uid, member.uid],
        externalInvitees: { [held.uid]: { source: 'direct', status: 'inactive' } },
      }, members), null);
      await db.ref(bandPath).set({ Members_band: members, Events: { [event]: base } });
      await leader.rulesDb.ref(`${eventPath}/Responses/${leader.uid}`).set(rsvp('Uncertain'));
      await member.rulesDb.ref(`${eventPath}/ScheduleResponses/part/${member.uid}`).set(rsvp('Yes'));
      assert.equal(readiness.readiness(await get(db, eventPath), members), null);
      const last = rsvp('maybe');
      const id = await waitForRoute(db, leader.uid, readyRoute, () =>
        member.rulesDb.ref(`${eventPath}/Responses/${member.uid}`).set(last));
      const routePath = `notificationRoutesV2/${leader.uid}`;
      const { generation } = await get(db, `${routePath}/${id}`);
      assert.equal((await waitForRow(db, leader.uid, id, async () => {})).type, 'event_ready_to_finalize');
      assert.ok(!Object.values(await get(db, `notificationRoutesV2/${member.uid}`) || {}).some(readyRoute));
      const publish = (uid, type, key, data, options) => delivery.publish(db, {}, uid, type, key, data, options);
      await Promise.all(Array.from({ length: 4 }, () =>
        readiness.notifyResponseChange(db, band, event, member.uid, null, last, publish)));
      assert.deepEqual(Object.entries(await get(db, routePath)).filter(([, row]) => readyRoute(row))
        .map(([id]) => id), [id]);

      await db.ref(`${eventPath}/excludedMemberIds`).set([held.uid]);
      assert.equal(readiness.readiness(await get(db, eventPath), members), generation);
      assert.equal(readiness.memberEligibilityChanged(members[member.uid],
        { ...members[member.uid], Role: 'Admin' }), false);
      await db.ref(bandPath).remove();
    });

    it('selects allowlisted sounds per registered installation and keeps legacy chat feed-only', async () => {
      const recipient = await client();
      const soundProfiles = ['android-v2', 'ios-v2', 'arbitrary-sound.wav'];
      const bindings = soundProfiles.map(soundProfile => ({
        installation: randomBytes(16).toString('hex'),
        proof: randomBytes(32).toString('hex'),
        token: randomBytes(32).toString('base64url'),
        sequence: 1, soundProfile,
      }));
      try {
        for (const binding of bindings) {
          await recipient.call('registerNotificationInstallation', binding);
        }
        await recipient.call('registerNotificationInstallation', bindings[0]);
        await assert.rejects(() => recipient.call('registerNotificationInstallation', {
          ...bindings[0], soundProfile: 'ios-v2',
        }), error => error.code === 'functions/failed-precondition');
        const destinations = await delivery.recipients(db, [recipient.uid]);
        assert.deepEqual(bindings.map(binding =>
          destinations.find(row => row.installation === binding.installation).soundProfile),
        ['android-v2', 'ios-v2', undefined]);

        const payloads = [];
        const messaging = { send: async payload => { payloads.push(payload); return 'accepted'; } };
        let readinessChecks = 0;
        await delivery.publish(db, messaging, recipient.uid, 'event_ready_to_finalize',
          [suffix, 'revoked-before-dispatch'], { bandId: 'privateBand', eventId: 'privateEvent' },
          { canPublish: async () => ++readinessChecks === 1 });
        assert.equal(readinessChecks, 4);
        assert.deepEqual(payloads, []);
        const publish = type => delivery.publish(db, messaging, recipient.uid, type,
          [suffix, type], { bandId: 'privateBand' });
        const { id } = await publish('sub_request_invite');
        assert.equal(payloads.length, 3);
        const [android, ios, legacy] = bindings.map(binding =>
          payloads.find(payload => payload.token === binding.token));
        assert.deepEqual(android.android.notification, {
          sound: 'notification_gig_request_v2', channelId: 'gig_request_channel_v2',
        });
        assert.equal(ios.apns.payload.aps.sound, 'notification_gig_request_v2.wav');
        assert.deepEqual(legacy.android.notification, {
          sound: 'gig_rquest', channelId: 'gig_request_channel',
        });
        for (const payload of payloads) {
          assert.deepEqual(payload.data, { schemaVersion: '2', notificationId: id, type: 'sub_request_invite' });
          assert.deepEqual(payload.notification, {
            title: 'Substitute Request', body: 'Open the app to view details.',
          });
        }
        payloads.length = 0;
        const ready = await publish('event_ready_to_finalize');
        assert.equal(payloads.length, 3);
        for (const payload of payloads) {
          assert.deepEqual(payload.notification, {
            title: 'Event Ready to Finalize', body: 'Open the app to view details.',
          });
          assert.deepEqual(payload.data, {
            schemaVersion: '2', notificationId: ready.id, type: 'event_ready_to_finalize',
          });
        }
        assert.deepEqual(payloads.find(payload => payload.token === android.token).android.notification,
          { sound: 'notification_event_rsvp_v2', channelId: 'rsvp_reminder_channel_v2' });
        assert.equal(payloads.find(payload => payload.token === ios.token).apns.payload.aps.sound,
          'notification_event_rsvp_v2.wav');
        payloads.length = 0;
        const chat = await publish('band_section_chat');
        assert.equal(payloads.length, 2);
        assert.ok(payloads.every(payload => payload.token !== legacy.token));
        assert.ok(payloads.every(payload => payload.notification.title === 'New Band Message'));
        assert.deepEqual(payloads.find(payload => payload.token === android.token).android.notification, {
          sound: 'default', channelId: 'chat_notifications_v2',
        });
        assert.equal(payloads.find(payload => payload.token === ios.token).apns.payload.aps.sound, 'default');
        assert.ok(await get(db, `notificationFeedV2/${recipient.uid}/${chat.id}`));

        payloads.length = 0;
        for (const type of ['direct_message', 'session_message', 'band_room_message', 'band_file_uploaded']) {
          const feed = await publish(type);
          assert.equal((await get(db, `notificationFeedV2/${recipient.uid}/${feed.id}`)).type, type);
          assert.equal((await get(db, `notificationRoutesV2/${recipient.uid}/${feed.id}`)).dispatchState, 'feed-only');
        }
        assert.equal(payloads.length, 0);
      } finally {
        for (const binding of bindings) {
          await recipient.call('unregisterNotificationInstallation', { ...binding, sequence: 2 });
        }
      }
    });

    it('keeps test pushes authenticated, restricts broadcast and rejects arbitrary sounds or other-account devices', async () => {
      const unauthenticated = await fetch(
        `http://127.0.0.1:5001/${project}/europe-west1/sendTestPushNotification`,
        { method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ data: { soundType: 'gig_rquest' } }) });
      assert.equal((await unauthenticated.json()).error.status, 'UNAUTHENTICATED');
      await assert.rejects(() => a.call('sendTestPushNotification', {
        soundType: 'gig_rquest', broadcastToAll: true,
      }), error => error.code === 'functions/permission-denied');
      for (const soundType of ['../guitarsound', '__proto__', ['gig_rquest']]) {
        await assert.rejects(() => a.call('sendTestPushNotification', { soundType }),
          error => error.code === 'functions/invalid-argument');
      }
      const binding = {
        installation: randomBytes(16).toString('hex'), proof: randomBytes(32).toString('hex'),
        token: randomBytes(32).toString('base64url'), sequence: 1,
      };
      await b.call('registerNotificationInstallation', binding);
      try {
        const result = await a.call('sendTestPushNotification', {
          soundType: 'gig_rquest', customToken: binding.token,
        });
        assert.deepEqual(result, { success: false, error: 'No registered device for this account.' });
      } finally {
        await b.call('unregisterNotificationInstallation', { ...binding, sequence: 2 });
      }
    });

    it('blocks legacy applicant data, token leaves and all private notification trees from clients', async () => {
      const root = `users/${a.uid}/info`;
      await db.ref().update({
        [`${root}/PushToken`]: 'synthetic-obsolete-token',
        [`${root}/DisplayName`]: 'Owner',
        [`userNotifications/${a.uid}/legacy/data/applicantName`]: 'private name',
        [`userNotifications/${a.uid}/legacy/type`]: 'sub_request_response',
        [`userNotifications/${a.uid}/legacy/createdAt`]: Date.now(),
      });
      for (const path of [
        root, `${root}/PushToken`, `userNotifications/${a.uid}`,
        `userNotifications/${a.uid}/legacy/data/applicantName`,
        'notificationTokenRegistry', `notificationRoutesV2/${a.uid}`, `notificationFeedV2/${a.uid}`,
      ]) await assertFails(a.rulesDb.ref(path).get());
      await assertSucceeds(a.rulesDb.ref(`${root}/DisplayName`).get());
      await assertFails(b.rulesDb.ref(`${root}/DisplayName`).get());
      await assertFails(a.rulesDb.ref(`${root}/PushToken`).set('new-synthetic-token'));
      await assertFails(a.rulesDb.ref(`notificationFeedSignals/${a.uid}`).set('forged'));
      await assertFails(b.rulesDb.ref(`notificationFeedSignals/${a.uid}`).get());
      await assertSucceeds(a.rulesDb.ref(`notificationFeedSignals/${a.uid}`).get());
      assert.equal((await a.call('listNotificationFeed')).some(row => row.id === 'legacy'), false);
      await assert.rejects(() => a.call('resolveNotification', { notificationId: 'legacy' }), notFound);
    });

    it('acknowledges an individual, a feature, and the rest of the V2 feed idempotently for the caller only', async () => {
      const own = idFor(a.uid, 'direct_message', 'ack-own');
      const feature = idFor(a.uid, 'event_invite', 'ack-feature');
      const remainder = idFor(a.uid, 'session_message', 'ack-remainder');
      const victim = idFor(b.uid, 'event_invite', 'ack-victim');
      const historical = idFor(a.uid, 'event_invite', 'ack-legacy');
      const aFeed = `notificationFeedV2/${a.uid}`;
      const bFeed = `notificationFeedV2/${b.uid}`;
      const legacy = `userNotifications/${a.uid}/${historical}`;
      const row = type => ({ type, createdAt: Date.now(), isRead: false });
      const old = { ...row('event_invite'), body: 'Historical text stays stored' };
      await db.ref().update({
        [`${aFeed}/${own}`]: row('direct_message'),
        [`${aFeed}/${feature}`]: row('event_invite'),
        [`${aFeed}/${remainder}`]: row('session_message'),
        [`${bFeed}/${victim}`]: row('event_invite'),
        [legacy]: old,
      });

      const mark = notificationId => a.call('markNotificationRead', { notificationId, uid: b.uid });
      await assert.rejects(() => mark('bad/path'), error => error.code === 'functions/invalid-argument');
      await assert.rejects(() => mark(victim), notFound);
      await assert.rejects(() => mark(historical), notFound);
      const before = await get(db, `notificationFeedSignals/${a.uid}`);
      const counts = await Promise.all([mark(own), mark(own)]);
      assert.equal(counts.reduce((sum, result) => sum + result.updatedCount, 0), 1);
      const acknowledged = await get(db, `${aFeed}/${own}`);
      assert.equal(acknowledged.isRead, true);
      assert.ok(acknowledged.readAt);
      assert.notEqual(await get(db, `notificationFeedSignals/${a.uid}`), before);
      assert.equal((await mark(own)).updatedCount, 0);
      assert.deepEqual(await get(db, `${aFeed}/${own}`), acknowledged);

      const markFeature = featureId => a.call('markFeatureNotificationsRead', { featureId, userId: b.uid });
      await assert.rejects(() => markFeature({ trim: 'invalid' }),
        error => error.code === 'functions/invalid-argument');
      assert.equal((await markFeature('band_room')).updatedCount, 1);
      assert.equal((await markFeature('band_room')).updatedCount, 0);
      assert.equal((await get(db, `${aFeed}/${feature}`)).isRead, true);
      assert.equal((await get(db, `${aFeed}/${remainder}`)).isRead, false);
      assert.equal((await a.call('markAllNotificationsRead', { userId: b.uid })).updatedCount, 1);
      assert.equal((await a.call('markAllNotificationsRead')).updatedCount, 0);
      assert.equal((await get(db, `${aFeed}/${remainder}`)).isRead, true);
      assert.equal((await get(db, `${bFeed}/${victim}`)).isRead, false);
      assert.deepEqual(await get(db, legacy), old);
      // Keep the later tests' fixture isolated from this test's read-state rows.
      await db.ref().update({
        [`${aFeed}/${own}`]: null, [`${aFeed}/${feature}`]: null,
        [`${aFeed}/${remainder}`]: null, [`${bFeed}/${victim}`]: null,
      });
    });

    it('clears only the confirmed account feed across types, keeps sources and suppresses retries', async () => {
      const owner = await client();
      const other = await client();
      const conversationId = 'clear-message-' + suffix;
      const subRequestId = 'clear-request-' + suffix;
      const conversation = { participants: { [owner.uid]: true, [other.uid]: true },
        messages: { message: { text: 'Still available' } } };
      const request = { Status: 'published', RequestType: 'Substitute', BandName: 'Test band' };
      const sources = {
        ['conversations/' + conversationId]: conversation,
        ['SubRequests/' + subRequestId]: request,
      };
      await db.ref().update({
        ...sources,
        ['userConversations/' + owner.uid + '/' + conversationId]: { otherUserId: other.uid },
        ['userConversations/' + other.uid + '/' + conversationId]: { otherUserId: owner.uid },
        ['publicSubRequests/' + subRequestId]: { id: subRequestId },
      });
      const messaging = { send: async () => assert.fail('Unexpected push') };
      const publish = (recipient, type, key, route) =>
        delivery.publish(db, messaging, recipient.uid, type, key, route, { suppressPush: true });
      const { id: read } = await publish(owner, 'direct_message', 'clear-read', { conversationId });
      const { id: unread } = await publish(owner, 'sub_request_invite', 'clear-unread', { subRequestId });
      const { id: otherId } = await publish(other, 'direct_message', 'clear-other', { conversationId });
      await owner.call('markNotificationRead', { notificationId: read });
      assert.deepEqual((await owner.call('listNotificationFeed')).map(row => row.id).sort(), [read, unread].sort());
      await assert.rejects(() => owner.call('clearNotificationFeed', { accountUid: other.uid }),
        error => error.code === 'functions/permission-denied');
      const signalPath = 'notificationFeedSignals/' + owner.uid;
      const previousSignal = await get(db, signalPath);
      assert.equal((await owner.call('clearNotificationFeed')).success, true);
      assert.notEqual(await get(db, signalPath), previousSignal);
      assert.deepEqual(await owner.call('listNotificationFeed'), []);
      assert.deepEqual((await other.call('listNotificationFeed')).map(row => row.id), [otherId]);
      await assert.rejects(() => owner.call('resolveNotification', { notificationId: unread }), notFound);
      for (const [source, value] of Object.entries(sources)) {
        assert.deepEqual(await get(db, source), value);
      }
      assert.equal((await publish(owner, 'direct_message', 'clear-read', { conversationId })).duplicate, true);
      assert.deepEqual(await owner.call('listNotificationFeed'), []);
      assert.equal((await owner.call('clearNotificationFeed')).success, true);
      const { id: next } = await publish(owner, 'direct_message', 'clear-new', { conversationId });
      assert.deepEqual((await owner.call('listNotificationFeed')).map(row => [row.id, row.isRead]), [[next, false]]);
    });

    it('publishes Band Room messages only to currently authorized recipients and denies a stale route', async () => {
      const band = `room_${suffix}`, messageId = `message_${suffix}`;
      const room = `bandconversations/${band}`;
      await db.ref().update({
        [`Bands/${band}/Members_band/${a.uid}`]: { Role: 'Leader', Status: 'active' },
        [`Bands/${band}/Members_band/${b.uid}`]: { Role: 'Member', Status: 'active' },
        [`Bands/${band}/Members_band/${outsider.uid}`]: { Role: 'Member', Status: 'inactive' },
        [`${room}/members/${a.uid}`]: true,
        [`${room}/members/${b.uid}`]: true,
        [`${room}/members/${outsider.uid}`]: true,
      });
      const type = 'band_room_message';
      const id = idFor(b.uid, type, [band, messageId]);
      const message = db.ref(`${room}/messages/${messageId}`);
      const row = await waitForRow(db, b.uid, id, () =>
        message.set({ SenderId: a.uid, Text: 'Private message text' }));
      assert.deepEqual(Object.keys(row).sort(), ['createdAt', 'isRead', 'type']);
      const trigger = require('../index').onBandRoomMessageCreated;
      await trigger.run(await message.get(), { params: { bandId: band, messageId } });
      const route = await b.call('resolveNotification', { notificationId: id });
      assert.equal(route.bandId, band);
      assert.equal(JSON.stringify(route).includes('Private message text'), false);
      for (const uid of [a.uid, outsider.uid]) {
        assert.equal(await get(db, `notificationFeedV2/${uid}/${idFor(uid, type, [band, messageId])}`), null);
      }
      await message.remove();
      await assert.rejects(() => b.call('resolveNotification', { notificationId: id }), notFound);
    });

    it('sends a session application to the canonical creator and its decision to the exact applicant', async () => {
      const sessionId = `session_${suffix}`;
      const session = db.ref(`Collabs/Sessions/${sessionId}`);
      const application = db.ref(`Collabs/Applications/${sessionId}/${b.uid}`);
      await session.set({ CreatorId: a.uid, Title: 'Session title' });
      const invite = await waitForRoute(db, a.uid,
        route => route.type === 'session_application' && route.sessionId === sessionId,
        () => application.set({ CreatorId: outsider.uid, Status: 'pending', Comment: 'Private comment' }));
      const row = await waitForRow(db, a.uid, invite, async () => {});
      assert.deepEqual(Object.keys(row).sort(), ['createdAt', 'isRead', 'type']);
      const authorized = await a.call('resolveNotification', { notificationId: invite });
      assert.equal(authorized.sessionId, sessionId);
      assert.equal('applicantId' in authorized, false);
      assert.equal(JSON.stringify(authorized).includes('Private comment'), false);
      assert.equal(await get(db, `notificationRoutesV2/${outsider.uid}`), null);
      const decision = await waitForRoute(db, b.uid,
        route => route.type === 'session_application_status' && route.sessionId === sessionId,
        () => application.child('Status').set('accepted'));
      const accepted = await b.call('resolveNotification', { notificationId: decision });
      assert.equal(accepted.title, 'Session application accepted');
      await assert.rejects(() => a.call('resolveNotification', { notificationId: decision }), notFound);
      await application.remove();
      await assert.rejects(() => a.call('resolveNotification', { notificationId: invite }), notFound);
      await assert.rejects(() => b.call('resolveNotification', { notificationId: decision }), notFound);
    });

    it('delivers one private-data-free alert after concurrent claims, with no retry after an ambiguous send', async () => {
      const installation = randomBytes(16).toString('hex');
      await a.call('registerNotificationInstallation', {
        installation, proof: randomBytes(32).toString('hex'), sequence: 1,
        token: randomBytes(32).toString('base64url'),
      });
      const payloads = [];
      const messaging = {
        send: async payload => {
          payloads.push(payload);
          throw Object.assign(new Error('provider result unknown'), { code: 'messaging/unknown' });
        },
      };
      const publish = () => delivery.publish(db, messaging, a.uid, 'event_invite', suffix, {
        bandId: 'privateBand', eventId: 'privateEvent',
      });
      const results = await Promise.all([publish(), publish(), publish()]);
      await publish();
      assert.equal(payloads.length, 1);
      assert.equal(new Set(results.map(result => result.id)).size, 1);
      const { id } = results[0];
      assert.deepEqual(payloads[0].notification, {
        title: 'Event Request', body: 'Open the app to view details.',
      });
      assert.deepEqual(payloads[0].data, { schemaVersion: '2', notificationId: id, type: 'event_invite' });
      assert.deepEqual(payloads[0].android, legacyReminder);
      assert.equal(payloads[0].apns.payload.aps.sound, 'reminder_rsvp.wav');
      const row = await get(db, `notificationFeedV2/${a.uid}/${id}`);
      assert.deepEqual(Object.keys(row).sort(), ['createdAt', 'isRead', 'type']);
      await assert.rejects(() => b.call('resolveNotification', { notificationId: id }), notFound);
    });

    it('uses the saved request type and instrument in authorized previews, including legacy requests', async () => {
      const voices = [
        ['sub_request_invite', { RequestType: 'Substitute', VoicePart: 'Electric Guitar' },
          'Substitute · Electric Guitar'],
        ['sub_request', { role: 'Other', voicePart: 'Tenor Sax' }, 'Other · Tenor Sax'],
        ['sub_request', { RequestType: 'New Member', Role: 'Bass' }, 'New Band Member · Bass'],
        ['sub_request', { Role: 'Substitute', VoicePart: 'Musician' }, 'Substitute'],
      ];
      for (const [index, [type, fields, title]] of voices.entries()) {
        const subRequestId = ['notice', suffix, index].join('_');
        await db.ref('SubRequests/' + subRequestId).set({
          ...fields, BandName: 'Test band', NotificationMode: 'direct', TargetUserIds: [b.uid],
        });
        const { id } = await delivery.publish(db, {}, b.uid, type, subRequestId, { subRequestId });
        const row = (await b.call('listNotificationFeed')).find(item => item.id === id);
        assert.equal(row.title, title);
        assert.ok(row.body.startsWith('Test band'));
        const preview = await b.call('resolveNotification', { notificationId: id, preview: true });
        assert.equal(preview.title, title);
        assert.equal(preview.body, row.body);
        const exact = await b.call('resolveNotification', { notificationId: id });
        assert.equal(exact.request.id, subRequestId);
        await assert.rejects(() => outsider.call('resolveNotification', { notificationId: id }), notFound);
      }
    });

    it('routes several matching slots to a safe list and one matching slot to the exact request', async () => {
      const publicationId = `pub_${suffix}`;
      const first = `first_${suffix}`, second = `second_${suffix}`, hidden = `hidden_${suffix}`;
      const privateDescription = 'exact authorized Description';
      const request = { PublicationId: publicationId, Status: 'published',
        NotificationMode: 'grouped', Description: privateDescription, BandName: 'Band' };
      await db.ref().update({
        [`SubRequests/${first}`]: { ...request, RequestType: 'Substitute', VoicePart: 'Electric Guitar' },
        [`SubRequests/${second}`]: { ...request, RequestType: 'Substitute', VoicePart: 'Bass' },
        [`SubRequests/${hidden}`]: { ...request, RequestType: 'Substitute', VoicePart: 'Private Instrument' },
        [`subRequestAudience/${first}/${b.uid}`]: true,
        [`subRequestAudience/${second}/${b.uid}`]: true,
        [`subRequestPublications/${publicationId}`]: {
          slots: [first, second, hidden].map(subRequestId => ({ subRequestId })),
        },
      });
      const id = createHash('sha256').update(JSON.stringify([b.uid, 'grouped_sub_request', publicationId])).digest('hex');
      const rowRef = db.ref(`notificationFeedV2/${b.uid}/${id}`);
      let listener;
      try {
        await new Promise((resolve, reject) => {
          listener = rowRef.on('value', snap => { if (snap.exists()) resolve(); }, reject);
        });
      } finally {
        rowRef.off('value', listener);
      }
      const resolve = data => b.call('resolveNotification', { notificationId: id, ...data });
      const group = await resolve();
      assert.equal(group.kind, 'group');
      assert.equal(group.title, 'Substitute · Electric Guitar, Bass');
      assert.ok(group.body.startsWith('Band'));
      assert.equal(JSON.stringify(group).includes('Private Instrument'), false);
      assert.deepEqual(group.matches.map(slot => slot.id), [first, second]);
      assert.equal(JSON.stringify(group).includes(privateDescription), false);
      await assert.rejects(() => resolve({ slotId: hidden }), notFound);
      const exact = await resolve({ slotId: second });
      assert.equal(exact.request.id, second);
      assert.equal(exact.title, 'Substitute · Bass');
      assert.equal(exact.request.description, privateDescription);
      await db.ref(`SubRequests/${second}/Status`).set('cancelled');
      assert.equal((await resolve()).request.id, first);
      await assert.rejects(() => resolve({ slotId: second }), notFound);
      await db.ref(`subRequestAudience/${first}/${b.uid}`).remove();
      await assert.rejects(() => resolve(), notFound);
    });

    it('converges callable and response trigger, routes the exact responder and denies a former manager', async () => {
      const band = `band_${suffix}`, id = `request_${suffix}`;
      await db.ref().update({
        [`Bands/${band}/Name`]: 'Test band',
        [`Bands/${band}/Members_band/${a.uid}`]: { Role: 'Leader', Status: 'active' },
        [`SubRequests/${id}`]: {
          Status: 'published', BandId: band, BandName: 'Test band', CreatorUserId: a.uid,
          Description: 'private request text', VoicePart: 'Bass',
        },
      });
      await Promise.all([b.call('respondToSubRequest', { subRequestId: id }), b.call('respondToSubRequest', { subRequestId: id })]);
      const rows = await a.call('listNotificationFeed');
      const response = rows.filter(row => row.type === 'sub_request_response' && row.data.subRequestId === id);
      assert.equal(response.length, 1);
      const notificationId = response[0].id;
      const preview = await a.call('resolveNotification', { notificationId, preview: true });
      assert.equal(preview.title, 'Gig Request Response');
      assert.equal('responderId' in preview || 'request' in preview, false);
      assert.equal(JSON.stringify(rows).includes('private request text'), false);
      const exact = await a.call('resolveNotification', { notificationId });
      assert.equal(exact.request.id, id);
      assert.equal(exact.responderId, b.uid);
      await assert.rejects(() => b.call('resolveNotification', { notificationId }), notFound);
      await db.ref(`Bands/${band}/Members_band/${a.uid}/Status`).set('inactive');
      await assert.rejects(() => a.call('resolveNotification', { notificationId }), notFound);
      assert.equal((await a.call('listNotificationFeed')).some(row => row.id === notificationId), false);
    });

    it('routes Event Requests to the exact band event and fails closed on deletion', async () => {
      const band = `event_band_${suffix}`, event = `event_${suffix}`;
      await db.ref().update({
        [`Bands/${band}/Name`]: 'Event band',
        [`Bands/${band}/Members_band/${b.uid}`]: { Role: 'Member', Status: 'active' },
        [`Bands/${band}/Events/${event}`]: { title: 'Private title', createdBy: a.uid, eventType: 'Rehearsal' },
      });
      const { id } = await delivery.publish(db, {}, b.uid, 'event_invite', [band, event], { bandId: band, eventId: event });
      const result = await b.call('resolveNotification', { notificationId: id });
      assert.equal(result.title, 'Event Request');
      assert.equal(result.bandId, band);
      assert.equal(result.eventId, event);
      assert.equal(result.memberAccess, true);
      assert.equal(JSON.stringify(result).includes('Private title'), false);
      await db.ref(`Bands/${band}/Members_band/${b.uid}/Status`).set('inactive');
      await assert.rejects(() => b.call('resolveNotification', { notificationId: id }), notFound);
      await db.ref(`Bands/${band}/Members_band/${b.uid}/Status`).set('active');
      await db.ref(`Bands/${band}/Events/${event}`).remove();
      await assert.rejects(() => b.call('resolveNotification', { notificationId: id }), notFound);
    });
  });
}
