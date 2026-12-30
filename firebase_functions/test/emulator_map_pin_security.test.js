const fs = require('fs');
const path = require('path');
const assert = require('assert');
const admin = require('firebase-admin');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');

// Firebase Client SDK for Callable Functions
const { initializeApp, deleteApp } = require('firebase/app');
const { getAuth, connectAuthEmulator, signInWithCustomToken } = require('firebase/auth');
const { getFunctions, connectFunctionsEmulator, httpsCallable } = require('firebase/functions');

const PROJECT_ID = 'demo-musicians-test';
const DB_HOST = '127.0.0.1';
const DB_PORT = 9000;
const AUTH_PORT = 9099;
const FUNCTIONS_PORT = 5001;

process.env.FIREBASE_DATABASE_EMULATOR_HOST = `${DB_HOST}:${DB_PORT}`;
process.env.FIREBASE_AUTH_EMULATOR_HOST = `${DB_HOST}:${AUTH_PORT}`;
process.env.FUNCTIONS_EMULATOR_HOST = `${DB_HOST}:${FUNCTIONS_PORT}`;
process.env.GCLOUD_PROJECT = PROJECT_ID;
process.env.IS_EMULATOR_TEST = 'true';

if (!admin.apps.length) {
  admin.initializeApp({
    projectId: PROJECT_ID,
    databaseURL: `http://${DB_HOST}:${DB_PORT}?ns=${PROJECT_ID}`,
  });
}

describe('MAP-VIEW-FEED-03B: Real Firebase Emulator Security & Projection Test Suite', function () {
  this.timeout(45000);

  let testEnv;
  let adminDb;

  const userAlice = 'user_alice_creator';
  const userBob = 'user_bob_recipient';
  const userCarol = 'user_carol_unrelated';

  let clientAppAlice, clientFunctionsAlice;
  let clientAppBob, clientFunctionsBob;
  let clientAppCarol, clientFunctionsCarol;

  let createdPinId = null;

  before(async function () {
    adminDb = admin.database();

    const rules = fs.readFileSync(
      path.join(__dirname, '../../database.rules.json'),
      'utf8'
    );

    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      database: {
        host: DB_HOST,
        port: DB_PORT,
        rules: rules,
      },
    });

    // Client Contexts for callables
    async function setupClient(uid) {
      const app = initializeApp({ projectId: PROJECT_ID, apiKey: 'fake-api-key' }, `client_${uid}_${Date.now()}`);
      const auth = getAuth(app);
      connectAuthEmulator(auth, `http://${DB_HOST}:${AUTH_PORT}`, { disableWarnings: true });
      const functions = getFunctions(app, 'europe-west1');
      connectFunctionsEmulator(functions, DB_HOST, FUNCTIONS_PORT);

      const token = await admin.auth().createCustomToken(uid);
      await signInWithCustomToken(auth, token);
      return { app, functions };
    }

    const aliceCtx = await setupClient(userAlice);
    clientAppAlice = aliceCtx.app;
    clientFunctionsAlice = aliceCtx.functions;

    const bobCtx = await setupClient(userBob);
    clientAppBob = bobCtx.app;
    clientFunctionsBob = bobCtx.functions;

    const carolCtx = await setupClient(userCarol);
    clientAppCarol = carolCtx.app;
    clientFunctionsCarol = carolCtx.functions;

    // Seed test fixtures via Admin SDK
    await adminDb.ref().set(null);

    // Seed seed_pin_1 in publicMapPinFeed
    await adminDb.ref('publicMapPinFeed/seed_pin_1').set({
      pinId: 'seed_pin_1',
      creatorUserId: userAlice,
      title: 'Initial Seed Map Pin',
      subCategory: 'Music',
      eventType: 'gigConcert',
      latitude: 59.33,
      longitude: 18.06,
      createdAt: Date.now(),
    });

    // 1. Canonical public staffing request
    await adminDb.ref('SubRequests/sub_pub_1').set({
      SubRequestId: 'sub_pub_1',
      CreatorUserId: userAlice,
      VoicePart: 'Drums',
      Status: 'published',
      SearchSource: 'search_all',
    });
    await adminDb.ref('publicSubRequests/sub_pub_1').set({
      subRequestId: 'sub_pub_1',
      creatorUserId: userAlice,
      voicePart: 'Drums',
      status: 'published',
    });

    // 2. Canonical Direct Invitation to Bob
    await adminDb.ref('SubRequests/sub_direct_2').set({
      SubRequestId: 'sub_direct_2',
      BandId: 'freelance',
      CreatorUserId: userAlice,
      VoicePart: 'Bass',
      Status: 'published',
      NotificationMode: 'direct',
      TargetUserIds: [userBob],
    });
    await adminDb.ref(`subRequestAudience/sub_direct_2/${userBob}`).set(true);
    await adminDb.ref(`userSubRequestFeed/${userBob}/sub_direct_2`).set({
      subRequestId: 'sub_direct_2',
      creatorUserId: userAlice,
      voicePart: 'Bass',
    });

    // 3. Canonical Favorites-only request to Bob
    await adminDb.ref('SubRequests/sub_fav_3').set({
      SubRequestId: 'sub_fav_3',
      CreatorUserId: userAlice,
      VoicePart: 'Guitar',
      Status: 'published',
      SearchSource: 'favorites',
      NotificationMode: 'favorites',
      TargetUserIds: [userBob],
    });
    await adminDb.ref(`subRequestAudience/sub_fav_3/${userBob}`).set(true);
    await adminDb.ref(`userSubRequestFeed/${userBob}/sub_fav_3`).set({
      subRequestId: 'sub_fav_3',
      creatorUserId: userAlice,
      voicePart: 'Guitar',
    });
  });

  after(async function () {
    if (clientAppAlice) await deleteApp(clientAppAlice).catch(() => {});
    if (clientAppBob) await deleteApp(clientAppBob).catch(() => {});
    if (clientAppCarol) await deleteApp(clientAppCarol).catch(() => {});
    if (testEnv) await testEnv.cleanup();
  });

  // 1. Authenticated user can read publicMapPinFeed
  it('1. Authenticated user can read publicMapPinFeed', async () => {
    const carolCtx = testEnv.authenticatedContext(userCarol);
    const ref = carolCtx.database().ref('publicMapPinFeed/seed_pin_1');
    await assertSucceeds(ref.get());
  });

  // 2. Unauthenticated user cannot read it
  it('2. Unauthenticated user cannot read publicMapPinFeed', async () => {
    const unauthCtx = testEnv.unauthenticatedContext();
    const ref = unauthCtx.database().ref('publicMapPinFeed/seed_pin_1');
    await assertFails(ref.get());
  });

  // 3. Client cannot create a projection
  it('3. Client cannot create a projection in publicMapPinFeed', async () => {
    const aliceCtx = testEnv.authenticatedContext(userAlice);
    const ref = aliceCtx.database().ref('publicMapPinFeed/injected_pin');
    await assertFails(ref.set({ pinId: 'injected_pin', title: 'Hacked' }));
  });

  // 4. Client cannot update a projection
  it('4. Client cannot update a projection in publicMapPinFeed', async () => {
    const aliceCtx = testEnv.authenticatedContext(userAlice);
    const ref = aliceCtx.database().ref('publicMapPinFeed/seed_pin_1/title');
    await assertFails(ref.set('Hacked Title'));
  });

  // 5. Client cannot delete a projection
  it('5. Client cannot delete a projection in publicMapPinFeed', async () => {
    const aliceCtx = testEnv.authenticatedContext(userAlice);
    const ref = aliceCtx.database().ref('publicMapPinFeed/seed_pin_1');
    await assertFails(ref.remove());
  });

  // 6. createMapPin creates canonical plus one sanitized projection
  it('6. createMapPin creates canonical plus one sanitized projection', async () => {
    const createCallable = httpsCallable(clientFunctionsAlice, 'createMapPin');
    const audioId = 'f1'.repeat(16);
    await adminDb.ref('storageMediaObjects/' + audioId).set({kind:'map',ownerId:userAlice,state:'pending'});
    const result = await createCallable({
      eventType: 'gigConcert',
      latitude: 59.332,
      longitude: 18.064,
      title: 'Alice Live Showcase',
      venue: 'Stockholm Hall',
      city: 'Stockholm',
      genre: 'Jazz',
      description: 'Public music showcase',
      date: '2026-11-15',
      startTime: '20:00',
      endTime: '23:00',
      audioSnippetUrl: 'secure-media:' + audioId,
      audioSnippetTitle: 'Jazz Solo',
    });

    assert.strictEqual(result.data.success, true);
    createdPinId = result.data.id;
    assert.ok(createdPinId, 'Pin ID must be generated');

    const canonicalSnap = await adminDb.ref(`SubRequests/${createdPinId}`).get();
    assert.strictEqual(canonicalSnap.exists(), true);
    assert.strictEqual(canonicalSnap.val().NotificationMode, 'map_pin');
    assert.strictEqual(canonicalSnap.val().MediaObjectId, audioId);
    assert.strictEqual((await adminDb.ref('storageMediaObjects/' + audioId + '/state').get()).val(), 'pending');

    const projectionSnap = await adminDb.ref(`publicMapPinFeed/${createdPinId}`).get();
    assert.strictEqual(projectionSnap.exists(), true);
    assert.strictEqual(projectionSnap.val().title, 'Alice Live Showcase');
  });

  // 7. Projection contains only allowlisted fields
  it('7. Projection contains only allowlisted fields', async () => {
    assert.ok(createdPinId, 'createdPinId must be set');
    const projectionSnap = await adminDb.ref(`publicMapPinFeed/${createdPinId}`).get();
    const projection = projectionSnap.val();

    const ALLOWED_PROJECTION_KEYS = new Set([
      'id', 'pinId', 'subRequestId', 'mapItemId', 'creatorUserId',
      'status', 'NotificationMode', 'notificationMode', 'subCategory', 'eventType',
      'latitude', 'longitude', 'Latitude', 'Longitude', 'createdAt', 'updatedAt',
      'title', 'Title', 'bandName', 'BandName', 'bandId', 'BandId',
      'description', 'Description', 'location', 'Location',
      'venue', 'city', 'genre', 'style', 'Style', 'date', 'Date',
      'startTime', 'StartTime', 'endTime', 'EndTime',
      'audioSnippetUrl', 'audioSnippetTitle', 'infoAudioTrack', 'locationPrecision',
    ]);

    for (const key of Object.keys(projection)) {
      assert.ok(
        ALLOWED_PROJECTION_KEYS.has(key),
        `Unexpected non-allowlisted field in projection: ${key}`
      );
    }

    // Explicitly verify sensitive/staffing fields are NOT present
    assert.strictEqual(projection.SearchSource, undefined);
    assert.strictEqual(projection.TargetUserIds, undefined);
    assert.strictEqual(projection.targetUserIds, undefined);
    assert.strictEqual(projection.Responses, undefined);
    assert.strictEqual(projection.applicants, undefined);
    assert.strictEqual(projection.audience, undefined);
    assert.strictEqual(projection.email, undefined);
    assert.strictEqual(projection.phone, undefined);
    assert.strictEqual(projection.token, undefined);
  });

  // 8. Map pin creates zero staffing-feed records
  it('8. Map pin creates zero staffing-feed records', async () => {
    assert.ok(createdPinId, 'createdPinId must be set');

    const pubSubSnap = await adminDb.ref(`publicSubRequests/${createdPinId}`).get();
    assert.strictEqual(pubSubSnap.exists(), false, 'Map pin must NOT exist in publicSubRequests');

    const userFeedSnap = await adminDb.ref(`userSubRequestFeed/${userBob}/${createdPinId}`).get();
    assert.strictEqual(userFeedSnap.exists(), false, 'Map pin must NOT exist in userSubRequestFeed');

    const creatorFeedSnap = await adminDb.ref(`creatorSubRequestFeed/${userAlice}/${createdPinId}`).get();
    assert.strictEqual(creatorFeedSnap.exists(), false, 'Map pin must NOT exist in creatorSubRequestFeed');
  });

  // 9. Map pin creates zero staffing notifications
  it('9. Map pin creates zero staffing notifications', async () => {
    assert.ok(createdPinId, 'createdPinId must be set');

    const legacyMirror = await adminDb.ref(`BandEvents/PublishedSubRequests/${createdPinId}`).get();
    assert.strictEqual(legacyMirror.exists(), false, 'Map pin must NOT exist in PublishedSubRequests');

    const audienceSnap = await adminDb.ref(`subRequestAudience/${createdPinId}`).get();
    assert.strictEqual(audienceSnap.exists(), false, 'Map pin must NOT exist in subRequestAudience');

    const notifAlice = await adminDb.ref(`BandEvents/Notifications/${userAlice}/${createdPinId}`).get();
    assert.strictEqual(notifAlice.exists(), false, 'Map pin must NOT create staffing notifications');

    const notifBob = await adminDb.ref(`BandEvents/Notifications/${userBob}/${createdPinId}`).get();
    assert.strictEqual(notifBob.exists(), false, 'Map pin must NOT create staffing notifications');
  });

  // 10. updateMapPin updates exactly one projection
  it('10. updateMapPin updates exactly one projection', async () => {
    assert.ok(createdPinId, 'createdPinId must be set');
    const updateCallable = httpsCallable(clientFunctionsAlice, 'updateMapPin');

    const updateRes = await updateCallable({
      pinId: createdPinId,
      title: 'Alice Updated Showcase',
      venue: 'Stockholm Grand Arena',
    });
    assert.strictEqual(updateRes.data.success, true);

    const canonicalSnap = await adminDb.ref(`SubRequests/${createdPinId}`).get();
    assert.strictEqual(canonicalSnap.val().title, 'Alice Updated Showcase');
    assert.strictEqual(canonicalSnap.val().venue, 'Stockholm Grand Arena');

    const projectionSnap = await adminDb.ref(`publicMapPinFeed/${createdPinId}`).get();
    assert.strictEqual(projectionSnap.val().title, 'Alice Updated Showcase');
    assert.strictEqual(projectionSnap.val().venue, 'Stockholm Grand Arena');
  });

  // 11. deleteMapPin removes projection
  it('11. deleteMapPin removes projection', async () => {
    assert.ok(createdPinId, 'createdPinId must be set');
    const deleteCallable = httpsCallable(clientFunctionsAlice, 'deleteMapPin');

    const deleteRes = await deleteCallable({ pinId: createdPinId });
    assert.strictEqual(deleteRes.data.success, true);

    const canonicalSnap = await adminDb.ref(`SubRequests/${createdPinId}`).get();
    assert.strictEqual(canonicalSnap.exists(), false, 'Canonical record must be deleted');

    const projectionSnap = await adminDb.ref(`publicMapPinFeed/${createdPinId}`).get();
    assert.strictEqual(projectionSnap.exists(), false, 'Projection record must be deleted');
  });

  // 12. Retry remains idempotent
  it('12. deleteMapPin retry remains idempotent', async () => {
    assert.ok(createdPinId, 'createdPinId must be set');
    const deleteCallable = httpsCallable(clientFunctionsAlice, 'deleteMapPin');

    const retryRes = await deleteCallable({ pinId: createdPinId });
    assert.strictEqual(retryRes.data.success, true);
    assert.strictEqual(retryRes.data.alreadyDeleted, true);
  });

  // 13. Unauthorized user cannot update/delete another creator’s pin
  it('13. Unauthorized user cannot update/delete another creator’s pin', async () => {
    const createCallable = httpsCallable(clientFunctionsAlice, 'createMapPin');
    const newPin = await createCallable({
      eventType: 'jamSession',
      latitude: 59.33,
      longitude: 18.06,
      title: 'Protected Alice Jam',
    });
    const pinId = newPin.data.id;

    // Bob tries to update Alice's pin
    const updateCallableBob = httpsCallable(clientFunctionsBob, 'updateMapPin');
    await assert.rejects(
      updateCallableBob({ pinId, title: 'Bob Hijacked Pin' }),
      (err) => err.code === 'functions/permission-denied' || err.message.includes('permission-denied')
    );

    // Bob tries to delete Alice's pin
    const deleteCallableBob = httpsCallable(clientFunctionsBob, 'deleteMapPin');
    await assert.rejects(
      deleteCallableBob({ pinId }),
      (err) => err.code === 'functions/permission-denied' || err.message.includes('permission-denied')
    );

    // Verify pin still exists intact in canonical and projection
    const canonicalSnap = await adminDb.ref(`SubRequests/${pinId}`).get();
    assert.strictEqual(canonicalSnap.exists(), true);
    assert.strictEqual(canonicalSnap.val().title, 'Protected Alice Jam');

    const projectionSnap = await adminDb.ref(`publicMapPinFeed/${pinId}`).get();
    assert.strictEqual(projectionSnap.exists(), true);
    assert.strictEqual(projectionSnap.val().title, 'Protected Alice Jam');

    // Clean up with creator
    const deleteCallableAlice = httpsCallable(clientFunctionsAlice, 'deleteMapPin');
    await deleteCallableAlice({ pinId });
  });

  // 14. Direct Invitation never appears in publicMapPinFeed
  it('14. Direct Invitation never appears in publicMapPinFeed', async () => {
    const directInMapFeed = await adminDb.ref('publicMapPinFeed/sub_direct_2').get();
    assert.strictEqual(directInMapFeed.exists(), false);
  });

  // 15. Favorites-only request never appears in publicMapPinFeed
  it('15. Favorites-only request never appears in publicMapPinFeed', async () => {
    const favInMapFeed = await adminDb.ref('publicMapPinFeed/sub_fav_3').get();
    assert.strictEqual(favInMapFeed.exists(), false);
  });

  // 16. Ordinary public staffing request never appears in publicMapPinFeed
  it('16. Ordinary public staffing request never appears in publicMapPinFeed', async () => {
    const pubInMapFeed = await adminDb.ref('publicMapPinFeed/sub_pub_1').get();
    assert.strictEqual(pubInMapFeed.exists(), false);
  });

  // 17. Unrelated authenticated user cannot read private canonical request data (sub_direct_2, sub_fav_3)
  it('17. Unrelated authenticated user cannot read private canonical request data (sub_direct_2, sub_fav_3)', async () => {
    const carolCtx = testEnv.authenticatedContext(userCarol);

    // Direct invitation read denied
    const directRef = carolCtx.database().ref('SubRequests/sub_direct_2');
    await assertFails(directRef.get());

    const directResponsesRef = carolCtx.database().ref('SubRequests/sub_direct_2/Responses');
    await assertFails(directResponsesRef.get());

    // Favorites-only request read denied
    const favRef = carolCtx.database().ref('SubRequests/sub_fav_3');
    await assertFails(favRef.get());

    const favResponsesRef = carolCtx.database().ref('SubRequests/sub_fav_3/Responses');
    await assertFails(favResponsesRef.get());
  });

  // 18. Existing response/application authorization remains functional
  it('18. Existing response/application authorization remains functional', async () => {
    const aliceCtx = testEnv.authenticatedContext(userAlice);
    const bobCtx = testEnv.authenticatedContext(userBob);

    // Creator Alice CAN read own direct request
    await assertSucceeds(aliceCtx.database().ref('SubRequests/sub_direct_2').get());

    // Recipient Bob in subRequestAudience CANNOT read raw canonical request directly, but CAN read authorized userSubRequestFeed
    await assertFails(bobCtx.database().ref('SubRequests/sub_direct_2').get());
    await assertSucceeds(bobCtx.database().ref(`userSubRequestFeed/${userBob}/sub_direct_2`).get());

    // Bob must use respondToSubRequest; direct writes cannot create responses
    await assertFails(
      bobCtx.database().ref(`SubRequests/sub_direct_2/Responses/${userBob}`).set(true)
    );

    // Bob CANNOT read whole responses collection, but CAN read own leaf response
    await assertFails(bobCtx.database().ref('SubRequests/sub_direct_2/Responses').get());
    await assertSucceeds(bobCtx.database().ref(`SubRequests/sub_direct_2/Responses/${userBob}`).get());

    // Creator Alice can read Bob's response
    await assertSucceeds(aliceCtx.database().ref(`SubRequests/sub_direct_2/Responses/${userBob}`).get());
  });
  for (const role of ['Leader','Admin']) {
    it(`AUTH guard: active ${role} creates and manages exact-band pins`, async()=>{
      const bandId='map_auth_'+role;
      await adminDb.ref(`Bands/${bandId}`).set({Name:'Map authority',Members_band:{[userAlice]:{Role:role,Status:'active'}}});
      const permission = adminDb.ref(`Bands/${bandId}/MapViewPermission`);
      const create = () => httpsCallable(clientFunctionsAlice,'createMapPin')({bandId,eventType:'gigConcert',latitude:59.33,longitude:18.06});
      await assert.rejects(create(), e=>e.details?.reason==='band-map-permission-required');
      await permission.set({version:1});
      const created = await create();
      await httpsCallable(clientFunctionsAlice,'updateMapPin')({pinId:created.data.id,title:'Authorized'});
      await permission.remove();
      await assert.rejects(httpsCallable(clientFunctionsAlice,'updateMapPin')({pinId:created.data.id,title:'Blocked'}),
        e=>e.details?.reason==='band-map-permission-required');
      await httpsCallable(clientFunctionsAlice,'deleteMapPin')({pinId:created.data.id});
    });
  }
  for (const [label, member] of [
    ['ordinary Member',{Role:'Member',Status:'active'}],
    ['inactive Leader',{Role:'Leader',Status:'inactive'}],
    ['removed Leader',null],
    ['conflicting aliases',{Role:'Member',role:'Admin',Status:'active'}],
  ]) {
    it(`AUTH guard: ${label} cannot create, update or delete band-owned pins even as creator`,async()=>{
      const bandId='map_auth_denied';
      await adminDb.ref(`Bands/${bandId}`).set({Name:'Map authority',Members_band:member?{[userAlice]:member}:null});
      const pinId='map_auth_denied_pin';
      await adminDb.ref(`SubRequests/${pinId}`).set({CreatorUserId:userAlice,BandId:bandId,NotificationMode:'map_pin'});
      const denied=e=>e.code==='functions/permission-denied';
      await assert.rejects(httpsCallable(clientFunctionsAlice,'createMapPin')({bandId,eventType:'gigConcert',latitude:59.33,longitude:18.06}),denied);
      await assert.rejects(httpsCallable(clientFunctionsAlice,'updateMapPin')({pinId,title:'Forbidden'}),denied);
      await assert.rejects(httpsCallable(clientFunctionsAlice,'deleteMapPin')({pinId}),denied);
      assert((await adminDb.ref(`SubRequests/${pinId}`).get()).exists());
    });
  }
  it('AUTH guard: other-band Admin cannot manage a band-owned pin',async()=>{
    await adminDb.ref('Bands/map_other').set({Name:'Other',Members_band:{[userBob]:{Role:'Admin',Status:'active'}}});
    await adminDb.ref('SubRequests/map_other_pin').set({CreatorUserId:userAlice,BandId:'map_exact',NotificationMode:'map_pin'});
    for(const name of ['updateMapPin','deleteMapPin'])
      await assert.rejects(httpsCallable(clientFunctionsBob,name)({pinId:'map_other_pin',title:'Forbidden'}),e=>e.code==='functions/permission-denied');
  });
  it('AUTH guard: conflicting band aliases fail closed',async()=>{
    await assert.rejects(httpsCallable(clientFunctionsAlice,'createMapPin')({BandId:'first',bandId:'second',eventType:'gigConcert',latitude:59.33,longitude:18.06}),e=>e.code==='functions/failed-precondition');
  });

  for (const bandId of [null, 'freelance', 'standalone']) {
    it(`AUTH guard: ${bandId ?? 'missing band'} personal pin remains exact-creator only`, async () => {
      const pinId='map_personal_'+(bandId ?? 'missing');
      await adminDb.ref(`SubRequests/${pinId}`).set({CreatorUserId:userAlice,
        ...(bandId == null ? {} : {BandId:bandId}),NotificationMode:'map_pin'});
      await adminDb.ref(`Bands/map_personal_other/Members_band/${userBob}`).set({Role:'Admin',Status:'active'});
      for (const name of ['updateMapPin','deleteMapPin']) {
        await assert.rejects(httpsCallable(clientFunctionsBob,name)({pinId,title:'Forbidden'}),e=>e.code==='functions/permission-denied');
      }
      await httpsCallable(clientFunctionsAlice,'updateMapPin')({pinId,title:'Owner update'});
      await httpsCallable(clientFunctionsAlice,'deleteMapPin')({pinId});
    });
  }
  for(const bandId of ['', 'bad/path', 'all']) {
    it(`AUTH guard: malformed band ${JSON.stringify(bandId)} cannot become personal authority`,async()=>{
      await assert.rejects(httpsCallable(clientFunctionsAlice,'createMapPin')({bandId,eventType:'gigConcert',latitude:59.33,longitude:18.06}),e=>e.code==='functions/invalid-argument');
    });
  }

  for (const [variant, rulesFile] of [
    ['final', 'database.rules.json'],
    ['transitional', 'database.transitional.rules.json'],
  ]) {
    it(`${variant}: Lidingö recruitment reaches creator, matching musician and only selected favorites`, async function () {
      this.timeout(180000);
      const env = await initializeTestEnvironment({
        projectId: PROJECT_ID,
        database: {host: DB_HOST, port: DB_PORT,
          rules: fs.readFileSync(path.join(__dirname, '../..', rulesFile), 'utf8')},
      });
      const bandId = 'lidingo_band_' + variant;
      const manager = env.authenticatedContext(userAlice).database();
      const musician = env.authenticatedContext(userBob).database();
      const outsider = env.authenticatedContext(userCarol).database();
      const publish = httpsCallable(clientFunctionsAlice, 'publishSubRequestGroup');
      const read = async (client, path) => (await assertSucceeds(client.ref(path).get())).val();
      try {
        await adminDb.ref('Bands/' + bandId).set({
          Name: 'Lidingö Live', Address: 'Agavägen 29', MapViewPermission: {version: 1},
          Members_band: {[userAlice]: {Role: 'Leader', Status: 'active'}},
          PublicLocation: {version: 1, precision: 'city', confirmed: true, city: 'Lidingö', country: 'Sweden'},
        });
        await adminDb.ref('users/' + userAlice + '/Favorites/' + userBob).set(true);
        await adminDb.ref('users/' + userBob + '/info/Instruments').set(['Electric Guitar']);
        await adminDb.ref('users/' + userCarol + '/info/Instruments').set(['Drums']);
        const rows = {};
        for (const [name, onMap, privateOnly] of [
          ['open', true, false], ['list', false, false], ['favorite', true, true],
        ]) {
          const id = 'member_lidingo_' + name + '_' + variant;
          const slot = {
            subRequestId: id, slotId: id, Role: 'New Member', RequestType: 'New Member',
            VoicePart: 'Electric Guitar', voicePart: 'Electric Guitar',
            Location: 'Lidingö', City: 'Lidingö', Latitude: 59.4, Longitude: 18.1,
            LocationPrecision: 'city', LocationStatus: 'resolved', showOnMapView: onMap,
            Description: 'Lidingö ' + name, BandName: 'Lidingö Live', bandId,
            SearchSource: privateOnly ? 'favorites' : 'search_all',
            ...(onMap ? {useBandMapAddress: true} : {}),
            ...(privateOnly ? {targetUserIds: [userBob], TargetUserIds: [userBob]} : {}),
          };
          await publish({requestGroupId: 'group_' + id, bandId, bandName: slot.BandName, slots: [slot]});
          const own = await read(manager, 'creatorSubRequestFeed/' + userAlice + '/' + id);
          const visible = await read(musician, 'publicSubRequests/' + id);
          const recipient = await read(musician, 'userSubRequestFeed/' + userBob + '/' + id);
          assert.equal(!!visible, !privateOnly);
          assert.equal(await read(outsider, 'userSubRequestFeed/' + userCarol + '/' + id), null);
          for (const item of [own, recipient, ...(visible ? [visible] : [])]) {
            assert.equal(item.requestType, 'New Band Member');
            assert.equal(item.creatorUserId, userAlice);
            assert.equal(item.status, 'published');
            assert.equal(item.city, 'Lidingö');
            assert.equal(item.location, 'Lidingö');
            assert.equal(item.voicePart, 'Electric Guitar');
            assert.equal(item.showOnMapView, onMap);
            assert.equal(item.useBandMapAddress === true, onMap);
            assert(!JSON.stringify(item).includes('Agavägen'));
          }
          if (privateOnly) {
            await assertFails(outsider.ref('userSubRequestFeed/' + userBob + '/' + id).get());
            await assertFails(outsider.ref('SubRequests/' + id).get());
            const lookup = httpsCallable(clientFunctionsCarol, 'resolveMapAddress');
            assert.equal((await lookup({source: 'request', id, address: 'Lidingö', city: 'Lidingö'})).data, null);
          }
          rows[name] = {own, visible, recipient};
        }
        // Replay the same records in the Flutter discovery tests.
        fs.mkdirSync(path.join(__dirname, '../../build'), {recursive: true});
        fs.writeFileSync(path.join(__dirname, '../../build/lidingo-' + variant + '.json'), JSON.stringify(rows));

        const subRequestId = rows.favorite.recipient.subRequestId;
        const apply = client => httpsCallable(client, 'respondToSubRequest')({subRequestId});
        const denied = err => err.code === 'functions/permission-denied';
        await assert.rejects(apply(clientFunctionsCarol), denied);
        await assert.rejects(apply(clientFunctionsAlice), denied);
        assert.equal((await apply(clientFunctionsBob)).data.alreadyApplied, false);
        assert.equal((await apply(clientFunctionsBob)).data.alreadyApplied, true);
        assert.equal(await read(musician, 'users/' + userBob + '/AppliedSubRequests/' + subRequestId), true);
        assert.deepEqual(await read(manager, 'SubRequests/' + subRequestId + '/Responses'), {[userBob]: true});

        await httpsCallable(clientFunctionsAlice, 'deleteSubRequest')({subRequestId, bandId});
        assert.equal(await read(manager, 'creatorSubRequestFeed/' + userAlice + '/' + subRequestId), null);
        assert.equal(await read(musician, 'userSubRequestFeed/' + userBob + '/' + subRequestId), null);
        await assert.rejects(apply(clientFunctionsBob), err => err.code === 'functions/not-found');
      } finally {
        await env.cleanup();
      }
    });

    it(`${variant}: auto-places saved address and approximate city pins in the authorized Map View feeds`, async () => {
      const env = await initializeTestEnvironment({
        projectId: PROJECT_ID,
        database: { host: DB_HOST, port: DB_PORT,
          rules: fs.readFileSync(path.join(__dirname, '../..', rulesFile), 'utf8') },
      });
      const point = { lat: 61.8271, lng: 16.0984 };
      const city = { lat: 61.8286, lng: 16.0958 };
      const bandId = `auto_pin_band_${variant}`;
      const endDate = new Date(Date.now() + 7 * 86400000).toISOString().slice(0, 10);
      const slot = (id, location, fields = {}) => ({
        slotId: `${id}_${variant}`, VoicePart: 'Drums', Date: endDate,
        Location: location, LocationStatus: 'unresolved', showOnMapView: true,
        resolveMapLocationOnPublish: true, searchSource: 'search_all', ...fields,
      });
      const publish = httpsCallable(clientFunctionsAlice, 'publishSubRequestGroup');
      const call = (group, slots, fields = {}, callable = publish) => callable({
        requestGroupId: `${group}_${variant}`, slots, ...fields,
      });
      const canonical = id => adminDb.ref(`SubRequests/${id}_${variant}`);
      const outsider = env.authenticatedContext(userCarol).database();
      const favorite = env.authenticatedContext(userBob).database();
      const publicRow = async id => (await assertSucceeds(
        outsider.ref(`publicSubRequests/${id}_${variant}`).get(),
      )).val();
      const pointOf = row => [row.latitude, row.longitude, row.locationPrecision];
      const address = 'Torggatan 14, Ljusdal';

      try {
        await adminDb.ref(`Bands/${bandId}`).set({ Members_band: { [userAlice]: { Role: 'Leader' } },
          Events: { linked: { rehearsals: [{ id: 'performance', location: 'Kyrkogatan 2, Ljusdal',
            latitude: 61.81, longitude: 16.08 }] },
            same_address: { Location: address, Latitude: point.lat, Longitude: point.lng },
            linked_city_point: { Location: 'Övningsbyn', LocationPrecision: 'city',
              Latitude: 61.2, Longitude: 16.3 },
            multiple_cities: { rehearsals: [{ location: 'Kyrkogatan 2, Ljusdal' },
              { location: 'Drottninggatan 3, Stockholm' }] },
          } });
        await adminDb.ref(`users/${userAlice}/Favorites/${userBob}`).set(true);
        const outsiderPublish = httpsCallable(clientFunctionsCarol, 'publishSubRequestGroup');
        await assert.rejects(call('forbidden', [slot('blocked', address)], { bandId }, outsiderPublish),
          error => error.code === 'functions/permission-denied');
        const permission = adminDb.ref(`Bands/${bandId}/MapViewPermission`);
        const needsPermission = error => error.details?.reason === 'band-map-permission-required';
        const hiddenSlot = slot('before_approval', address, {showOnMapView:false});
        await assert.rejects(call('blocked_group', [hiddenSlot, slot('blocked_pin', address)], {bandId}), needsPermission);
        assert.equal((await canonical('before_approval').get()).exists(), false);
        const legacy = slot('legacy_coordinates', address, {
          LocationStatus:'resolved', Latitude:point.lat, Longitude:point.lng,
        });
        delete legacy.showOnMapView;
        await call('legacy_placement', [legacy], {bandId});
        assert.equal((await publicRow('legacy_coordinates')).showOnMapView, false);
        await call('list_band', [hiddenSlot], {bandId});
        const toggle = showOnMapView => publish({action:'setMapVisibility', subRequestId:hiddenSlot.slotId, showOnMapView});
        await assert.rejects(toggle(true), needsPermission);
        await permission.set({version:1});
        await toggle(true);
        await permission.remove();
        assert.equal((await publicRow('before_approval')).showOnMapView, true);
        await toggle(false);
        assert.equal((await publicRow('before_approval')).showOnMapView, false);
        await assert.rejects(toggle(true), needsPermission);
        await permission.set({version:1});
        await call('city_pins', [slot('sub', address), slot('other', address, { RequestType: 'Other' }),
          slot('private', address, { searchSource: 'favorites', targetUserIds: [userBob] })]);
        for (const id of ['sub', 'other']) {
          const row = await publicRow(id);
          assert.deepStrictEqual(pointOf(row), [city.lat, city.lng, 'city']);
          assert.strictEqual(row.location, address);
          assert.strictEqual(row.showOnMapView, true);
          assert.strictEqual(row.resolveMapLocationOnPublish, undefined);
        }
        assert.strictEqual((await canonical('sub').get()).val().Latitude, city.lat);
        assert.strictEqual((await canonical('sub').get()).val().resolveMapLocationOnPublish, undefined);
        assert.strictEqual(await publicRow('private'), null);
        const privatePath = `userSubRequestFeed/${userBob}/private_${variant}`;
        assert.deepStrictEqual(pointOf((await assertSucceeds(favorite.ref(privatePath).get())).val()),
          [city.lat, city.lng, 'city']);
        await assertFails(outsider.ref(privatePath).get());

        // The callable must not offer a location oracle to a non-favorite.
        const data = {source:'request', id:'private_' + variant, address, city:'Ljusdal'};
        const hidden = await httpsCallable(clientFunctionsCarol,'resolveMapAddress')(data);
        assert.strictEqual(hidden.data,null);
        const {resolveMapAddress} = require('../map_address');
        const located = await resolveMapAddress({auth:{uid:userBob},data},adminDb,
          ()=>'synthetic',()=>false,async () => ({ok:true,json:async()=>({
            status:'OK',results:[{
              address_components:[{types:['route'],long_name:'Torggatan'},
                {types:['street_number'],long_name:'14'}, {types:['postal_town'],long_name:'Ljusdal'}],
              geometry:{location_type:'ROOFTOP',location:point},
            }],
          })}));
        assert.deepStrictEqual(located,{latitude:point.lat,longitude:point.lng});
        assert.deepStrictEqual(pointOf((await favorite.ref(privatePath).get()).val()),
          [city.lat, city.lng, 'city'], 'Provider coordinates must not be persisted');
        await assertFails(outsider.ref('mapAddressRateState').get());
        await assertFails(outsider.ref('mapAddressRateState').set({globalCount:0}));

        const solna = 'Ankdammsgatan 32, Solna';
        await call('solna_pins', [
          slot('solna_sub', solna),
          slot('solna_other', solna, { RequestType: 'Other' }),
        ]);
        for (const id of ['solna_sub', 'solna_other']) {
          const row = await publicRow(id);
          assert.strictEqual(row.location, solna);
          assert.strictEqual(row.city, 'Solna');
          assert.strictEqual(row.showOnMapView, true);
          assert.deepStrictEqual(pointOf(row), [59.36, 18.001, 'city']);
          assert.deepStrictEqual(pointOf((await canonical(id).get()).val()), pointOf(row));
        }

        const lidingo = 'Askrikevägen 2, Lidingö';
        const lidingoWithPostcode = 'Askrikevägen 2, 181 28 Lidingö, Sverige';
        await call('lidingo_list', [slot('lidingo_list', lidingo, { showOnMapView: false })], { bandId });
        const listOnly = await publicRow('lidingo_list');
        assert.strictEqual(listOnly.location, lidingo);
        assert.strictEqual(listOnly.showOnMapView, false);
        assert.strictEqual(listOnly.latitude, undefined);

        const pasted = 'Askrikevägen 2 A, SE-181 28 Lidingö Sverige';
        await call('lidingo_pins', [slot('lidingo_sub', lidingo), slot('pasted', pasted),
          slot('lidingo_other', lidingoWithPostcode, { RequestType: 'Other' })], { bandId });
        for (const [id, label] of [['lidingo_sub', lidingo], ['lidingo_other', lidingoWithPostcode], ['pasted', pasted]]) {
          const row = await publicRow(id);
          assert.strictEqual(row.location, label);
          assert.strictEqual(row.city, 'Lidingö');
          assert.strictEqual(row.showOnMapView, true);
          assert.deepStrictEqual(pointOf(row), [59.3642, 18.1310, 'city']);
          assert.strictEqual((await canonical(id).get()).val().Location, label);
        }

        const correct = {action:'setMapVisibility', subRequestId:'lidingo_sub_' + variant,
          showOnMapView:true, pin:{address:lidingo, latitude:59.36, longitude:18.14}};
        await assert.rejects(httpsCallable(clientFunctionsBob,'publishSubRequestGroup')(correct),
          error => error.code === 'functions/permission-denied');
        await publish(correct);
        await publish(correct);
        assert.deepStrictEqual(pointOf(await publicRow('lidingo_sub')), [59.36,18.14,'exact']);
        assert.deepStrictEqual(pointOf(await publicRow('lidingo_other')), [59.3642,18.1310,'city']);
        await assert.rejects(publish({...correct,pin:{...correct.pin,latitude:59.37}}),
          error => error.code === 'functions/failed-precondition');
        await call('linked', [slot('linked', 'Torggatan 14')], { bandId, eventId: 'linked' });
        const linked = await publicRow('linked');
        assert.strictEqual(linked.location, 'Torggatan 14');
        assert.deepStrictEqual(pointOf(linked), [city.lat, city.lng, 'city']);
        await call('linked_city_point', [slot('linked_city_point', 'Torggatan 14')],
          { bandId, eventId: 'linked_city_point' });
        assert.deepStrictEqual(pointOf(await publicRow('linked_city_point')), [61.2, 16.3, 'city']);
        await call('reuse_event', [slot('reuse_event', address)], { bandId, eventId: 'same_address' });
        assert.deepStrictEqual(pointOf(await publicRow('reuse_event')), [point.lat, point.lng, 'exact']);
        await call('reuse_event', [slot('reuse_event', address)], { bandId, eventId: 'same_address' });
        assert.deepStrictEqual(pointOf(await publicRow('reuse_event')), [point.lat, point.lng, 'exact']);

        await call('edit', [slot('reuse_event', 'Testvägen 4, Stockholm', {
          Latitude: point.lat, Longitude: point.lng, LocationStatus: 'resolved', venue: 'Test Venue',
        })], { bandId, eventId: 'same_address' });
        const edited = await publicRow('reuse_event');
        assert.deepStrictEqual(pointOf(edited), [59.3293, 18.0686, 'city']);
        assert.strictEqual(edited.location, 'Testvägen 4, Stockholm');
        assert.strictEqual(edited.venue, 'Test Venue');

        for (const [name, location, fields] of [
          ['no_locality', 'Torggatan 14', {}],
          ['unknown', 'Okändvägen 3, Okändort', { bandId, eventId: 'linked' }],
          ['ambiguous', 'Torggatan 14', { bandId, eventId: 'multiple_cities' }],
          ['wrong_country', 'Torggatan 14, Ljusdal, Norway', {}],
        ]) {
          await assert.rejects(call(name, [slot(name, location), slot(`${name}_other`, address)], fields),
            error => error.code === 'functions/failed-precondition' && error.details.reason === 'map-address-unresolved');
          assert.strictEqual((await canonical(name).get()).exists(), false);
          assert.strictEqual(await publicRow(`${name}_other`), null, 'A failed lookup cannot publish part of a group');
        }
        await call('list_only', [slot('list_only', 'Torggatan 14', { showOnMapView: false })]);
        assert.strictEqual((await publicRow('list_only')).showOnMapView, false);
        assert.strictEqual((await publicRow('list_only')).latitude, undefined);
        await call('new_member', [slot('new_member', address, { RequestType: 'New Band Member', City: 'Ljusdal',
          Latitude: point.lat, Longitude: point.lng })]);
        const member = await publicRow('new_member');
        assert.strictEqual(member.location, 'Ljusdal');
        assert.deepStrictEqual(pointOf(member), [61.8, 16.1, 'city']);
        assert.strictEqual(member.mapAddressResolved, undefined);
        assert.equal(member.useBandMapAddress, undefined);
        await adminDb.ref('Bands/' + bandId + '/Address').set('Torggatan 14, Ljusdal');
        const pin = {city:'Ljusdal', latitude:point.lat, longitude:point.lng};
        const memberSlot = (id, fields = {}) => slot(id, 'Ljusdal', {
          RequestType:'New Band Member', City:'Ljusdal', Latitude:city.lat, Longitude:city.lng,
          LocationPrecision:'city', memberMapPin:pin, ...fields,
        });
        for (const invalid of [{...pin, latitude:92}, {...pin, city:'Solna'}, {...pin, address},
            {...pin, longitude:'16'}, {...pin, latitude:0, longitude:0}]) {
          await assert.rejects(call('bad_member', [memberSlot('bad_member', {memberMapPin:invalid})], {bandId}));
        }
        await assert.rejects(call('bad_member', [memberSlot('bad_member', {showOnMapView:false})], {bandId}));
        await assert.rejects(call('bad_member', [memberSlot('bad_member')]));
        await assert.rejects(call('bad_member', [memberSlot('bad_member', {RequestType:'Other'})], {bandId}));
        assert.equal((await canonical('bad_member').get()).exists(),false);
        await permission.remove();
        await assert.rejects(call('before_consent', [memberSlot('manual')], {bandId}), needsPermission);
        await permission.set({version:1});
        await call('manual', [memberSlot('manual', {useBandMapAddress:true})], {bandId});
        const readPin = async (client, id) => (await httpsCallable(client,'resolveMapAddress')({
          source:'request', id:id+'_'+variant, address:'Ljusdal', city:'Ljusdal',
        })).data;
        const manual = await publicRow('manual');
        assert.equal(manual.memberPinRevision,0);
        assert.equal(manual.memberMapPin,undefined);
        assert.equal(manual.useBandMapAddress,undefined);
        assert.deepEqual(pointOf(manual), [61.8,16.1,'city']);
        assert(!JSON.stringify(manual).includes('Torggatan'));
        assert.deepEqual(await readPin(clientFunctionsCarol,'manual'),{latitude:pin.latitude,longitude:pin.longitude});
        await call('private_member', [memberSlot('private_member', {
          searchSource:'favorites', targetUserIds:[userBob],
        })], {bandId});
        const privateId = 'private_member_'+variant;
        assert.equal(await publicRow('private_member'),null);
        const privateMember = favorite.ref('userSubRequestFeed/'+userBob+'/'+privateId);
        assert.equal((await assertSucceeds(privateMember.get())).val().memberMapPin,undefined);
        await assertFails(favorite.ref('SubRequests/'+privateId).get());
        assert.equal(await readPin(clientFunctionsCarol,'private_member'),null);
        assert.deepEqual(await readPin(clientFunctionsBob,'private_member'),{latitude:pin.latitude,longitude:pin.longitude});
        const move = {action:'setMapVisibility', subRequestId:privateId, showOnMapView:true,
          memberMapPin:{...pin, latitude:61.83}};
        await assert.rejects(outsiderPublish(move));
        await assert.rejects(publish({...move, memberMapPin:{...pin,city:'Solna'}}));
        await assert.rejects(publish({...move, showOnMapView:false}));
        await publish(move);
        await publish(move);
        assert.equal((await privateMember.get()).val().memberPinRevision,1);
        assert.deepEqual(await readPin(clientFunctionsBob,'private_member'),{latitude:61.83,longitude:pin.longitude});
        assert.equal(await readPin(clientFunctionsCarol,'private_member'),null);
        const visibility = {action:'setMapVisibility',subRequestId:privateId};
        await publish({...visibility,showOnMapView:false});
        assert.equal(await readPin(clientFunctionsBob,'private_member'),null);
        await publish({...visibility,showOnMapView:true});
        assert.equal((await readPin(clientFunctionsBob,'private_member')).latitude,61.83);
        await publish({...move,memberMapPin:null});
        assert.equal(await readPin(clientFunctionsBob,'private_member'),null);
        assert.equal((await canonical('private_member').get()).val().memberMapPin,undefined);
        assert.equal((await privateMember.get()).val().memberPinRevision,undefined);
        await publish({...move,subRequestId:'manual_'+variant,memberMapPin:null});
        assert.equal((await publicRow('manual')).useBandMapAddress,true);
        for (const id of ['sax', 'drums']) {
          await call('member_' + id, [slot(id, 'Ljusdal', {
            RequestType:'New Member', City:'Ljusdal', VoicePart:id, Latitude:city.lat,
            Longitude:city.lng, useBandMapAddress:true,
          })], {bandId});
          const visible = await publicRow(id);
          assert.equal(visible.useBandMapAddress,true);
          assert.equal(visible.bandId,bandId);
          assert.equal(visible.location,'Ljusdal');
          assert.equal(visible.locationPrecision,'city');
          assert.equal(JSON.stringify(visible).includes('Torggatan'),false);
        }
      } finally {
        await env.cleanup();
      }
    });

    it(`${variant}: confirms a missing street pin without changing the saved address or audience`, async () => {
      const env = await initializeTestEnvironment({
        projectId: PROJECT_ID,
        database: {
          host: DB_HOST, port: DB_PORT,
          rules: fs.readFileSync(path.join(__dirname, '../..', rulesFile), 'utf8'),
        },
      });
      try {
        const publish = httpsCallable(clientFunctionsAlice, 'publishSubRequestGroup');
        const editAsBob = httpsCallable(clientFunctionsBob, 'publishSubRequestGroup');
        const outsider = env.authenticatedContext(userCarol).database();
        const recipient = env.authenticatedContext(userBob).database();
        const subRequestId = 'street_pin_favorite_' + variant;
        const cityId = 'city_without_street_' + variant;
        const address = 'Torggatan 14, Ljusdal';
        const pin = { address, latitude:61.8271, longitude:16.0984 };
        const edit = { action:'setMapVisibility', subRequestId, showOnMapView:true, pin };
        const upcoming = new Date(Date.now() + 7 * 86400000).toISOString().slice(0,10);
        const group = { requestGroupId:'street_pin_' + variant, slots:[
          { slotId:subRequestId, VoicePart:'Drums', Date:upcoming, Location:address,
            LocationStatus:'unresolved', showOnMapView:true, searchSource:'favorites', targetUserIds:[userBob] },
          { slotId:cityId, VoicePart:'Drums', Date:upcoming, Location:'Ljusdal, Sweden',
            LocationPrecision:'city', showOnMapView:true, searchSource:'search_all' },
        ]};
        await adminDb.ref(`users/${userAlice}/Favorites/${userBob}`).set(true);
        await publish(group);
        const canonical = adminDb.ref(`SubRequests/${subRequestId}`);
        const favorite = recipient.ref(`userSubRequestFeed/${userBob}/${subRequestId}`);
        const before = (await canonical.get()).val();
        assert.strictEqual(before.Latitude,undefined);
        const publications = (await adminDb.ref('subRequestPublications').get()).val();

        await assert.rejects(editAsBob(edit), error => error.code === 'functions/permission-denied');
        await assert.rejects(publish({ ...edit, pin:{...pin,address:'Other Street 4, Ljusdal'} }),
          error => error.code === 'functions/failed-precondition');
        await assert.rejects(publish({ ...edit, pin:{address,latitude:0,longitude:0} }),
          error => error.code === 'functions/invalid-argument');
        await assert.rejects(publish({ ...edit, subRequestId:cityId, pin:{...pin,address:'Ljusdal, Sweden'} }),
          error => error.code === 'functions/failed-precondition');
        assert.deepStrictEqual((await canonical.get()).val(),before);

        await publish(edit);
        const saved = (await canonical.get()).val();
        assert.strictEqual(saved.Location,address);
        assert.strictEqual(saved.Latitude,pin.latitude);
        assert.strictEqual(saved.Longitude,pin.longitude);
        assert.strictEqual(saved.Status,before.Status);
        assert.strictEqual(saved.PublicationId,before.PublicationId);
        assert.deepStrictEqual((await adminDb.ref('subRequestPublications').get()).val(),publications);
        const read = (await assertSucceeds(favorite.get())).val();
        assert.strictEqual(read.location,address);
        assert.strictEqual(read.latitude,pin.latitude);
        assert.strictEqual(read.longitude,pin.longitude);
        assert.strictEqual(read.locationPrecision,'exact');
        assert.strictEqual((await outsider.ref(`publicSubRequests/${subRequestId}`).get()).exists(),false);
        await assertFails(outsider.ref(`userSubRequestFeed/${userBob}/${subRequestId}`).get());

        await publish(edit);
        assert.deepStrictEqual((await canonical.get()).val(),saved);
        await publish({ action:edit.action, subRequestId, showOnMapView:false });
        const off = (await assertSucceeds(favorite.get())).val();
        assert.strictEqual(off.showOnMapView,false);
        assert.strictEqual(off.latitude,pin.latitude);
        await publish(group);
        assert.strictEqual((await canonical.get()).val().Latitude,pin.latitude);
        assert.strictEqual((await assertSucceeds(favorite.get())).val().showOnMapView,false);
      } finally {
        await env.cleanup();
      }
    });

    it(`${variant}: changing request map visibility preserves the list and its exact audience`, async () => {
      const env = await initializeTestEnvironment({
        projectId: PROJECT_ID,
        database: {
          host: DB_HOST, port: DB_PORT,
          rules: fs.readFileSync(path.join(__dirname, '../..', rulesFile), 'utf8'),
        },
      });
      try {
        const publish = httpsCallable(clientFunctionsAlice, 'publishSubRequestGroup');
        const edit = (subRequestId, showOnMapView, call = publish) =>
          call({ action:'setMapVisibility', subRequestId, showOnMapView });
        const outsider = env.authenticatedContext(userCarol).database();
        const recipient = env.authenticatedContext(userBob).database();
        const publicId = 'map_visibility_public_' + variant;
        const privateId = 'map_visibility_favorite_' + variant;
        const upcoming = new Date(Date.now() + 7 * 86400000).toISOString().slice(0,10);
        const common = { VoicePart:'Drums', Date:upcoming, Location:'Ljusdal, Sweden',
          Latitude:61.8286, Longitude:16.0958, LocationPrecision:'city' };
        const publicSlot = { ...common, slotId:publicId, searchSource:'search_all' };
        const favoriteSlot = { ...common, slotId:privateId, searchSource:'favorites',
          targetUserIds:[userBob] };
        await adminDb.ref(`users/${userAlice}/Favorites/${userBob}`).set(true);
        const canonical = adminDb.ref(`SubRequests/${publicId}`);
        await canonical.set({ BandId:'freelance', CreatorUserId:userAlice,
          Status:'draft', showOnMapView:true });
        await publish({ requestGroupId:'map_visibility_' + variant, slots:[
          { ...publicSlot, showOnMapView:false },
          { ...favoriteSlot, showOnMapView:true },
        ]});

        const publicList = outsider.ref(`publicSubRequests/${publicId}`);
        const favoriteList = recipient.ref(`userSubRequestFeed/${userBob}/${privateId}`);
        const firstPublic = (await assertSucceeds(publicList.get())).val();
        assert.strictEqual(firstPublic.showOnMapView,false);
        assert.strictEqual((await canonical.get()).val().showOnMapView,false);
        assert.strictEqual((await assertSucceeds(favoriteList.get())).val().showOnMapView,true);
        assert.strictEqual((await outsider.ref(`publicSubRequests/${privateId}`).get()).exists(),false);
        assert.strictEqual((await outsider.ref(`userSubRequestFeed/${userCarol}/${privateId}`).get()).exists(),false);
        await assertFails(outsider.ref(`userSubRequestFeed/${userBob}/${privateId}`).get());
        await assertFails(outsider.ref(`SubRequests/${privateId}`).get());
        await assertFails(recipient.ref(`userSubRequestFeed/${userBob}/${privateId}/showOnMapView`).set(false));
        const beforePublications = Object.keys((await adminDb.ref('subRequestPublications').get()).val()).sort();

        await edit(publicId,true);
        const editedPublic = (await assertSucceeds(publicList.get())).val();
        assert.deepStrictEqual(editedPublic,{ ...firstPublic, showOnMapView:true, mapVisibilityRevision:1 });
        await edit(publicId,false);
        assert.strictEqual((await canonical.get()).val().showOnMapView,false);
        assert.strictEqual((await assertSucceeds(publicList.get())).val().showOnMapView,false);
        assert.strictEqual((await adminDb.ref(`creatorSubRequestFeed/${userAlice}/${publicId}`).get()).val().showOnMapView,false);

        await assert.rejects(edit(privateId,false,httpsCallable(clientFunctionsBob,'publishSubRequestGroup')),
          error => error.code === 'functions/permission-denied');
        await assert.rejects(edit(privateId,'false'),error => error.code === 'functions/invalid-argument');
        assert.strictEqual((await assertSucceeds(favoriteList.get())).val().showOnMapView,true);
        await edit(privateId,false);
        assert.strictEqual((await assertSucceeds(favoriteList.get())).val().showOnMapView,false);

        // A retry repairs a stale copy without creating a row for a stranger.
        await adminDb.ref(`userSubRequestFeed/${userBob}/${privateId}`).update({
          showOnMapView:true, mapVisibilityRevision:0,
        });
        await edit(privateId,false);
        const repaired = (await assertSucceeds(favoriteList.get())).val();
        assert.strictEqual(repaired.showOnMapView,false);
        assert.strictEqual(repaired.mapVisibilityRevision,1);
        assert.strictEqual((await outsider.ref(`publicSubRequests/${privateId}`).get()).exists(),false);
        assert.strictEqual((await outsider.ref(`publicMapPinFeed/${privateId}`).get()).exists(),false);
        assert.strictEqual((await outsider.ref(`userSubRequestFeed/${userCarol}/${privateId}`).get()).exists(),false);
        assert.deepStrictEqual(Object.keys((await adminDb.ref('subRequestPublications').get()).val()).sort(),beforePublications);

        await canonical.update({ Status:'closed', status:'closed' });
        await assert.rejects(edit(publicId,true),error => error.code === 'functions/failed-precondition');
        assert.strictEqual((await canonical.get()).val().showOnMapView,false);
        assert.strictEqual((await assertSucceeds(publicList.get())).val().showOnMapView,false);
      } finally {
        await env.cleanup();
      }
    });
  }
});
