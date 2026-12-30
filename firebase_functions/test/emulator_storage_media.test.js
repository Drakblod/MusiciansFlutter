'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const admin = require('firebase-admin');
const {initializeTestEnvironment, assertFails} = require('@firebase/rules-unit-testing');
const {initializeApp, deleteApp} = require('firebase/app');
const {getAuth, connectAuthEmulator, signInWithCustomToken} = require('firebase/auth');
const {ref, uploadBytes, getBytes, deleteObject} = require('firebase/storage');
const media = require('../storage_media');

describe('Production region preflight',()=>{
  const {databaseRegion} = require('../deployment_region');
  for(const env of [{},{FUNCTIONS_EMULATOR:'true'},
    {GCLOUD_PROJECT:'real-project',FUNCTIONS_EMULATOR:'true',FIREBASE_EMULATOR_HUB:'127.0.0.1:4400'},
    {GCLOUD_PROJECT:'real-project',FIREBASE_DATABASE_EMULATOR_HOST:'127.0.0.1:9000'}]) {
    it(`keeps europe-west1 for production/ambient flags ${JSON.stringify(env)}`,()=>
      assert.equal(databaseRegion(env),'europe-west1'));
  }
  it('uses emulator compatibility only for an explicit demo project and active hub',()=>{
    assert.equal(databaseRegion({GCLOUD_PROJECT:'demo-musicians-test',FUNCTIONS_EMULATOR:'true',FIREBASE_EMULATOR_HUB:'127.0.0.1:4400'}),'us-central1');
    const source=fs.readFileSync(path.join(__dirname,'../index.js'),'utf8');
    // The existing scheduled job keeps its own region and runtime independently of RTDB.
    assert.match(source,/exports\.checkEventReminders = functions\.region\('us-central1'\)\s*\.runWith\(\{ preserveExternalChanges: true \}\)\.pubsub\s*\.schedule\('every 1 hours'\)/);
    const mediaOptions = source.match(/exports\.storageMedia\s*=\s*onRequest\(\{([^}]*)\}/)?.[1];
    assert.ok(mediaOptions, 'Missing storageMedia runtime options');
    assert.match(mediaOptions, /\bregion:\s*'europe-west1'/);
    assert.match(mediaOptions, /\bcors:\s*true\b/);
    assert.match(mediaOptions, /\btimeoutSeconds:\s*540\b/);
    assert.match(mediaOptions, /\bingressSettings:\s*'ALLOW_ALL'/);
    assert.match(mediaOptions, /\bserviceAccount:\s*'674065132924-compute@developer\.gserviceaccount\.com'/);
  });
});

for (const rules of ['database.rules.json', 'database.transitional.rules.json']) {
  describe(`Storage privacy ${rules}`, function() {
    this.timeout(120000);
    const projectId = 'demo-musicians-test';
    const tag = rules.includes('transitional') ? 't' : 'f';
    const bandId = `media_band_${tag}`;
    const uids = ['owner','member','admin','outsider'].map(role => `media_${tag}_${role}`);
    const tokens = {}, apps = [];
    let app, db, env, object;
    const bytes = Buffer.from('private score');
    async function request(uid, method, query, body, range) {
      const url = new URL(`http://127.0.0.1:5001/${projectId}/europe-west1/storageMedia`);
      for (const [k,v] of Object.entries(query)) url.searchParams.set(k,v);
      const headers = uid ? {Authorization:`Bearer ${tokens[uid]}`} : {};
      if(range)headers.Range=range;
      if (body) headers['Content-Type'] = Buffer.isBuffer(body) ? 'application/octet-stream' : 'application/json';
      return fetch(url, {method, headers, body:body ? Buffer.isBuffer(body) ? body : JSON.stringify(body) : undefined});
    }
    async function upload(kind='band', owner=uids[0], selectedBand=bandId) {
      let response = await request(owner,'POST',{action:'begin'}, {
        kind, bandId:selectedBand, fileName:'score.pdf', contentType:'application/pdf',byteLength:bytes.length});
      assert.equal(response.status,200,await response.clone().text());
      const {id,chunkBytes} = await response.json();
      assert.equal(chunkBytes,media.CHUNK_BYTES);
      response=await request(owner,'PUT',{action:'part',id,index:'0'},bytes);
      assert.equal(response.status,200);
      response=await request(owner,'POST',{action:'finish',id});
      assert.equal(response.status,200,await response.clone().text());
      return id;
    }
    before(async()=>{
      assert.equal(process.env.FIREBASE_STORAGE_EMULATOR_HOST,'127.0.0.1:9199');
      app=admin.initializeApp({projectId,databaseURL:`http://127.0.0.1:9000?ns=${projectId}`},`media_${tag}`);
      db=app.database();
      env=await initializeTestEnvironment({projectId,
        database:{host:'127.0.0.1',port:9000,rules:fs.readFileSync(path.join(__dirname,'../..',rules),'utf8')},
        storage:{host:'127.0.0.1',port:9199,rules:fs.readFileSync(path.join(__dirname,'../../storage.rules'),'utf8')}});
      for(const uid of uids) {
        await app.auth().createUser({uid});
        const client=initializeApp({projectId,apiKey:'emulator-only'},uid);apps.push(client);
        const auth=getAuth(client);connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
        const user=await signInWithCustomToken(auth,await app.auth().createCustomToken(uid));
        tokens[uid]=await user.user.getIdToken();
      }
      await db.ref(`Bands/${bandId}`).set({Name:'Private file band',Members_band:{
        [uids[0]]:{Role:'Leader',Status:'active'},[uids[1]]:{Role:'Member',Status:'active'},
        [uids[2]]:{Role:'Admin',Status:'active'}}});
    });
    after(async()=>{for(const client of apps)await deleteApp(client);await env.cleanup();await app.delete();});

    for(const kind of ['profilePictures','profileAudio','marketplaceImages','publicEventImages']) {
      it(`${kind}: legacy objects remain readable and client writes are denied`,async()=>{
        const p=`publicMedia/${kind}/${uids[0]}/file`;
        const owner=ref(env.authenticatedContext(uids[0]).storage(),p);
        const other=ref(env.authenticatedContext(uids[3]).storage(),p);
        await env.withSecurityRulesDisabled(async context => {
          await uploadBytes(ref(context.storage(),p),bytes);
        });
        await assertFails(uploadBytes(owner,bytes));
        assert.deepEqual(Buffer.from(await getBytes(ref(env.unauthenticatedContext().storage(),p))),bytes);
        await assertFails(uploadBytes(other,bytes));await assertFails(deleteObject(other));
        await assertFails(deleteObject(owner));
      });
    }
    it('private/unknown Storage paths cannot be written or read directly by any client',async()=>{
      for(const prefix of ['bandFiles','profileAudio','privateMedia','privateMediaParts','unknown']) {
        const file=ref(env.authenticatedContext(uids[0]).storage(),`${prefix}/${uids[0]}/file`);
        await assertFails(uploadBytes(file,bytes));await assertFails(getBytes(file));
      }
    });
    it('uploads and registers private files without public tokens, and retries are idempotent',async()=>{
      object=await upload();
      for(let i=0;i<2;i++) {
        assert.equal((await request(uids[0],'POST',{action:'finish',id:object})).status,200);
        assert.equal((await request(uids[0],'POST',{action:'register-band-file',id:object}, {bandId,category:'scores'})).status,200);
      }
      assert.equal((await request(uids[1],'GET',{id:object})).status,403);
      assert.equal((await db.ref(`files/${bandId}`).get()).exists(),false);
      await media.reviewMedia(db,{itemId:object,ownerId:uids[0],kind:'band'},true);
      const files=(await db.ref(`files/${bandId}`).get()).val();
      assert.deepEqual(Object.keys(files),[object]);assert.equal(files[object].FileUrl,`secure-media:${object}`);
      const response=await request(uids[1],'GET',{id:object});assert.equal(response.status,200);
      assert.equal(response.headers.get('cache-control'),'private, no-store');
      assert.deepEqual(Buffer.from(await response.arrayBuffer()),bytes);
      const partial=await request(uids[1],'GET',{id:object},null,'bytes=2-5');
      assert.equal(partial.status,206);assert.equal(partial.headers.get('content-range'),`bytes 2-5/${bytes.length}`);
      assert.deepEqual(Buffer.from(await partial.arrayBuffer()),bytes.subarray(2,6));
      assert.equal((await request(uids[1],'GET',{id:object},null,'bytes=999-')).status,416);
    });
    it('anonymous, unrelated and removed members cannot read, forge metadata or upload',async()=>{
      for(const uid of [null,uids[3]]) assert.equal((await request(uid,'GET',{id:object})).status,403);
      await db.ref(`Bands/${bandId}/Members_band/${uids[1]}/Status`).set('removed');
      assert.equal((await request(uids[1],'GET',{id:object})).status,403);
      for(const p of [`files/${bandId}/${object}`,`storageMediaObjects/${object}`,`storageUploadSessions/${object}`])
        await assertFails(env.authenticatedContext(uids[0]).database().ref(p).set({ownerId:uids[0]}));
      await db.ref(`Bands/${bandId}/Members_band/${uids[1]}/Status`).set('active');
    });
    it('only uploader or current exact-band manager may delete a band object',async()=>{
      assert.equal((await request(uids[1],'DELETE',{id:object})).status,403);
      await db.ref(`Bands/${bandId}/Members_band/${uids[2]}/Status`).set('inactive');
      assert.equal((await request(uids[2],'DELETE',{id:object})).status,403);
      await db.ref(`Bands/${bandId}/Members_band/${uids[2]}/Status`).set('active');
      assert.equal((await request(uids[2],'DELETE',{id:object})).status,200);
      assert.equal((await request(uids[0],'GET',{id:object})).status,403);
    });
    it('only signed-in users can check for map audio support', async () => {
      const query = {action:'capabilities'};
      assert.equal((await request(null, 'GET', query)).status,403);
      const result = await request(uids[1], 'GET', query);
      assert.equal(result.status,200);
      assert.deepEqual(await result.json(), {mapTrack:true});
    });

    // A short mono PCM track exercises real upload, review and byte-range reads.
    const wave = Buffer.alloc(844, 128);
    wave.write('RIFF'); wave.writeUInt32LE(wave.length - 8, 4); wave.write('WAVEfmt ', 8);
    wave.writeUInt32LE(16, 16); wave.writeUInt16LE(1, 20); wave.writeUInt16LE(1, 22);
    wave.writeUInt32LE(8000, 24); wave.writeUInt32LE(8000, 28);
    wave.writeUInt16LE(1, 32); wave.writeUInt16LE(8, 34); wave.write('data', 36);
    wave.writeUInt32LE(wave.length - 44, 40);
    async function track(band) {
      const start = await request(uids[0], 'POST', {action:'begin'}, {
        kind:'mapTrack', bandId:band, fileName:'demo.wav', contentType:'audio/wav',
        trackTitle:'Solna demo', trackInfo:'Live', byteLength:wave.length,
      });
      assert.equal(start.status, 200);
      const {id} = await start.json();
      assert.equal((await request(uids[0],'PUT',{action:'part',id,index:'0'},wave)).status,200);
      assert.equal((await request(uids[0],'POST',{action:'finish',id})).status,200);
      const report = (await db.ref('moderationReports/media_' + id).get()).val();
      assert.equal(report.evidence.trackTitle,'Solna demo');
      return {id, report};
    }

    it('Calendar audio requires a matching published event, moderation and an active pin', async () => {
      const {id, report} = await track(null);
      const targetId = 'calendar_track_' + tag;
      const query = {id, source:'public_calendar', targetId};
      const event = {createdBy:uids[0], status:'published', title:'Music', address:'Torget 7, Solna',
        latitude:59.36, longitude:18.001, mapTrackId:id, locationPrecision:'city',
        startDateTime:new Date(Date.now()+86400000).toISOString(),
        endDateTime:new Date(Date.now()+90000000).toISOString()};
      const path = 'PublicEvents/' + targetId;
      const owner = env.authenticatedContext(uids[0]).database().ref(path);
      await assertFails(env.authenticatedContext(uids[3]).database().ref(path + '_copy')
        .set({...event,createdBy:uids[3]}));
      await owner.set(event);
      const feed = db.ref('publicMapEventFeed/event:public:' + targetId);
      for (let i=0; i<150 && !(await feed.get()).exists(); ++i) await new Promise(r=>setTimeout(r,200));
      assert.equal((await feed.get()).val()?.mapTrackId,id);
      assert.equal((await request(uids[1],'GET',query)).status,403);
      const info = {...query, action:'metadata', includeReviewStatus:'true'};
      assert.deepEqual(await (await request(uids[0],'GET',info)).json(), {reviewStatus:'pending'});
      assert.equal((await request(uids[1],'GET',info)).status,403);
      assert.equal((await request(uids[0],'GET',query,null,'bytes=0-43')).status,403);
      assert.equal((await request(uids[0],'GET',{...info,targetId:targetId+'_other'})).status,403);
      assert.equal((await request(uids[0],'GET',{...query,action:'metadata'})).status,403);
      await media.reviewMedia(db,report,true);
      assert.equal((await (await request(uids[0],'GET',info)).json()).reviewStatus,'approved');
      assert.equal((await request(null,'GET',query)).status,403);
      assert.equal((await request(uids[1],'GET',{id})).status,403);
      const result = await request(uids[1],'GET',query);
      assert.equal(result.status,200);
      assert.deepEqual(Buffer.from(await result.arrayBuffer()),wave);
      const metadata = await request(uids[1],'GET',{...query,action:'metadata'});
      assert.equal((await metadata.json()).trackTitle,'Solna demo');
      await owner.update({mapTrackId:null});
      assert.equal((await request(uids[1],'GET',query)).status,403);
      const rejected = await track(null);
      await owner.update({mapTrackId:rejected.id});
      for (let i=0; i<150 && (await feed.get()).val()?.mapTrackId !== rejected.id; ++i) {
        await new Promise(r=>setTimeout(r,200));
      }
      await media.reviewMedia(db,rejected.report,false);
      const rejectedInfo = {...info,id:rejected.id};
      assert.deepEqual(await (await request(uids[0],'GET',rejectedInfo)).json(), {reviewStatus:'rejected'});
      assert.equal((await request(uids[1],'GET',rejectedInfo)).status,403);
      assert.equal((await request(uids[0],'GET',{...query,id:rejected.id})).status,403);
      assert.equal((await request(uids[1],'GET',{...query,id:rejected.id})).status,403);
      await owner.remove();
    });

    it('Substitute audio follows the exact publication and Favorites-only audience', async () => {
      const permission = db.ref(`Bands/${bandId}/MapViewPermission`);
      const blocked = await request(uids[0], 'POST', {action:'begin'}, {
        kind:'mapTrack', bandId, fileName:'demo.wav', contentType:'audio/wav',
        trackTitle:'Solna demo', trackInfo:'Live', byteLength:wave.length,
      });
      assert.notEqual(blocked.status, 200);
      await permission.set({version:1});
      const {id, report} = await track(bandId);
      const publish = async (group, slots, ownerBand = bandId) => {
        const response = await fetch('http://127.0.0.1:5001/' + projectId +
          '/europe-west1/publishSubRequestGroup', {method:'POST',
          headers:{Authorization:'Bearer ' + tokens[uids[0]],'Content-Type':'application/json'},
          body:JSON.stringify({data:{bandId:ownerBand, requestGroupId:group + tag, slots}})});
        return response;
      };
      const targetId = 'audio_sub_' + tag;
      const query = {source:'substitute',targetId,id};
      const slot = {slotId:targetId, VoicePart:'Drums', RequestType:'Substitute',
        Date:new Date(Date.now()+86400000).toISOString(), EndTime:'21:00',
        Location:'Torget 7, Solna', LocationStatus:'unresolved', resolveMapLocationOnPublish:true,
        showOnMapView:true, searchSource:'favorites', targetUserIds:[uids[1]], mapTrackId:id};
      await db.ref('users/' + uids[0] + '/Favorites/' + uids[1]).set(true);
      for (const fields of [{RequestType:'Other'}, {RequestType:'New Member'},
          {showOnMapView:false},{mapTrackId:'f'.repeat(32)}]) {
        assert.notEqual((await publish('invalid',[{...slot,...fields}])).status,200);
      }
      const personal = await track('freelance');
      const personalSlot = {...slot, slotId:targetId + '_personal', mapTrackId:personal.id,
        searchSource:'all', targetUserIds:[]};
      assert.notEqual((await publish('wrong_scope_', [personalSlot])).status,200);
      const standalone = await publish('standalone_', [personalSlot], 'freelance');
      assert.equal(standalone.status,200,await standalone.clone().text());
      await media.reviewMedia(db, personal.report, true);
      const publicQuery = {source:'substitute',targetId:personalSlot.slotId,id:personal.id};
      assert.equal((await request(uids[3],'GET',publicQuery)).status,200);
      assert.equal((await request(null,'GET',publicQuery)).status,403);
      await db.ref('SubRequests/' + personalSlot.slotId).remove();
      assert.equal((await request(uids[3],'GET',publicQuery)).status,403);

      const result = await publish('map_audio_', [slot,{...slot,slotId:targetId+'_2',VoicePart:'Bass'}]);
      assert.equal(result.status,200,await result.clone().text());
      assert.equal((await db.ref('publicSubRequests/' + targetId).get()).exists(),false);
      assert.equal((await request(uids[1],'GET',query)).status,403);
      const info = {...query, action:'metadata', includeReviewStatus:'true'};
      assert.deepEqual(await (await request(uids[0],'GET',info)).json(), {reviewStatus:'pending'});
      assert.equal((await request(uids[0],'GET',query)).status,403);
      assert.equal((await request(uids[1],'GET',info)).status,403);
      assert.equal((await request(null,'GET',info)).status,403);
      assert.equal((await request(uids[0],'GET',{...info,source:'public_calendar'})).status,403);
      await media.reviewMedia(db,report,true);
      const approved = await (await request(uids[1],'GET',info)).json();
      assert.equal(approved.trackTitle,'Solna demo');
      assert.equal(approved.reviewStatus,undefined);
      assert.equal((await request(uids[3],'GET',info)).status,403);
      assert.equal((await request(uids[3],'GET',query)).status,403);
      assert.equal((await request(uids[1],'GET',{...query,source:'public_calendar'})).status,403);
      const part = await request(uids[1],'GET',query,null,'bytes=0-43');
      assert.equal(part.status,206);
      assert.deepEqual(Buffer.from(await part.arrayBuffer()),wave.subarray(0,44));
      await db.ref('SubRequests/' + targetId + '/showOnMapView').set(false);
      assert.equal((await request(uids[1],'GET',query)).status,403);
      assert.equal((await request(uids[1],'GET',{...query,targetId:targetId+'_2'})).status,200);
      await db.ref('SubRequests/' + targetId + '_2/Status').set('assigned');
      assert.equal((await request(uids[1],'GET',{...query,targetId:targetId+'_2'})).status,403);
    });

    it('Map draft is private until authoritative publication; revocation closes public reads',async()=>{
      const id=await upload('map',uids[0],null);
      assert.equal((await request(null,'GET',{id})).status,403);
      assert.equal((await request(uids[3],'GET',{id})).status,403);
      await assert.rejects(media.bindMap(db,uids[3],'pin',null,`secure-media:${id}`,projectId));
      const binding=await media.bindMap(db,uids[0],`media_pin_${tag}`,null,`secure-media:${id}`,projectId);
      await db.ref().update({[binding.path]:`media_pin_${tag}`,[`SubRequests/media_pin_${tag}`]:{
        NotificationMode:'map_pin',Status:'published',MediaObjectId:id,CreatorUserId:uids[0]}});
      assert.equal((await request(null,'GET',{id})).status,403);
      await media.reviewMedia(db,{itemId:id,ownerId:uids[0],kind:'map'},true);
      assert.equal((await request(null,'GET',{id})).status,200);
      assert.equal((await request(uids[3],'DELETE',{id})).status,403);
      await db.ref(`SubRequests/media_pin_${tag}/Status`).set('draft');
      assert.equal((await request(null,'GET',{id})).status,403);
      assert.equal((await request(uids[0],'DELETE',{id})).status,200);
    });
    it('band Map audio requires current canonical management, never creator or stale role alone',async()=>{
      await db.ref(`Bands/${bandId}/MapViewPermission`).set({version:1});
      const id=await upload('map');
      assert.equal((await request(uids[1],'DELETE',{id})).status,403);
      await db.ref(`Bands/${bandId}/Members_band/${uids[0]}/Status`).set('removed');
      assert.equal((await request(uids[0],'DELETE',{id})).status,403);
      assert.equal((await request(uids[2],'DELETE',{id})).status,200);
      await db.ref(`Bands/${bandId}/Members_band/${uids[0]}/Status`).set('active');
    });
  });
}
