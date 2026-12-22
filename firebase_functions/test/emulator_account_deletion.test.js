'use strict';

const assert = require('node:assert/strict');
const {randomUUID} = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const admin = require('firebase-admin');
const {initializeTestEnvironment, assertFails} = require('@firebase/rules-unit-testing');
const {initializeApp, deleteApp} = require('firebase/app');
const {getAuth, connectAuthEmulator, signInWithCustomToken} = require('firebase/auth');
const {getFunctions, connectFunctionsEmulator, httpsCallable} = require('firebase/functions');
const {getDatabase, connectDatabaseEmulator, ref, get, set} = require('firebase/database');
const {handler:storageMedia} = require('../storage_media');
const {reconcilePublicCalendarEvent} = require('../event_projection');

const projectId = 'demo-musicians-test';
const bucketName = projectId + '.appspot.com';
const bytes = Buffer.from('synthetic media for account deletion');

for (const rules of ['database.rules.json', 'database.transitional.rules.json']) {
  describe('Account content deletion with ' + rules, function () {
    this.timeout(120000);
    const tag = rules.includes('transitional') ? 'transitional' : 'canonical';
    const owner = 'account_cleanup_' + tag;
    const viewer = 'account_cleanup_viewer_' + tag;
    const band = 'cleanup_band_' + tag;
    const listing = 'cleanup_listing_' + tag;
    const event = 'cleanup_event_' + tag;
    const request = 'cleanup_request_' + tag;
    let app, db, bucket, env, a, b;
    const clients = [];
    const read = async key => (await db.ref(key).get()).val();
    const publicRead = async (client, key) => (await get(ref(client.db, key))).val();

    async function client(uid) {
      await app.auth().createUser({uid});
      if (uid === viewer) await app.auth().setCustomUserClaims(uid,{ugcModerator:true});
      const sdk = initializeApp({projectId,apiKey:'emulator-only'},uid);
      clients.push(sdk);
      const auth = getAuth(sdk);
      connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
      const {user} = await signInWithCustomToken(auth,await app.auth().createCustomToken(uid));
      const functions = getFunctions(sdk,'europe-west1');
      connectFunctionsEmulator(functions,'127.0.0.1',5001);
      const database = getDatabase(sdk,'https://' + projectId + '.firebaseio.com');
      connectDatabaseEmulator(database,'127.0.0.1',9000);
      return {db:database, user, call:async (name,data = {}) =>
        (await httpsCallable(functions,name,{timeout:110000})(data)).data};
    }

    async function media(client, method, params, body) {
      const url = new URL('http://127.0.0.1:5001/' + projectId + '/europe-west1/storageMedia');
      url.search = new URLSearchParams(params);
      const headers = client ? {authorization:'Bearer ' + await client.user.getIdToken()} : {};
      if (body) headers['Content-Type'] = Buffer.isBuffer(body) ? 'application/octet-stream' : 'application/json';
      return fetch(url,{method,headers,body:body && (Buffer.isBuffer(body) ? body : JSON.stringify(body))});
    }

    async function upload(client, kind, {bandId, complete = true, approve = false} = {}) {
      const contentType = kind === 'profileAudio' ? 'audio/mpeg' : 'image/jpeg';
      const params = {kind,bandId,fileName:'synthetic.jpg',contentType,byteLength:bytes.length};
      const response = await media(client,'POST',{action:'begin'},params);
      assert.equal(response.status,200,await response.clone().text());
      const {id} = await response.json();
      assert.equal((await media(client,'PUT',{action:'part',id,index:'0'},bytes)).status,200);
      if (complete) assert.equal((await media(client,'POST',{action:'finish',id})).status,200);
      if (kind === 'band' && complete) {
        assert.equal((await media(client,'POST',{action:'register-band-file',id},{bandId,category:'test'})).status,200);
      }
      if (approve) await b.call('userSafety',{action:'review',reportId:'media_' + id,decision:'approve'});
      return id;
    }

    async function pauseUploadPart(client, id) {
      let start, release;
      const admitted = new Promise(resolve => { start = resolve; });
      const held = new Promise(resolve => { release = resolve; });
      const handle = storageMedia({
        database: () => db,
        auth: () => app.auth(),
        storage: () => ({bucket: () => ({
          file: key => ({
            save: async (...args) => {
              start();
              await held;
              return bucket.file(key).save(...args);
            },
          }),
        })}),
      });
      const token = await client.user.getIdToken();
      const response = {
        statusCode:200,
        set() {},
        status(code) { this.statusCode = code; return this; },
        json(data) { this.body = data; },
      };
      const finished = handle({
        method:'PUT', query:{action:'part',id,index:'0'}, rawBody:bytes,
        get: key => key === 'authorization' ? 'Bearer ' + token : undefined,
      },response);
      await Promise.race([admitted,finished.then(() => assert.fail('Upload did not reach Storage'))]);
      return {release,finished,response};
    }

    async function oldLink(object) {
      const token = randomUUID();
      await bucket.file(object).save(bytes,{resumable:false,metadata:{metadata:{firebaseStorageDownloadTokens:token}}});
      return 'http://127.0.0.1:9199/v0/b/' + bucketName + '/o/' + encodeURIComponent(object) + '?alt=media&token=' + token;
    }

    before(async () => {
      assert.equal(globalThis.__EMULATOR_ISOLATION_GUARD_ACTIVE__,true);
      assert.equal(process.env.GCLOUD_PROJECT,projectId);
      assert.equal(process.env.FIREBASE_STORAGE_EMULATOR_HOST,'127.0.0.1:9199');
      app = admin.initializeApp({projectId,storageBucket:bucketName,databaseURL:'http://127.0.0.1:9000?ns=' + projectId},owner);
      db = app.database();
      bucket = app.storage().bucket();
      const root = path.join(__dirname,'../..');
      env = await initializeTestEnvironment({projectId,
        database:{host:'127.0.0.1',port:9000,rules:fs.readFileSync(path.join(root,rules),'utf8')},
        storage:{host:'127.0.0.1',port:9199,rules:fs.readFileSync(path.join(root,'storage.rules'),'utf8')},
      });
      a = await client(owner);
      b = await client(viewer);
    });
    after(async () => {
      await Promise.all(clients.map(deleteApp));
      await env?.cleanup();
      await app?.delete();
    });

    it('retries after an admitted write and removes owned app content and both generations of media', async () => {
      await assert.rejects(b.call('deleteUserAccount',{userId:owner}),error=>error.code==='functions/permission-denied');

      const approvedPhoto = await upload(a,'profilePicture',{approve:true});
      const approvedAudio = await upload(a,'profileAudio',{approve:true});
      const pendingCover = await upload(a,'eventImage');
      const partialImage = await upload(a,'listingImage',{complete:false});
      const racingImage = await upload(a,'listingImage',{complete:false});
      const otherAudio = await upload(b,'profileAudio',{approve:true});
      await db.ref('Bands/' + band).set({Name:'Shared band',Members_band:{
        [viewer]:{Role:'Admin',Status:'active'},[owner]:{Role:'Leader',Status:'active'},
      },Events:{shared:{title:'Shared event',createdBy:owner,startDateTime:'2099-12-10T18:00:00Z'}}});
      await db.ref('userBandMembershipIndex/' + owner + '/' + band).set(true);
      const pendingBandFile = await upload(a,'band',{bandId:band});
      const sharedFile = await upload(a,'band',{bandId:band,approve:true});
      const photoUrl = 'http://127.0.0.1:5001/' + projectId + '/europe-west1/storageMedia?id=' + approvedPhoto;
      const coverUrl = 'http://127.0.0.1:5001/' + projectId + '/europe-west1/storageMedia?id=' + pendingCover;

      const ownedLegacy = [
        'publicMedia/profilePictures/' + owner + '/old.jpg',
        'publicMedia/profileAudio/' + owner + '/draft.mp3',
        'publicMedia/marketplaceImages/' + owner + '/' + listing + '/image.jpg',
        'publicMedia/publicEventImages/' + owner + '/' + event + '/cover.jpg',
        'profilePictures/profile_' + owner + '_123.jpg',
        'profileAudio/' + owner + '/snippet_123.mp3',
        'marketplaceImages/' + listing + '/image_0_123.jpg',
        'publicEventImages/' + event + '/cover_123.jpg',
      ];
      const links = await Promise.all(ownedLegacy.map(oldLink));
      const unknownLink = await oldLink('profilePictures/unclassified_' + tag + '.jpg');
      const otherLink = await oldLink('publicMedia/profilePictures/' + viewer + '/keep.jpg');

      await set(ref(a.db,'users/' + owner + '/info/DisplayName'),'Delete this musician');
      await set(ref(a.db,'users/' + owner + '/info/ProfilePictureUrl'),photoUrl);
      await set(ref(a.db,'marketplaceListings/' + listing),{title:'Delete this listing',userId:owner});
      const publicEvent = {title:'Delete this concert',createdBy:owner,eventType:'Concert',status:'published',
        startDateTime:'2099-12-10T18:00:00Z',endDateTime:'2099-12-10T20:00:00Z',
        latitude:59.3,longitude:18.1,imageUrl:coverUrl};
      await set(ref(a.db,'PublicEvents/' + event),publicEvent);
      await set(ref(a.db,'users/' + owner + '/PublicEvents/' + event),publicEvent);
      await set(ref(b.db,'marketplaceListings/keep_' + listing),{title:'Keep this listing',userId:viewer});
      await set(ref(b.db,'PublicEvents/keep_' + event),{...publicEvent,createdBy:viewer,imageUrl:null});
      await db.ref().update({
        ['marketplaceListings/legacy_' + listing]:{UserId:owner,title:'Legacy listing'},
        ['marketplaceListings/conflict_' + listing]:{userId:viewer,UserId:owner,title:'Ownership conflict'},
        ['SubRequests/' + request]:{CreatorUserId:owner,BandId:'freelance',Status:'published',TargetUserIds:[viewer]},
        ['publicSubRequests/' + request]:{Title:'Delete this request'},
        ['publicMapPinFeed/' + request]:{Title:'Delete this pin'},
        ['subRequestAudience/' + request + '/' + viewer]:true,
        ['userSubRequestFeed/' + viewer + '/' + request]:{Title:'Delete this recipient copy'},
        ['conversations/keep_' + tag + '/participants']:{[owner]:true,[viewer]:true},
        ['conversations/keep_' + tag + '/agreement']:{id:'shared'},
        ['conversations/keep_' + tag + '/messages/m']: {text:'Existing message',senderId:owner},
        ['moderationReports/keep_' + tag]:{type:'report',kind:'profile',ownerId:owner,status:'pending',evidence:{name:'Restricted evidence'}},
      });
      await require('../catalogue_projections').reconcile(db,'user',owner);
      await reconcilePublicCalendarEvent(db,event);
      for (const key of ['publicUserProfiles/' + owner,'marketplaceListings/' + listing,
        'PublicEvents/' + event,'publicMapEventFeed/event:public:' + event,'publicSubRequests/' + request,
        'publicMapPinFeed/' + request,'userSubRequestFeed/' + viewer + '/' + request]) {
        assert.ok(await publicRead(b,key),key);
      }
      for (const link of links) assert.equal((await fetch(link)).status,200);
      assert.equal((await media(null,'GET',{id:approvedPhoto})).status,200);
      assert.equal((await media(b,'GET',{id:pendingCover,review:'true'})).status,200);
      assert.equal((await media(b,'GET',{id:sharedFile})).status,200);

      const membershipPath = 'Bands/' + band + '/Members_band';
      const memberships = await read(membershipPath);
      const profile = await read('users/' + owner);
      const inFlight = await pauseUploadPart(a,racingImage);
      try {
        await assert.rejects(a.call('deleteUserAccount'),error=>error.code==='functions/failed-precondition' &&
          error.details?.reason==='account-content-busy');
        assert.equal((await app.auth().getUser(owner)).uid,owner);
        assert.deepEqual(await read(membershipPath),memberships);
        assert.deepEqual(await read('users/' + owner),profile);
        assert.equal(await read('userBandMembershipIndex/' + owner + '/' + band),true);
        assert.equal((await read('accountContentState/' + owner)).deleting,undefined);
        assert.ok(await publicRead(b,'marketplaceListings/' + listing));
        assert.ok(await publicRead(b,'PublicEvents/' + event));
        assert.ok(await read('moderationReports/media_' + pendingCover));
        await assertFails(env.authenticatedContext(owner).database().ref('accountContentState/' + owner).remove());
      } finally {
        inFlight.release();
        await inFlight.finished;
      }
      assert.equal(inFlight.response.statusCode,200);
      assert.deepEqual(inFlight.response.body,{success:true});
      assert.equal((await media(a,'POST',{action:'finish',id:racingImage})).status,200);

      assert.deepEqual(await a.call('deleteUserAccount'),{success:true});
      await assert.rejects(app.auth().getUser(owner),error=>error.code==='auth/user-not-found');
      assert.equal((await app.auth().getUser(viewer)).uid,viewer);

      for (const key of ['publicUserProfiles/' + owner,'marketplaceListings/' + listing,
        'marketplaceListings/legacy_' + listing,'PublicEvents/' + event,'publicMapEventFeed/event:public:' + event,
        'publicSubRequests/' + request,'publicMapPinFeed/' + request,'userSubRequestFeed/' + viewer + '/' + request]) {
        assert.equal(await publicRead(b,key),null,key);
      }
      assert.equal(await read('users/' + owner),null);
      assert.equal(await read('mapEventProjectionIndex/public:' + event),null);
      // A late public-event reconciliation reads the canonical source.
      await reconcilePublicCalendarEvent(db,event);
      assert.equal(await publicRead(b,'publicMapEventFeed/event:public:' + event),null);

      for (const [index, link] of links.entries()) {
        const object = ownedLegacy[index];
        assert.equal((await bucket.file(object).exists())[0],false,object);
        const {status} = await fetch(link);
        assert.ok(status === 403 || status === 404,object + ' still serves its old link');
      }
      assert.equal((await fetch(otherLink)).status,200);
      assert.equal((await fetch(unknownLink)).status,200);
      for (const id of [approvedPhoto,approvedAudio,pendingCover,partialImage,racingImage,pendingBandFile]) {
        assert.equal((await media(b,'GET',{id,review:'true'})).status,403);
        assert.equal(await read('storageMediaObjects/' + id),null);
        assert.equal(await read('storageUploadSessions/' + id),null);
        assert.equal((await bucket.getFiles({prefix:'privateMedia/' + id + '/'}))[0].length,0);
        assert.equal((await bucket.getFiles({prefix:'privateMediaParts/' + id + '/'}))[0].length,0);
      }
      assert.equal((await media(null,'GET',{id:approvedPhoto})).status,403);
      for (const id of [pendingCover,pendingBandFile]) assert.equal(await read('moderationReports/media_' + id),null);
      assert.equal(await read('moderationReports/media_' + approvedPhoto + '/status'),'approve');
      assert.equal(await read(membershipPath + '/' + owner),null);
      assert.equal(await read(membershipPath + '/' + viewer + '/Role'),'Leader');

      for (const key of ['marketplaceListings/keep_' + listing,'PublicEvents/keep_' + event,
        'marketplaceListings/conflict_' + listing,'Bands/' + band + '/Events/shared',
        'conversations/keep_' + tag + '/agreement',
        'files/' + band + '/' + sharedFile,'moderationReports/keep_' + tag]) assert.ok(await read(key),key);
      assert.equal((await media(b,'GET',{id:sharedFile})).status,200);
      assert.equal((await media(b,'GET',{id:otherAudio})).status,200);
      assert.equal(await read('conversations/keep_' + tag + '/messages/m'),null);
      const oldSession = env.authenticatedContext(owner).database();
      await assertFails(oldSession.ref('users/' + owner + '/info/DisplayName').set('Stale login'));
      await assertFails(oldSession.ref('PublicEvents/late_' + event).set(publicEvent));
    });

    it('cleans shared and unindexed history, quoted copies, News and notes without erasing others',async () => {
      const uid = owner + '_shared';
      const sender = await client(uid);
      const group = 'group_' + tag, room = band + '_room_event_1', session = 'session_' + tag;
      const chatPath = 'eventRoomChats/' + band + '/shared/' + room;
      const section = 'section_' + tag;
      const sectionBand = 'section_band_' + tag;
      const members = {[uid]:true,[viewer]:true};
      const messages = {
        mine:{SenderId:uid,Text:'Deleted quote',SenderName:'Former member'},
        reply:{senderId:viewer,text:'Keep reply',replyToText:'Deleted quote',replyToSenderName:'Former member'},
        conflict:{SenderId:viewer,senderId:uid,Text:'Uncertain owner'},
      };
      const stored = {
        ['Bands/' + sectionBand + '/Members_band/' + viewer]:{Role:'Member',Status:'active'},
        ['conversations/' + section]:{conversationType:'band_section',bandId:sectionBand,
          participants:members,participantCount:2,admins:{[uid]:true},messages},
        ['conversations/' + group]:{conversationType:'messages_group',participants:members,
          groupName:'Music',participantCount:2,messages},
        ['conversations/' + session]:{conversationType:'session_chat',participants:members,Participants:[uid],messages},
        ['userConversations/' + viewer + '/' + group]:{participantCount:2,lastMessageSenderId:uid,
          lastMessageText:'Deleted quote',lastMessageSenderName:'Former member',hasUnread:true},
        [chatPath]:{messages, access:{[uid]:'original', [viewer]:'original'}},
        ['bandconversations/' + room + '/messages']:messages,
        ['bandconversations/' + band + '/messages']:messages,
        ['Bands/' + band + '/GigsNews']:{mine:{authorId:uid,content:'My news'},other:{authorId:viewer,content:'Keep news'}},
        ['Bands/' + band + '/Events/shared/Responses']:{
          [uid]:{status:'UNCERTAIN',uncertainReason:'Private'},[viewer]:{status:'YES',comment:'Keep me'}},
        ['Bands/' + band + '/Events/shared/ScheduleResponses/p/' + uid]:{status:'NO',comment:'Delete me'},
        ['Collabs/Applications/' + session + '/' + uid]:{Status:'pending'},
        ['Collabs/SessionResponses/' + session + '/' + uid]:{comment:'Private'},
        ['userNotifications/' + uid + '/old']:{text:'Legacy'},
        ['userBlocks/' + uid + '/' + viewer]:true,
      };
      for (let i=0; i<14; i++) stored['conversations/legacy_' + tag + '_' + i] = {
        conversationType:'band_section',participants:{[viewer]:true},messages};
      await db.ref().update(stored);
      await sender.call('sendBandSectionMessage',{conversationId:group,text:'My latest post'});
      await sender.call('deleteUserAccount');
      const peer = env.authenticatedContext(viewer).database();
      const thread = (await peer.ref('conversations/' + group).once('value')).val();
      assert.deepEqual(thread.participants,{[viewer]:true});
      assert.equal(thread.participantCount,1);
      const handoff = await read('conversations/' + section);
      assert.deepEqual(handoff.participants,{[viewer]:true});
      assert.deepEqual(handoff.admins,{[viewer]:true});
      assert.equal(await read('Bands/' + sectionBand + '/Members_band/' + viewer + '/Role'),'Member');
      const old = env.authenticatedContext(uid).database();
      await assertFails(old.ref('Collabs/Studios/recreate_' + tag).set({
        CreatorId:uid,Name:'Studio',Description:'Private',Location:'Stockholm'}));
      await assertFails(old.ref('Collabs/Sessions/recreate_' + tag).set({
        CreatorId:uid,Title:'Jam',Description:'Private',SessionType:'Jam',Status:'Open'}));
      await assertFails(old.ref('userMapEventFeed/' + uid).once('value'));
      const inbox = await read('userConversations/' + viewer + '/' + group);
      assert.equal(inbox.lastMessageSenderName,undefined);
      assert.equal(inbox.lastMessageText,undefined);
      assert.equal(inbox.participantCount,1);
      assert.deepEqual(await read(chatPath + '/access'), {[viewer]:'original'});
      for (const path of [chatPath,'bandconversations/' + room,'bandconversations/' + band,
        'conversations/' + session,'conversations/' + group,'conversations/legacy_' + tag + '_9']) {
        const after = await read(path + '/messages');
        assert.equal(after.mine,undefined);
        assert.equal(after.conflict.Text,'Uncertain owner');
        assert.deepEqual(after.reply,{senderId:viewer,text:'Keep reply'});
        assert.ok(!JSON.stringify(after).includes('My latest post'));
      }
      const kept = await read('Bands/' + band);
      assert.deepEqual(Object.keys(kept.GigsNews),['other']);
      assert.deepEqual(kept.Events.shared.Responses[uid],{status:'UNCERTAIN'});
      assert.equal(kept.Events.shared.Responses[viewer].comment,'Keep me');
      assert.deepEqual(kept.Events.shared.ScheduleResponses.p[uid],{status:'NO'});
      for (const key of ['userNotifications/' + uid,'userBlocks/' + uid,'Collabs/SessionResponses/' + session + '/' + uid,
        'Collabs/Applications/' + session + '/' + uid]) assert.equal(await read(key),null);
      await b.call('sendBandSectionMessage',{conversationId:group,text:'Later'});
      assert.equal(await read('userConversations/' + uid),null);
      await assert.rejects(sender.call('sendBandSectionMessage',{conversationId:group,text:'Late write'}));
      await assert.rejects(sender.call('sendDirectMessage',{conversationId:session,text:'Late write'}));
    });

    it('continues a reserved deletion after a band departure completed before interruption', async () => {
      const uid = owner + '_retry';
      const subject = await client(uid);
      const first = 'retry_band_a_' + tag;
      const second = 'retry_band_b_' + tag;
      const initialLeader = {Role:'Leader',Status:'active'};
      await db.ref().update({
        ['users/' + uid + '/info']:{DisplayName:'Retry this account'},
        ['Bands/' + first]:{Name:'Survives deletion',Members_band:{
          [uid]:initialLeader,[viewer]:{Role:'Admin',Status:'active'},
        }},
        ['Bands/' + second]:{Name:'Needs a successor',Members_band:{
          [uid]:initialLeader,[viewer]:{Role:'Member',Status:'inactive'},
        }},
        ['userBandMembershipIndex/' + uid]:{[first]:true,[second]:true},
      });
      await assert.rejects(subject.call('deleteUserAccount'),error=>error.code==='functions/failed-precondition' &&
        /successor/.test(error.message));
      assert.equal((await app.auth().getUser(uid)).uid,uid);
      const reservation = await read('accountContentState/' + uid + '/deleting');
      assert.ok(reservation);
      assert.equal(await read('Bands/' + first + '/Members_band/' + uid),null);
      assert.equal(await read('Bands/' + first + '/Members_band/' + viewer + '/Role'),'Leader');
      const receipts = await read('Bands/' + first + '/_membershipOperations');
      assert.equal(Object.keys(receipts).length,1);
      assert.equal(await read('Bands/' + second + '/Members_band/' + uid + '/Role'),'Leader');
      await assert.rejects(subject.call('commitUserCity',{clear:true}),error=>error.code==='functions/failed-precondition');

      // Correct the second band's roster in the synthetic fixture and retry.
      await db.ref('Bands/' + second + '/Members_band/' + viewer).remove();
      assert.deepEqual(await subject.call('deleteUserAccount'),{success:true});
      assert.equal(await read('accountContentState/' + uid + '/deleting'),reservation);
      assert.deepEqual(await read('Bands/' + first + '/_membershipOperations'),receipts);
      assert.equal(await read('Bands/' + first + '/Members_band/' + viewer + '/Role'),'Leader');
      assert.equal(await read('Bands/' + second),null);
      await assert.rejects(app.auth().getUser(uid),error=>error.code==='auth/user-not-found');
    });

    it('removes only the deleted account messages in direct and agreement chats', async () => {
      const recipient = owner + '_contact';
      const other = await client(recipient);
      const newcomer = await client(owner + '_newcomer');
      const opened = await b.call('getOrCreateDirectConversation',{otherUserId:recipient});
      const direct = 'conversations/' + opened.conversationId;
      await b.call('sendDirectMessage',{conversationId:opened.conversationId,text:'Peer direct message'});
      await other.call('sendDirectMessage',{conversationId:opened.conversationId,text:'Saved direct message'});

      const agreementId = 'retained_agreement_' + tag;
      const agreement = 'conversations/' + agreementId;
      await db.ref(agreement).set({
        conversationType:'agreement', participants:{[viewer]:true,[recipient]:true},
        agreement:{id:agreementId,choirLeaderId:recipient,vocalistId:viewer,description:'Saved terms'},
      });
      await other.call('sendDirectMessage',{conversationId:agreementId,text:'Saved agreement message'});
      await b.call('sendDirectMessage',{conversationId:agreementId,text:'Peer agreement message'});
      await db.ref('userConversations/' + viewer + '/' + agreementId + '/otherUserName').set('Former name');
      assert.deepEqual(await other.call('deleteUserAccount'),{success:true});
      await assert.rejects(app.auth().getUser(recipient),error=>error.code==='auth/user-not-found');

      const viewerDb = env.authenticatedContext(viewer).database();
      const viewerRead = async key => (await viewerDb.ref(key).get()).val();
      const before = await Promise.all([viewerRead(direct),viewerRead(agreement)]);
      assert.deepEqual(Object.values(before[0].messages).map(m => m.text),['Peer direct message']);
      assert.deepEqual(Object.values(before[1].messages).map(m => m.text),['Peer agreement message']);
      const inbox = await read('userConversations/' + viewer);
      assert.equal(inbox[opened.conversationId].lastMessageText,undefined);
      assert.equal(inbox[opened.conversationId].hasUnread,false);
      assert.equal(inbox[agreementId].lastMessageText,'Peer agreement message');
      assert.equal(inbox[agreementId].otherUserName,'Deleted user');
      const stale = env.authenticatedContext(recipient).database();
      await assertFails(stale.ref(direct).once('value'));
      await assertFails(stale.ref(agreement).once('value'));
      await assert.rejects(other.call('markDirectConversationRead',{conversationId:agreementId}));
      assert.equal(before[1].agreement.description,'Saved terms');
      const pairKeys = await read('directConversationKeys');
      const closed = error=>error.code==='functions/failed-precondition';
      await assert.rejects(b.call('getOrCreateDirectConversation',{otherUserId:recipient}),closed);
      await assert.rejects(newcomer.call('getOrCreateDirectConversation',{otherUserId:recipient}),closed);
      for (const conversationId of [opened.conversationId,agreementId]) {
        await assert.rejects(b.call('sendDirectMessage',{conversationId,text:'Blocked message'}),closed);
      }
      assert.deepEqual(await read('directConversationKeys'),pairKeys);
      assert.deepEqual(await Promise.all([viewerRead(direct),viewerRead(agreement)]),before);
      for (const root of ['userConversations','userNotifications','notificationFeedV2',
        'notificationRoutesV2','notificationFeedSignals']) {
        assert.equal(await read(root + '/' + recipient),null,root);
      }

      // An account deleted before the deletion marker existed is also unavailable.
      const legacyUid = owner + '_legacy_contact';
      await client(legacyUid);
      const legacyThread = (await b.call('getOrCreateDirectConversation',{otherUserId:legacyUid})).conversationId;
      await app.auth().deleteUser(legacyUid);
      assert.equal(await read('accountContentState/' + legacyUid),null);
      await db.ref('userConversations/' + legacyUid).remove();
      const missing = error=>error.code==='functions/permission-denied';
      await assert.rejects(newcomer.call('getOrCreateDirectConversation',{otherUserId:legacyUid}),missing);
      await assert.rejects(b.call('sendDirectMessage',{conversationId:legacyThread,text:'Blocked legacy message'}),missing);
      assert.equal(await read('userConversations/' + legacyUid),null);
      assert.equal(await read('notificationFeedV2/' + legacyUid),null);
    });
  });
}
