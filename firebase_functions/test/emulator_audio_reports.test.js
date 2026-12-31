'use strict';
// Run with a local RTDB emulator. Auth and FCM are deterministic doubles.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const firebase = require('firebase-admin');
const {initializeTestEnvironment, assertFails} = require('@firebase/rules-unit-testing');
const safety = require('../user_safety');
const storage = require('../storage_media');
const alerts = require('../moderation_alerts');
const notifications = require('../notification_access');
const delivery = require('../notification_delivery');

for (const rules of ['database.rules.json', 'database.transitional.rules.json']) {
  describe('Map audio complaints: ' + rules, function () {
    this.timeout(15000);
    const projectId = rules.includes('transitional') ? 'demo-audio-compat' : 'demo-audio-rules';
    const id = 'a'.repeat(32);
    const replacement = 'b'.repeat(32);
    let app, env, db, users, pushes;
    const admin = {
      database: () => db,
      auth: () => ({
        getUser: async uid => users[uid],
        listUsers: async (_, page) => page ? {users: [users.backup]} :
          {users: Object.values(users).filter(user => user.uid !== 'backup'), pageToken: 'next'},
      }),
      messaging: () => ({send: async message => { pushes.push(message); return 'sent'; }}),
    };
    const read = async p => (await db.ref(p).get()).val();
    const auth = uid => ({uid, token: {ugcModerator: uid !== 'viewer'}});
    const options = uid => alerts.notificationOptions(admin, {auth: auth(uid)}, {});
    const call = (uid, action, data = {}) => safety.handler(admin, {auth: auth(uid), data: {action, ...data}});
    const submit = (uid = 'viewer', patch = {}) => call(uid, 'report', {
      kind: 'map_audio', id, containerId: 'gig', source: 'public_calendar',
      reason: 'copyright', note: 'Private note', ...patch,
    });
    const first = async () => (await call('mod', 'queue')).items[0];
    const review = (reportId, decision = 'hide') => call('mod', 'review', {reportId, decision});
    const pin = {source: 'public_calendar', targetId: 'gig'};
    const track = {ownerId: 'owner', state: 'ready', kind: 'mapTrack', trackTitle: 'Song',
      trackInfo: 'Credits', contentType: 'audio/wav', path: 'privateMedia/secret'};
    const location = {mapTrackId: id, latitude: 59.36, longitude: 18};
    const gig = {...location, createdBy: 'owner', title: 'Gig', status: 'published',
      endDateTime: new Date(Date.now() + 86400000).toISOString()};
    before(async () => {
      const host = process.env.FIREBASE_DATABASE_EMULATOR_HOST;
      assert.match(host || '', /^(127\.0\.0\.1|localhost):\d+$/);
      env = await initializeTestEnvironment({projectId, database: {
        host: host.split(':')[0], port: Number(host.split(':')[1]),
        rules: fs.readFileSync(path.join(__dirname, '../..', rules), 'utf8'),
      }});
      app = firebase.initializeApp({projectId, databaseURL: 'http://' + host + '?ns=' + projectId}, projectId);
      db = app.database();
    });
    after(async () => {await app?.delete(); await env?.cleanup();});
    beforeEach(async () => {
      pushes = [];
      users = Object.fromEntries(['owner','viewer','mod','backup','disabled','suspended','ordinary'].map(uid =>
        [uid, {uid, disabled: uid === 'disabled', customClaims: {ugcModerator: !['viewer','ordinary'].includes(uid)}}]));
      await db.ref().set({
        storageMediaObjects: {[id]: track, [replacement]: {...track, trackTitle: 'New take'}},
        PublicEvents: {gig}, publicMapEventFeed: {'event:public:gig': location},
        moderationSuspensions: {suspended: true},
      });
    });

    it('checks playback rights, publication, owner, file type and pending approval', async () => {
      await assert.rejects(submit('owner'));
      await assert.rejects(submit('viewer', {id: replacement}));
      await assert.rejects(submit('viewer', {containerId: 'other'}));
      await assert.rejects(submit('viewer', {source: 'substitute'}));
      await assert.rejects(submit('viewer', {reason: 'fake'}));
      const object = db.ref('storageMediaObjects/' + id);
      await object.update({kind: 'profileAudio'});
      await assert.rejects(submit());
      await object.update({kind: 'mapTrack', state: 'pending'});
      await assert.rejects(submit());
      await object.update({state: 'ready'});
      await db.ref('PublicEvents/gig/endDateTime').set('2000-01-01T00:00:00Z');
      await assert.rejects(submit());
      assert.equal(await read('moderationReports'), null);
    });

    it('protects the queue, limits review playback to one open case and hides only the recording', async () => {
      await Promise.all([submit(), submit()]);
      const items = (await call('mod', 'queue')).items;
      assert.equal(items.length, 1);
      const reportId = items[0].id;
      assert.equal(items[0].evidence.trackTitle, 'Song');
      assert.doesNotMatch(JSON.stringify(items), /viewer|privateMedia/);
      assert.deepEqual((await call('owner', 'queue')).items, []);
      await assert.rejects(call('owner', 'review', {reportId, decision: 'hide'}));
      await assert.rejects(call('ordinary', 'queue', {reportId}));
      await assert.rejects(call('viewer', 'review', {reportId, decision: 'hide'}));
      await assertFails(env.authenticatedContext('viewer').database().ref('moderationReports/' + reportId).get());
      await assertFails(env.authenticatedContext('viewer').database().ref('storageMediaObjects/' + id + '/state').set('hidden'));
      await assert.rejects(storage.readable(db, 'mod', replacement, true, {reportId}));
      await assert.rejects(storage.readable(db, 'mod', id, true, {reportId: 'f'.repeat(64)}));
      assert.equal((await storage.readable(db, 'mod', id, true, {reportId})).trackTitle, 'Song');
      await review(reportId);
      await assert.rejects(storage.readable(db, 'viewer', id, false, pin));
      await assert.rejects(storage.readable(db, 'mod', id, true, {reportId}));
      assert.equal(await read('storageMediaObjects/' + id + '/state'), 'hidden');
      assert.deepEqual(await read('PublicEvents/gig'), gig);
      assert.deepEqual(await read('publicMapEventFeed/event:public:gig'), location);
      assert.equal((await first()), undefined);
    });

    it('an old complaint cannot remove the replacement on the same calendar pin', async () => {
      await submit();
      const report = await first();
      await db.ref().update({'PublicEvents/gig/mapTrackId': replacement,
        'publicMapEventFeed/event:public:gig/mapTrackId': replacement});
      await review(report.id);
      assert.equal((await storage.readable(db, 'viewer', replacement, false, pin)).trackTitle, 'New take');
      await assert.rejects(review(report.id));
    });

    it('respects Favorites and deduplicates a recording shared by two substitute slots', async () => {
      const slot = {mapTrackId: id, CreatorUserId: 'owner', BandId: 'band', showOnMapView: true,
        RequestType: 'Substitute', Status: 'published', IsFavoritesOnly: true};
      const feed = {...location, showOnMapView: true};
      await db.ref().update({['storageMediaObjects/' + id + '/bandId']: 'band',
        SubRequests: {one: slot, two: slot}, userSubRequestFeed: {viewer: {one: feed, two: feed}}});
      const target = {source: 'substitute', containerId: 'one'};
      await assert.rejects(submit('ordinary', target));
      await submit('viewer', target);
      await submit('viewer', {...target, containerId: 'two'});
      const queue = await call('mod', 'queue');
      assert.equal(queue.items.length, 1);
      await review(queue.items[0].id);
      for (const targetId of ['one', 'two']) {
        await assert.rejects(storage.readable(db, 'viewer', id, false, {source:'substitute', targetId}));
        assert.deepEqual(await read('SubRequests/' + targetId), slot);
        assert.deepEqual(await read('userSubRequestFeed/viewer/' + targetId), feed);
      }
    });

    it('pushes opaque alerts once, resolves only for current moderators and drops closed cases', async () => {
      await submit();
      const reportId = (await first()).id;
      const row = await read('moderationReports/' + reportId);
      for (const [i, uid] of Object.keys(users).entries()) {
        await delivery.changeBinding(db, uid, {accountUid: uid, installation: String(i).repeat(32),
          proof: 'a'.repeat(64), sequence: 1, token: 'test-device-token-' + uid, soundProfile: 'ios-v2'});
      }
      await alerts.notifyAudioReport(admin, reportId, row);
      await alerts.notifyAudioReport(admin, reportId, row);
      assert.deepEqual(pushes.map(p => p.token).sort(), ['test-device-token-backup', 'test-device-token-mod']);
      for (const {data, notification} of pushes) {
        assert.deepEqual(Object.keys(data).sort(), ['notificationId', 'schemaVersion', 'type']);
        assert.doesNotMatch(JSON.stringify({data,notification}), /viewer|owner|Private note|Song|copyright/);
        assert.notEqual(data.notificationId, reportId);
      }
      const list = () => notifications.list(db, 'mod', options('mod'));
      const feed = await list();
      assert.equal(feed.length, 1);
      const open = () => notifications.resolve(db, 'mod', feed[0].id, null, options('mod'));
      assert.equal((await open()).reportId, reportId);
      users.mod.customClaims.ugcModerator = false;
      assert.deepEqual(await list(), []);
      await assert.rejects(open());
      await assert.rejects(call('mod', 'queue'));
      users.mod.customClaims.ugcModerator = true;
      await review(reportId, 'dismiss');
      await assert.rejects(open());
      assert.deepEqual(await list(), []);
      assert.equal((await storage.readable(db, 'viewer', id, false, pin)).state, 'ready');
    });
  });
}
