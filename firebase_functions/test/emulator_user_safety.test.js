'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const admin = require('firebase-admin');
const {initializeTestEnvironment, assertFails, assertSucceeds} = require('@firebase/rules-unit-testing');
const {initializeApp, deleteApp} = require('firebase/app');
const {getAuth, connectAuthEmulator, signInWithCustomToken} = require('firebase/auth');
const {getFunctions, connectFunctionsEmulator, httpsCallable} = require('firebase/functions');

const projectId = 'demo-musicians-test';
const banned = ['fag', 'got'].join('');
const callError = code => error => error?.code === 'functions/' + code;

for (const rules of ['database.rules.json', 'database.transitional.rules.json']) {
  describe('UGC moderation and blocking under ' + rules, function () {
    this.timeout(120000);
    const tag = rules.includes('transitional') ? 't' : 'f';
    const uids = Object.fromEntries(['alice', 'bob', 'moderator', 'outsider'].map(role => [role, 'ugc_' + tag + '_' + role]));
    const band = 'ugc_band_' + tag;
    const agreement = 'ugc_agreement_' + tag;
    const event = 'ugc_event_' + tag;
    const listing = 'ugc_listing_' + tag;
    const apps = [];
    let app, db, env, clients;
    const ref = path => db.ref(path);
    const read = async path => (await ref(path).get()).val();
    const safety = (role, action, data = {}) => clients[role].call('userSafety', {...data, action});
    const message = (role, conversationId, text = 'Test message') =>
      clients[role].call('sendDirectMessage', {conversationId, text, receiverUserId: uids.outsider});
    const report = (role, kind, id, containerId) => safety(role, 'report',
      {kind, id, ...(containerId ? {containerId} : {}), reason: 'harassment', note: 'Synthetic review'});
    const send = async (role, method, params, body) => {
      const url = new URL('http://127.0.0.1:5001/' + projectId + '/europe-west1/storageMedia');
      for (const [k,v] of Object.entries(params)) url.searchParams.set(k, v);
      const headers = role ? {authorization: 'Bearer ' + await clients[role].user.getIdToken()} : {};
      if (body) headers['Content-Type'] = Buffer.isBuffer(body) ? 'application/octet-stream' : 'application/json';
      return fetch(url, {method, headers, body: body && (Buffer.isBuffer(body) ? body : JSON.stringify(body))});
    };

    before(async () => {
      app = admin.initializeApp({projectId, databaseURL: 'http://127.0.0.1:9000?ns=' + projectId}, 'ugc_admin_' + tag);
      db = app.database();
      env = await initializeTestEnvironment({projectId, database: {
        host: '127.0.0.1', port: 9000, rules: fs.readFileSync(path.join(__dirname, '../..', rules), 'utf8'),
      }});
      clients = {};
      for (const [role, uid] of Object.entries(uids)) {
        await app.auth().createUser({uid});
        if (role === 'moderator') await app.auth().setCustomUserClaims(uid, {ugcModerator:true});
        const client = initializeApp({projectId, apiKey: 'emulator-only'}, uid);
        apps.push(client);
        const auth = getAuth(client);
        connectAuthEmulator(auth, 'http://127.0.0.1:9099', {disableWarnings:true});
        const {user} = await signInWithCustomToken(auth, await app.auth().createCustomToken(uid));
        const functions = getFunctions(client, 'europe-west1');
        connectFunctionsEmulator(functions, '127.0.0.1', 5001);
        clients[role] = {user, call: async (name, data) => (await httpsCallable(functions, name, {timeout:110000})(data)).data};
        await ref('publicUserProfiles/' + uid).set({DisplayName: role});
      }
      await ref('Bands/' + band).set({
        Name: 'Synthetic band',
        Members_band: {[uids.alice]: {Role:'Leader'}, [uids.bob]: {Role:'Member', Status:'on_hold'}},
        Events: {[event]: {title:'Synthetic event', createdBy:uids.alice, startDateTime:'2099-12-10T18:00:00Z'}},
      });
      const people = {[uids.alice]:true, [uids.bob]:true};
      await ref('conversations/' + agreement).set({
        conversationType:'agreement', participants:people, agreement:{id:agreement, bandId:band},
      });
      await ref('bandconversations/' + band + '/members').set(people);
      await ref('marketplaceListings/' + listing).set({userId:uids.alice,title:'Synthetic listing',description:'Original text'});
    });

    after(async () => {
      for (const app of apps) await deleteApp(app);
      await env?.cleanup();
      await app?.delete();
    });

    it('receives reports, restricts the queue and redacts exactly the reported message', async () => {
      const direct = (await clients.alice.call('getOrCreateDirectConversation', {otherUserId:uids.bob})).conversationId;
      const {messageId} = await message('alice', direct, 'Synthetic offensive message');
      await assert.rejects(report('outsider','message',messageId,direct),callError('not-found'));
      await assert.rejects(report('outsider','request','missing_' + tag),callError('not-found'));
      await assert.rejects(report('alice','listing',listing),callError('not-found'));
      assert.deepEqual(await report('bob','message',messageId,direct),{received:true});
      await report('bob','message',messageId,direct);
      const queue = await safety('moderator','queue');
      const rows = queue.items.filter(item => item.itemId === messageId);
      assert.equal(rows.length,1);
      const row = rows[0];
      assert.equal(row.evidence.text,'Synthetic offensive message');
      assert.equal(row.reporterId,undefined);
      assert.equal(row.evidence.participants,undefined);
      for (const role of ['alice','bob','outsider']) {
        await assert.rejects(safety(role,'queue'),callError('permission-denied'));
        await assert.rejects(safety(role,'review',{reportId:row.id,decision:'hide'}),callError('permission-denied'));
        const rtdb = env.authenticatedContext(uids[role]).database();
        await assertFails(rtdb.ref('moderationReports/' + row.id).get());
        await assertFails(rtdb.ref('moderationReports/' + row.id).set({status:'dismissed'}));
        await assertFails(rtdb.ref('userBlocks/' + uids.alice + '/' + uids.bob).set(true));
      }
      await safety('moderator','review',{reportId:row.id,decision:'hide'});
      assert.equal(await read('conversations/' + direct + '/messages/' + messageId + '/text'),'Content removed by moderation.');
      assert.equal(await read('userConversations/' + uids.bob + '/' + direct + '/lastMessageText'),'Content removed by moderation.');
      assert.equal(await read('moderationReports/' + row.id + '/status'),'hide');
    });

    it('blocks new and existing direct sends without changing shared groups, events or agreements', async () => {
      const direct = (await clients.alice.call('getOrCreateDirectConversation',{otherUserId:uids.bob})).conversationId;
      const group = (await clients.alice.call('createMessagesGroupConversation',{
        groupName:'Shared group',participantIds:[uids.bob,uids.outsider],
      })).conversationId;
      await safety('alice','block',{userId:uids.bob});
      await safety('alice','block',{userId:uids.outsider});
      const original = await read('conversations/' + direct + '/messages');
      const feed = await read('userNotifications/' + uids.alice);
      await assert.rejects(message('bob',direct),callError('permission-denied'));
      await assert.rejects(message('alice',direct),callError('permission-denied'));
      await assert.rejects(message('bob',agreement),callError('permission-denied'));
      await assert.rejects(clients.outsider.call('getOrCreateDirectConversation',{otherUserId:uids.alice}),callError('permission-denied'));
      assert.deepEqual(await read('conversations/' + direct + '/messages'),original);
      assert.deepEqual(await read('userNotifications/' + uids.alice),feed);
      await clients.bob.call('sendBandSectionMessage',{conversationId:group,text:'Shared group message'});
      const bob = env.authenticatedContext(uids.bob).database();
      await assertSucceeds(bob.ref('conversations/' + agreement).get());
      await assertSucceeds(bob.ref('bandMemberEvents/' + band + '/' + event).get());
      await assertSucceeds(bob.ref('bandconversations/' + band + '/messages/ok').set({SenderId:uids.bob,Text:'Still a member'}));
      assert.equal(await read('conversations/' + agreement + '/agreement/id'),agreement);
      assert.deepEqual((await safety('alice','blocks')).users.map(row => row.userId).sort(),[uids.bob,uids.outsider].sort());
      await safety('alice','unblock',{userId:uids.bob});
      assert.ok((await message('bob',direct,'Direct contact restored')).messageId);
    });

    it('filters chat and public text before first publication and allows ordinary wording', async () => {
      const direct = (await clients.alice.call('getOrCreateDirectConversation',{otherUserId:uids.bob})).conversationId;
      await assert.rejects(message('alice',direct,'Blocked wording: ' + banned.toUpperCase()),callError('invalid-argument'));
      const rtdb = env.authenticatedContext(uids.alice).database();
      const other = env.authenticatedContext(uids.outsider).database();
      await assertFails(rtdb.ref('marketplaceListings/rejected_' + tag).set({userId:uids.alice,title:banned}));
      await assertFails(rtdb.ref('PublicEvents/rejected_' + tag).set({createdBy:uids.alice,description:'line\n' + banned}));
      await assertFails(rtdb.ref('users/' + uids.alice + '/info/About').set(banned));
      await assertFails(rtdb.ref('bandconversations/' + band + '/messages/rejected').set({SenderId:uids.alice,Text:banned}));
      assert.equal((await other.ref('marketplaceListings/rejected_' + tag).get()).exists(),false);
      await assertSucceeds(rtdb.ref('marketplaceListings/' + listing + '/title').set('Guitar available'));
    });

    it('binds event chat to the active room and revokes access on exclusion or closure', async () => {
      const eventId = 'chat_' + tag;
      const mutate = (role, data) => clients[role].call('mutateBandEvent', {bandId:band, eventId, ...data});
      await mutate('alice', {action:'save', createEventChat:true,
        event:{title:'Concert', startDateTime:'2099-12-10T18:00:00Z'}});
      const roomId = await read(`Bands/${band}/Events/${eventId}/temporaryRoomId`);
      const room = `eventRoomChats/${band}/${eventId}/${roomId}`;
      const open = role => mutate(role, {action:'openChat', roomId});
      const client = role => env.authenticatedContext(uids[role]).database();
      const alice = client('alice'), bob = client('bob'), outsider = client('outsider');
      const path = room + '/messages';
      const msg = {SenderId:uids.bob, Text:'Soundcheck', Timestamp:new Date().toISOString()};
      await assert.rejects(open('outsider'), callError('not-found'));
      await assert.rejects(mutate('bob', {action:'openChat', roomId, eventId:event}), callError('not-found'));
      await assertFails(outsider.ref(room + '/access/' + uids.outsider).set('original'));
      await open('alice');
      await open('bob');
      await assertFails(bob.ref(path + '/fake').set({...msg, SenderId:uids.alice}));
      await assertFails(bob.ref(path + '/bad').set({...msg, Text:banned}));
      await assertSucceeds(bob.ref(path + '/first').set(msg));
      const messages = await assertSucceeds(alice.ref(path).orderByChild('Timestamp').get());
      assert.equal(messages.val().first.Text, msg.Text);
      await assertFails(outsider.ref(path).get());
      await assertFails(outsider.ref(path + '/message').set({...msg, SenderId:uids.outsider}));
      const payload = {kind:'event_message', id:'first', containerId:band, eventId, reason:'harassment'};
      await assert.rejects(safety('outsider','report',payload),callError('not-found'));
      await safety('alice','report',payload);
      const row = (await safety('moderator','queue')).items.find(item =>
        item.kind === 'event_message' && item.itemId === 'first');
      assert.equal(row.evidence.Text, msg.Text);
      await safety('moderator','review',{reportId:row.id,decision:'hide'});
      assert.equal(await read(path + '/first/moderated'), true);
      await mutate('alice', {action:'save', event:{excludedMemberIds:[uids.bob]}});
      await assert.rejects(open('bob'), callError('not-found'));
      await assertFails(bob.ref(path + '/excluded').set(msg));
      await assertFails(client('bob').ref(path).get());
      await open('alice');
      const meta = `Bands/${band}/eventRooms/${roomId}`;
      const source = `Bands/${band}/Events/${eventId}`;
      const before = await read(source);
      await assertFails(alice.ref(meta + '/isClosed').set(true));
      await assertFails(alice.ref(meta).remove());
      for (const action of ['closeChat','deleteChat']) {
        await assert.rejects(mutate('bob', {action, roomId}),callError('permission-denied'));
        await assert.rejects(mutate('alice', {action, roomId:'wrong'}),callError('permission-denied'));
        await assert.rejects(mutate('alice', {action, roomId, eventId:event}),callError('permission-denied'));
      }
      await mutate('alice', {action:'closeChat', roomId});
      assert.equal(await read(meta + '/isClosed'),true);
      assert.equal(await read(path + '/first/moderated'), true);
      assert.deepEqual(await read(source),before);
      await assertFails(client('alice').ref(path).get());
      await assertFails(alice.ref(path + '/closed').set({...msg, SenderId:uids.alice}));
      await assert.rejects(open('alice'),callError('not-found'));
      await mutate('alice', {action:'deleteChat', roomId});
      assert.equal(await read(meta),null);
      assert.equal(await read(room),null);
      delete before.temporaryRoomId;
      delete before.chatAudienceVersion;
      assert.deepEqual(await read(source),before);
      await assert.rejects(open('alice'),callError('not-found'));
      await assertFails(alice.ref(path + '/deleted').set({...msg, SenderId:uids.alice}));
      await mutate('alice', {action:'delete'});
    });

    it('moderates shared event payment details on create and edit without losing existing terms', async () => {
      const eventId = 'payment_' + tag;
      const path = 'Bands/' + band + '/Events/' + eventId;
      const payment = {amount:1500,currency:'SEK',details:'Includes transport'};
      const save = fields => clients.alice.call('mutateBandEvent',{
        action:'save', bandId:band, eventId, event:fields,
      });
      const base = {title:'Concert', startDateTime:'2099-12-10T18:00:00Z'};
      const rejected = {...payment, details:banned};
      await assert.rejects(save({...base,payment:rejected}),callError('invalid-argument'));
      assert.equal(await read(path),null);
      await save({...base,payment});
      await assert.rejects(save({payment:rejected}),callError('invalid-argument'));
      await save({title:'Concert updated'});
      assert.deepEqual(await read(path + '/payment'),payment);
      await save({payment:null});
      assert.equal(await read(path + '/payment'),null);
    });

    it('filters RSVP notes without changing valid replies and restricts moderation to the selected performance', async () => {
      const fixtureBand = band + '_rsvp';
      const fixtureEvent = event + '_notes';
      const eventPath = 'Bands/' + fixtureBand + '/Events/' + fixtureEvent;
      const session = 'ugc_session_notes_' + tag;
      const first = 'morning', second = 'evening';
      const timestamp = '2099-12-01T10:00:00Z';
      const good = text => ({status:'UNCERTAIN', timestamp, uncertainReason:text});
      await ref('Bands/' + fixtureBand).set({
        Name:'RSVP moderation band',
        Members_band:{[uids.alice]:{Role:'Leader'},[uids.bob]:{Role:'Member'}},
        Events:{[fixtureEvent]:{
          title:'Two shows', createdBy:uids.alice, startDateTime:'2099-12-10T18:00:00Z',
          requireResponse:true,
          rehearsals:[{id:first,title:'Morning show'},{id:second,title:'Evening show'}],
          externalInvitees:{[uids.outsider]:{source:'manual',status:'pending'}},
        }},
      });
      await ref().update({
        ['Collabs/Sessions/' + session]:{CreatorId:uids.alice,Title:'Synthetic session',Status:'active'},
        ['Collabs/Applications/' + session + '/' + uids.bob]:{CreatorId:uids.alice,Status:'accepted'},
      });
      const replyPath = eventPath + '/Responses/' + uids.bob;
      const firstPath = eventPath + '/ScheduleResponses/' + first + '/' + uids.bob;
      const secondPath = eventPath + '/ScheduleResponses/' + second + '/' + uids.bob;
      const sessionPath = 'Collabs/SessionResponses/' + session + '/' + uids.bob;
      const authorDb = env.authenticatedContext(uids.bob).database();
      for (const path of [replyPath, firstPath, sessionPath]) {
        await assertFails(authorDb.ref(path).set(good('blocked: ' + banned)));
        assert.equal(await read(path),null);
      }
      await assertSucceeds(authorDb.ref(replyPath).set({status:'YES',timestamp,comment:'Travel arranged'}));
      await assertSucceeds(authorDb.ref(firstPath).set(good('First performance note')));
      await assertSucceeds(authorDb.ref(secondPath).set(good('Second performance note')));
      await assertSucceeds(authorDb.ref(sessionPath).set(good('Schedule conflict')));
      await assert.rejects(clients.outsider.call('mutateBandEvent',{
        action:'inviteResponse', bandId:fixtureBand, eventId:fixtureEvent, status:'maybe', comment:banned,
      }),callError('invalid-argument'));
      await clients.outsider.call('mutateBandEvent',{
        action:'inviteResponse', bandId:fixtureBand, eventId:fixtureEvent, status:'maybe', comment:'Guest note',
      });

      const target = {kind:'schedule_rsvp_note', id:uids.bob, containerId:fixtureBand,
        eventId:fixtureEvent, reason:'harassment'};
      for (const role of ['bob','outsider','moderator']) {
        await assert.rejects(safety(role,'report',{...target,scheduleItemId:first}),callError('not-found'));
      }
      await assert.rejects(safety('alice','report',{...target,scheduleItemId:'other'}),callError('not-found'));
      await safety('alice','report',{...target,scheduleItemId:first});
      await safety('alice','report',{...target,scheduleItemId:first});
      await safety('alice','report',{...target,scheduleItemId:second});
      await safety('alice','report',{...target,kind:'event_rsvp_note'});
      await safety('alice','report',{...target,kind:'guest_rsvp_note',id:uids.outsider});

      const pendingRows = (await safety('moderator','queue')).items;
      const performances = pendingRows.filter(row => row.kind === target.kind && row.itemId === uids.bob);
      assert.equal(performances.length,2);
      assert.equal(pendingRows.find(row => row.kind === 'event_rsvp_note' && row.itemId === uids.bob).evidence.comment,'Travel arranged');
      assert.equal(pendingRows.find(row => row.kind === 'guest_rsvp_note' && row.itemId === uids.outsider).evidence.comment,'Guest note');
      const firstReport = performances.find(row => row.evidence.uncertainReason === 'First performance note');
      assert.deepEqual(firstReport.context,{eventTitle:'Two shows',performanceTitle:'Morning show'});
      assert.deepEqual(firstReport.evidence,{uncertainReason:'First performance note'});
      const staleReport = performances.find(row => row.evidence.uncertainReason === 'Second performance note');
      await assertSucceeds(authorDb.ref(secondPath).set(good('Updated second note')));
      await assert.rejects(safety('moderator','review',{reportId:staleReport.id,decision:'hide'}),callError('not-found'));
      assert.deepEqual(await read(secondPath),good('Updated second note'));
      await safety('alice','report',{...target,scheduleItemId:second});
      const updatedReport = (await safety('moderator','queue')).items.find(
        row => row.evidence?.uncertainReason === 'Updated second note');
      assert.ok(updatedReport && updatedReport.id !== staleReport.id);

      await safety('moderator','review',{reportId:firstReport.id,decision:'hide'});
      assert.deepEqual(await read(firstPath),good('Content removed by moderation.'));
      assert.deepEqual(await read(secondPath),good('Updated second note'));
      assert.deepEqual(await read(replyPath),{status:'YES',timestamp,comment:'Travel arranged'});
      const projection = 'bandManagerEvents/' + fixtureBand + '/' + fixtureEvent;
      const managerDb = env.authenticatedContext(uids.alice).database();
      const projectedNote = projection + '/ScheduleResponses/' + first + '/' + uids.bob + '/uncertainReason';
      // Observe the existing asynchronous event read-model trigger.
      for (let attempt=0; attempt<40; attempt++) {
        if (await read(projectedNote) === 'Content removed by moderation.') break;
        await new Promise(resolve => setTimeout(resolve,250));
      }
      assert.equal((await assertSucceeds(managerDb.ref(projectedNote).get())).val(),'Content removed by moderation.');
      await assertFails(authorDb.ref(projection).get());
    });

    it('filters legacy Notes on a substitute request before either feed is written', async () => {
      const requestId = 'legacy_ugc_' + tag;
      const payload = {
        requestGroupId:requestId,
        bandId:'freelance',
        slots:[{slotId:requestId,RequestType:'Substitute',VoicePart:'Drums',
          Date:'2099-12-10',Location:'Ljusdal',Notes:'legacy ' + banned,showOnMapView:false}],
      };
      await assert.rejects(clients.alice.call('publishSubRequestGroup',payload),callError('invalid-argument'));
      assert.equal(await read('SubRequests/' + requestId),null);
      assert.equal(await read('publicSubRequests/' + requestId),null);
      payload.slots[0].Notes = 'Bring drumsticks';
      await clients.alice.call('publishSubRequestGroup',payload);
      assert.equal(await read('SubRequests/' + requestId + '/Description'),'Bring drumsticks');
    });

    it('keeps new media private until approval and blocks ordinary review access', async () => {
      const bytes = Buffer.from([255,216,255,217]);
      const start = await send('alice','POST',{action:'begin'},{
        kind:'listingImage',fileName:'image.jpg',contentType:'image/jpeg',byteLength:bytes.length,
      });
      assert.equal(start.status,200,await start.clone().text());
      const {id} = await start.json();
      assert.equal((await send('alice','PUT',{action:'part',id,index:'0'},bytes)).status,200);
      assert.equal((await send('alice','POST',{action:'finish',id})).status,200);
      assert.equal((await send('bob','GET',{id})).status,403);
      assert.equal((await send(null,'GET',{id})).status,403);
      assert.equal((await send('bob','GET',{id,review:'true'})).status,403);
      const preview = await send('moderator','GET',{id,review:'true'});
      assert.equal(preview.status,200);
      assert.deepEqual(Buffer.from(await preview.arrayBuffer()),bytes);
      await safety('moderator','review',{reportId:'media_' + id,decision:'approve'});
      const published = await send('bob','GET',{id});
      assert.equal(published.status,200);
      assert.deepEqual(Buffer.from(await published.arrayBuffer()),bytes);
    });

    it('routes a reported recording to a moderator, previews privately and withdraws only the audio', async () => {
      const bytes = Buffer.from('synthetic media for an isolated test');
      const start = await send('alice','POST',{action:'begin'}, {
        kind:'mapTrack', fileName:'test.wav', contentType:'audio/wav', byteLength:bytes.length,
        trackTitle:'Test recording', trackInfo:'Test performers',
      });
      assert.equal(start.status, 200);
      const {id} = await start.json();
      assert.equal((await send('alice','PUT',{action:'part',id,index:'0'},bytes)).status,200);
      assert.equal((await send('alice','POST',{action:'finish',id})).status,200);
      await safety('moderator','review',{reportId:'media_' + id,decision:'approve'});
      const targetId = 'ac_' + tag;
      const pin = {source:'public_calendar', targetId, id};
      const calendar = {title:'Test concert', createdBy:uids.alice, status:'published',
        startDateTime:'2099-12-10T18:00:00Z', endDateTime:'2099-12-10T20:00:00Z',
        mapTrackId:id, latitude:59.36, longitude:18.001, locationPrecision:'city'};
      await ref('PublicEvents/' + targetId).set(calendar);
      const feed = 'publicMapEventFeed/event:public:' + targetId;
      for (let i=0; i<150 && (await read(feed))?.mapTrackId !== id; ++i) {
        await new Promise(resolve => setTimeout(resolve,200));
      }
      assert.equal((await send('bob','GET',pin)).status,200);
      const complaint = {kind:'map_audio', id, containerId:targetId, source:pin.source, reason:'copyright'};
      await safety('bob','report',complaint);
      await safety('bob','report',complaint);
      const row = (await safety('moderator','queue')).items.find(item => item.itemId === id);
      assert.equal(row.kind,'map_audio');
      const reportId = row.id;
      const routes = 'notificationRoutesV2/' + uids.moderator;
      let notices = [];
      for (let i=0; i<150 && !notices.length; ++i) {
        await new Promise(resolve => setTimeout(resolve,200));
        notices = Object.entries(await read(routes) || {}).filter(([, route]) => route.reportId === reportId);
      }
      assert.equal(notices.length,1);
      const notificationId = notices[0][0];
      const resolve = () => clients.moderator.call('resolveNotification',{notificationId});
      assert.equal((await resolve()).reportId,reportId);
      const preview = {id,review:'true',reportId};
      assert.equal((await send('outsider','GET',preview)).status,403);
      assert.deepEqual(Buffer.from(await (await send('moderator','GET',preview)).arrayBuffer()),bytes);
      await safety('moderator','review',{reportId,decision:'hide'});
      assert.equal((await send('bob','GET',pin)).status,403);
      assert.equal((await send('moderator','GET',preview)).status,403);
      assert.deepEqual(await read('PublicEvents/' + targetId),calendar);
      assert.equal((await read(feed)).mapTrackId,id);
      await assert.rejects(resolve(), callError('not-found'));
    });

    it('dismisses unrelated abuse reports and suspends the reported account without leaking identity', async () => {
      await report('bob','listing',listing);
      const {items} = await safety('moderator','queue');
      const item = items.find(row => row.itemId === listing);
      await safety('moderator','review',{reportId:item.id,decision:'dismiss'});
      assert.equal(await read('marketplaceListings/' + listing + '/title'),'Guitar available');
      await report('alice','profile',uids.outsider);
      const {items:after} = await safety('moderator','queue');
      await safety('moderator','review',{reportId:after.find(row => row.itemId === uids.outsider).id,decision:'suspend'});
      assert.equal((await app.auth().getUser(uids.outsider)).disabled,true);
      assert.equal(await read('moderationSuspensions/' + uids.outsider),true);
      await assertFails(env.authenticatedContext(uids.outsider).database().ref('marketplaceListings/blocked_' + tag)
        .set({title:'No bypass',userId:uids.outsider}));
    });
  });
}
