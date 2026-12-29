const assert = require('assert');
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const { initializeApp, deleteApp } = require('firebase/app');
const { getAuth, connectAuthEmulator, signInWithCustomToken, createUserWithEmailAndPassword, signInWithEmailAndPassword, signOut } = require('firebase/auth');
const { getDatabase, connectDatabaseEmulator, ref: databaseRef, get: databaseGet, set: databaseSet, update: databaseUpdate } = require('firebase/database');
const { getFunctions, connectFunctionsEmulator, httpsCallable } = require('firebase/functions');
const { manager, authorizeRequest } = require('../membership_authority');

for (const status of [undefined,'active',' ACTIVE ','on_hold','temporarily_off']) {
  it(`authority policy accepts normalized legacy/active-access manager ${status}`, () => {
    assert(manager({Role:' aDmIn ',Status:status}));
  });
}
for (const status of ['inactive','removed','excluded','pending','invited','archived','unknown','']) {
  it(`authority policy rejects manager status ${status}`, () => assert(!manager({Role:'Leader',Status:status})));
}
it('authority policy rejects conflicting legacy role/status aliases', () => {
  assert(!manager({Role:'Leader',role:'Member',Status:'active'}));
  assert(!manager({Role:'Leader',Status:'active',status:'inactive'}));
});

for (const ruleFile of ['database.rules.json','database.transitional.rules.json']) {
 describe(`Membership authority real emulators: ${ruleFile}`, function () {
  this.timeout(120000);
  let env, adminApp, db;
  const clients = {};
  const namespace = 'demo-musicians-test';
  const rulesVariant = ruleFile.includes('transitional') ? 't' : 'f';
  const uid = { leader:'ma_leader',admin:'ma_admin',member:'ma_member',other:'ma_other',target:'ma_target' };
  let seq = 0, band;
  async function call(who, name, data) {
    return (await httpsCallable(clients[who].functions,name)(data)).data;
  }
  async function mutation(who, action, data={}) {
    return call(who,'mutateBandMembership',{action,bandId:band,operationId:`op_${++seq}`,...data});
  }
  async function denied(promise) {
    await assert.rejects(promise, e => ['functions/permission-denied','functions/failed-precondition','functions/invalid-argument','functions/not-found','functions/already-exists'].includes(e.code));
  }
  async function members() { return (await db.ref(`Bands/${band}/Members_band`).get()).val(); }
  function leaderCount(value) { return Object.values(value || {}).filter(m => String(m.Role ?? m.role).trim().toLowerCase()==='leader').length; }
  async function request(overrides={}) {
    const id=`req_${rulesVariant}_${++seq}`;
    await db.ref(`SubRequests/${id}`).set({CreatorUserId:uid.leader,BandId:band,EventId:'event',Status:'published',Role:'Substitute',Responses:{[uid.target]:true},...overrides});
    return id;
  }
  before(async () => {
    process.env.FIREBASE_DATABASE_EMULATOR_HOST='127.0.0.1:9000';
    process.env.FIREBASE_AUTH_EMULATOR_HOST='127.0.0.1:9099';
    const admin=require('firebase-admin');
    adminApp=admin.initializeApp({projectId:namespace,databaseURL:`http://127.0.0.1:9000?ns=${namespace}`},`authority_${ruleFile}`);
    db=adminApp.database();
    for (const id of ['target_leader','target_admin']) {
      try { await adminApp.auth().getUser(id); }
      catch (e) { if (e.code !== 'auth/user-not-found') throw e; await adminApp.auth().createUser({uid:id}); }
    }
    env=await initializeTestEnvironment({projectId:namespace,database:{host:'127.0.0.1',port:9000,rules:fs.readFileSync(path.join(__dirname,'../..',ruleFile),'utf8')}});
    for (const [name,id] of Object.entries(uid)) {
      const app=initializeApp({projectId:namespace,apiKey:'fake-api-key'},`authority_${ruleFile}_${name}`);
      const auth=getAuth(app);connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
      await signInWithCustomToken(auth,await adminApp.auth().createCustomToken(id));
      const functions=getFunctions(app,'europe-west1');connectFunctionsEmulator(functions,'127.0.0.1',5001);
      clients[name]={app,functions};
    }
  });
  beforeEach(async () => {
    band=`authority_band_${rulesVariant}_${++seq}`;
    await db.ref(`Bands/${band}`).set({Name:'Authority band',Members_band:{
      [uid.leader]:{Role:'Leader',Status:'active'},[uid.admin]:{Role:'Admin',Status:'active'},
      [uid.member]:{Role:'Member',Status:'active'}},Events:{event:{createdBy:uid.leader,title:'Event'}}});
    await db.ref(`Bands/authority_other/Members_band/${uid.other}`).set({Role:'Leader',Status:'active'});
  });
  after(async () => {
    for (const client of Object.values(clients)) await deleteApp(client.app);
    if (env) await env.cleanup();
    if (adminApp) await adminApp.delete();
  });
  afterEach(async () => {
    const ids = [band, 'created_' + band];
    await db.ref().update(Object.fromEntries(ids.flatMap(id =>
      ['Bands', 'membershipMutationOperations', 'bandconversations', 'bandSectionConversations']
        .map(root => [root + '/' + id, null]))));
  });

  it('records a private manager approval per band, preserves it on retry and allows withdrawal', async () => {
    const field = 'MapViewPermission';
    const metadata = {Name: 'Map band', [field]: {version: 1}};
    const path = `Bands/${band}/${field}`;
    const read = () => db.ref(path).get().then(s => s.val());
    const publicMember = env.authenticatedContext(uid.member).database();
    const admin = env.authenticatedContext(uid.admin).database();
    await denied(mutation('member', 'metadata', {metadata}));
    await denied(mutation('other', 'metadata', {metadata}));
    for (const value of [true, null, {}, {version: 2}, {version: '1'}, {version: 1, acceptedBy: uid.other}]) {
      await denied(mutation('leader', 'metadata', {metadata: {[field]: value}}));
    }
    assert.equal(await read(), null);
    await mutation('leader', 'create', {bandId: 'created_' + band, metadata});
    assert.equal((await db.ref('Bands/created_' + band + '/' + field + '/acceptedBy').get()).val(), uid.leader);
    assert.equal(await read(), null);
    const args = {metadata, operationId: 'approve'};
    await mutation('admin', 'metadata', args);
    const first = await read();
    assert.equal(first.acceptedBy, uid.admin);
    assert.equal(first.version, 1);
    assert(Number.isSafeInteger(first.acceptedAt));
    await mutation('admin', 'metadata', args);
    await mutation('leader', 'metadata', {metadata: {About:'Legacy edit'}});
    await mutation('leader', 'metadata', {metadata});
    assert.deepEqual(await read(), first);
    assert.equal((await assertSucceeds(publicMember.ref(path + '/version').get())).val(), 1);
    await assertFails(env.authenticatedContext(uid.other).database().ref(path + '/version').get());
    await assertFails(admin.ref(path).get());
    await assertFails(publicMember.ref(path + '/acceptedBy').get());
    await assertFails(admin.ref(path + '/version').set(1));
    await denied(mutation('member', 'metadata', {metadata:{[field]:{version:0}}}));
    await mutation('leader', 'metadata', {metadata:{[field]:{version:0}}});
    await mutation('admin', 'metadata', args);
    assert.equal(await read(), null);
  });

  it('creates mixed legacy and musical members atomically without changing authority', async () => {
    const created = 'created_' + band;
    const args = {
      bandId: created, operationId: 'create_musical', metadata: {Name:'Musical band'},
      initialMembers: [
        {userId: uid.member, role:'Member', musicalRole:'BANDLEADER'},
        {userId: uid.target, role:'Member'},
      ],
    };
    await mutation('leader', 'create', args);
    await mutation('leader', 'create', args);
    const roster = (await db.ref(`Bands/${created}/Members_band`).get()).val();
    assert.strictEqual(roster[uid.leader].Role, 'Leader');
    assert.strictEqual(roster[uid.member].Role, 'Member');
    assert.strictEqual(roster[uid.member].MusicalRole, 'BANDLEADER');
    assert(!Object.hasOwn(roster[uid.target], 'MusicalRole'));
    assert.strictEqual(leaderCount(roster), 1);
    assert(!manager(roster[uid.member]));
    assert.strictEqual((await db.ref(`userBandMembershipIndex/${uid.member}/${created}`).get()).val(), true);
    await assert.rejects(
      mutation('leader', 'create', {...args,
        initialMembers: [{...args.initialMembers[0], musicalRole:'Trumpet'}]}),
      {code:'functions/invalid-argument'},
    );
  });

  it('validates the closed allowlist before create, add or edit writes', async () => {
    const created = 'created_' + band;
    for (const musicalRole of [false, null, '', 'Trumpet '.repeat(15), 'Trumpet\n', 'Trumpet\u200b', 'Custom instrument', 'Leader', 'Admin', 'MOD']) {
      await assert.rejects(mutation('admin','add',{userId:uid.target,musicalRole}), {code:'functions/invalid-argument'});
      await assert.rejects(mutation('leader','musicalRole',{userId:uid.member,musicalRole}), {code:'functions/invalid-argument'});
      await assert.rejects(mutation('leader','create',{
        bandId:created, metadata:{Name:'Rejected'}, initialMembers:[{userId:uid.target,musicalRole}],
      }), {code:'functions/invalid-argument'});
    }
    await assert.rejects(mutation('leader','musicalRole',{userId:uid.member}), {code:'functions/invalid-argument'});
    assert(!(await db.ref(`Bands/${created}`).get()).exists());
    assert(!(await members())[uid.target]);
    assert(!Object.hasOwn((await members())[uid.member], 'MusicalRole'));
  });

  it('edits only MusicalRole as a permitted manager and makes retries safe', async () => {
    await mutation('admin','add',{userId:uid.target,role:'Member'});
    assert(!Object.hasOwn((await members())[uid.target], 'MusicalRole'));
    const args = {userId:uid.target,role:'Member',musicalRole:'Trumpet',operationId:'musical_add'};
    await mutation('admin','add',args);
    await mutation('admin','add',args);
    await mutation('admin','add',{userId:uid.target,role:'Member'});
    assert.strictEqual((await members())[uid.target].MusicalRole, 'Trumpet');
    const before = (await members())[uid.target];
    const path = `Bands/${band}/Members_band/${uid.target}/MusicalRole`;
    for (const actor of ['member','other','target']) {
      await assert.rejects(mutation(actor,'musicalRole',{userId:uid.target,musicalRole:'Vocalist'}),
        {code:'functions/permission-denied'});
    }
    for (const actor of ['leader','admin','target','other']) {
      await assertFails(env.authenticatedContext(uid[actor]).database().ref(path).set('Vocalist'));
    }
    for (const protectedRole of ['leader','other']) {
      if (protectedRole === 'other') await db.ref(`Bands/${band}/Members_band/${uid.other}`).set({Role:'Admin',Status:'active'});
      await assert.rejects(mutation('admin','musicalRole',{userId:uid[protectedRole],musicalRole:'Vocalist'}),
        {code:'functions/permission-denied'});
    }
    const edit = {userId:uid.target,role:'Leader',musicalRole:'BANDLEADER',operationId:'musical_edit'};
    await mutation('admin','musicalRole',edit);
    assert.deepStrictEqual((await members())[uid.target], {...before,MusicalRole:'BANDLEADER'});
    await assert.rejects(mutation('target','musicalRole',{userId:uid.member,musicalRole:'Trumpet'}),
      {code:'functions/permission-denied'});
    await mutation('leader','musicalRole',{userId:uid.target,musicalRole:'Vocalist'});
    await mutation('admin','musicalRole',edit);
    assert.deepStrictEqual((await members())[uid.target], {...before,MusicalRole:'Vocalist'});
    assert.strictEqual(leaderCount(await members()), 1);
  });

  it('does not grant Event manager access or expose musical roles in the public band projection', async () => {
    await mutation('leader','musicalRole',{userId:uid.member,musicalRole:'BANDLEADER'});
    const memberDb = env.authenticatedContext(uid.member).database();
    const leaderDb = env.authenticatedContext(uid.leader).database();
    await assertSucceeds(memberDb.ref(`Bands/${band}/Members_band/${uid.member}/MusicalRole`).get());
    await db.ref(`bandManagerEvents/${band}/event`).set({eventId:'event'});
    await assertFails(memberDb.ref(`bandManagerEvents/${band}/event`).get());
    await assertSucceeds(leaderDb.ref(`bandManagerEvents/${band}/event`).get());
    const {bandProfile} = require('../catalogue_projections');
    const bandData = (await db.ref(`Bands/${band}`).get()).val();
    assert.deepStrictEqual(bandProfile(band, bandData), bandProfile(band, {
      ...bandData,
      Members_band: {...bandData.Members_band, [uid.member]:{Role:'Member',Status:'active'}},
    }));
  });

  for (const [name,value] of [['fabricated Leader',{Role:'Leader',Status:'active'}],['fabricated Admin',{Role:'Admin'}]]) {
    it(`denies ${name} in an existing band`,async()=>assertFails(env.authenticatedContext(uid.other).database().ref(`Bands/${band}/Members_band/${uid.other}`).set(value)));
  }
  for (const role of ['Admin','Leader']) {
    it(`denies Member self promotion to ${role}`,async()=>assertFails(env.authenticatedContext(uid.member).database().ref(`Bands/${band}/Members_band/${uid.member}/Role`).set(role)));
  }
  it('denies self inactive-to-active status',async()=>{
    await db.ref(`Bands/${band}/Members_band/${uid.member}/Status`).set('inactive');
    await assertFails(env.authenticatedContext(uid.member).database().ref(`Bands/${band}/Members_band/${uid.member}/Status`).set('active'));
  });
  it('denies partial update and membership-parent overwrite',async()=>{
    const client=env.authenticatedContext(uid.member).database();
    await assertFails(client.ref(`Bands/${band}/Members_band/${uid.member}`).update({Role:'Admin'}));
    await assertFails(client.ref(`Bands/${band}/Members_band`).set({[uid.member]:{Role:'Leader'}}));
    await assertFails(client.ref(`Bands/${band}`).update({Members_band:{[uid.member]:{Role:'Leader'}}}));
  });
  it('denies client whole-band creation with embedded Leader',async()=>assertFails(env.authenticatedContext(uid.member).database().ref(`Bands/forged_${band}`).set({Members_band:{[uid.member]:{Role:'Leader'}}})));
  it('denies forged index, legacy snapshot and conversation membership',async()=>{
    const client=env.authenticatedContext(uid.member).database();
    for (const p of [`userBandMembershipIndex/${uid.member}/${band}`,`userBandMemberships/${uid.member}/${band}`,`users/${uid.member}/Bands/${band}`,`bandconversations/${band}/members/${uid.member}`]) await assertFails(client.ref(p).set(true));
    await assertFails(client.ref(`users/${uid.member}`).set({Bands:{[band]:{Members_band:{[uid.member]:{Role:'Leader'}}}}}));
  });
  it('preserves owner profile writes and active member messages without granting protected siblings',async()=>{
    const client=env.authenticatedContext(uid.member).database();
    await assertSucceeds(client.ref(`users/${uid.member}/info/DisplayName`).set('Member'));
    await db.ref(`bandconversations/${band}/members/${uid.member}`).set(true);
    await assertSucceeds(client.ref(`bandconversations/${band}/messages/message`).set({SenderId:uid.member,Text:'Hello'}));
  });
  it('reserved object keys and nonexistent targets fail without changing canonical members',async()=>{
    const before=await members();
    for (const userId of ['__proto__','constructor','nonexistent_auth_account']) await denied(mutation('leader','role',{userId,role:'Admin'}));
    assert.deepStrictEqual(await members(),before);
  });
  it('internal account-departure and delete operations are not public mutation actions',async()=>{
    await denied(mutation('leader','departAccount'));
    await denied(mutation('leader','delete'));
    assert.strictEqual(leaderCount(await members()),1);
  });
  it('ordinary Member cannot promote another member through callable',async()=>denied(mutation('member','role',{userId:uid.admin,role:'Member'})));
  it('Admin cannot remove or demote Leader',async()=>{
    await denied(mutation('admin','remove',{userId:uid.leader}));
    await denied(mutation('admin','role',{userId:uid.leader,role:'Member'}));
  });
  it('Admin cannot promote self or transfer ownership',async()=>{
    await denied(mutation('admin','role',{userId:uid.admin,role:'Leader'}));
    await denied(mutation('admin','transfer',{userId:uid.admin}));
  });
  it('Leader and Admin add ordinary members with reconciled discovery/chat/compatibility',async()=>{
    for (const who of ['leader','admin']) {
      const target=`target_${who}`;
      await mutation(who,'add',{userId:target,role:'Member'});
      assert.strictEqual((await members())[target].Role,'Member');
      assert.strictEqual((await db.ref(`userBandMembershipIndex/${target}/${band}`).get()).val(),true);
      assert.strictEqual((await db.ref(`bandconversations/${band}/members/${target}`).get()).val(),true);
      assert.strictEqual((await db.ref(`users/${target}/Bands/${band}`).get()).val(),null);
    }
  });
  it('Leader promotes Member to Admin then demotes to Member',async()=>{
    await mutation('leader','role',{userId:uid.member,role:'Admin'});
    assert.strictEqual((await members())[uid.member].Role,'Admin');
    await mutation('leader','role',{userId:uid.member,role:'Member'});
    assert.strictEqual((await members())[uid.member].Role,'Member');
  });
  it('Leader transfer is atomic and idempotent with exactly one Leader',async()=>{
    const op={userId:uid.member,operationId:'transfer_once'};
    await mutation('leader','transfer',op);
    await mutation('leader','transfer',op);
    const value=await members();assert.strictEqual(leaderCount(value),1);
    assert.strictEqual(value[uid.member].Role,'Leader');assert.strictEqual(value[uid.leader].Role,'Admin');
  });
  it('concurrent transfers cannot create two Leaders',async()=>{
    const result=await Promise.allSettled([mutation('leader','transfer',{userId:uid.member}),mutation('leader','transfer',{userId:uid.admin})]);
    assert.strictEqual(result.filter(x=>x.status==='fulfilled').length,1);
    assert.strictEqual(leaderCount(await members()),1);
  });
  it('band creation creates sole Leader and retries without overwrite',async()=>{
    const id=`created_${band}`;
    const payload={bandId:id,operationId:'create_once',metadata:{Name:'Created band',Members_band:{[uid.other]:{Role:'Leader'}}}};
    await mutation('leader','create',payload);await mutation('leader','create',payload);
    const value=(await db.ref(`Bands/${id}/Members_band`).get()).val();
    assert.strictEqual(leaderCount(value),1);assert.strictEqual(value[uid.leader].Role,'Leader');assert.strictEqual(value[uid.other],undefined);
    await denied(mutation('other','create',{...payload,operationId:'collision'}));
  });
  it('Leader cannot orphan band by self leave; Member may leave',async()=>{
    await denied(mutation('leader','leave'));
    await mutation('member','leave');
    assert.strictEqual((await members())[uid.member],undefined);
    assert.strictEqual(leaderCount(await members()),1);
  });
  it('removal reconciles canonical membership, discovery, conversation and compatibility',async()=>{
    await mutation('leader','remove',{userId:uid.member});
    for (const p of [`Bands/${band}/Members_band/${uid.member}`,`userBandMembershipIndex/${uid.member}/${band}`,`bandconversations/${band}/members/${uid.member}`,`users/${uid.member}/Bands/${band}`]) assert.strictEqual((await db.ref(p).get()).val(),null);
  });
  it('inactive managers cannot mutate or publish',async()=>{
    for (const who of ['leader','admin']) {
      await db.ref(`Bands/${band}/Members_band/${uid[who]}/Status`).set('inactive');
      await denied(mutation(who,'add',{userId:uid.target}));
      await denied(call(who,'publishSubRequestGroup',{bandId:band,requestGroupId:`g_${++seq}`,slots:[{slotId:`s_${seq}`}]}));
    }
  });
  for (const who of ['member','other']) {
    it(`${who} cannot manage staffing for another authority`,async()=>{
      const id=await request();
      await denied(call(who,'assignSubstitute',{subRequestId:id,candidateUserId:uid.target}));
      await denied(call(who,'deleteSubRequest',{subRequestId:id}));
      await denied(call(who,'revokeSubstituteAssignment',{subRequestId:id}));
    });
  }
  it('all management callables reject mismatching client band',async()=>{
    const id=await request({Status:'assigned',AssignedUserId:uid.target});
    for (const name of ['assignSubstitute','revokeSubstituteAssignment','createAgreementConversation','deleteSubRequest']) {
      await denied(call('other',name,{subRequestId:id,bandId:'authority_other',candidateUserId:uid.target,applicantId:uid.target}));
      assert.strictEqual((await db.ref(`SubRequests/${id}/Status`).get()).val(),'assigned');
    }
  });
  it('keeps standalone substitute assignments out of band membership, events and RSVPs', async () => {
    const events = db.ref('Bands/' + band + '/Events');
    const before = (await events.get()).val();
    for (const eventId of ['freelance_event', 'standalone']) {
      const id = await request({EventId:eventId, RequestType:'Substitute', VoicePart:'Bass'});
      const args = {subRequestId:id, candidateUserId:uid.target, bandId:band, eventId};
      await denied(call('leader','assignSubstitute',{...args,eventId:'event'}));
      await denied(call('member','assignSubstitute',args));
      const {conversationId} = await call('leader','assignSubstitute',args);
      assert.strictEqual((await db.ref('SubRequests/' + id + '/AssignedUserId').get()).val(),uid.target);
      const agreement = db.ref('conversations/' + conversationId + '/agreement');
      assert.strictEqual((await agreement.child('bandId').get()).val(),band);
      assert(!(await agreement.child('eventId').get()).exists());
      await call('leader','createAgreementConversation',{subRequestId:id,applicantId:uid.target,bandId:band,eventId});
      assert(!(await agreement.child('eventId').get()).exists());
      assert(!(await members())[uid.target]);
      assert.deepStrictEqual((await events.get()).val(),before);
      await call('leader','revokeSubstituteAssignment',args);
      assert.strictEqual((await agreement.child('status').get()).val(),'assignment_revoked');
      assert.strictEqual((await db.ref('SubRequests/' + id + '/Status').get()).val(),'published');
      assert.deepStrictEqual((await events.get()).val(),before);
    }
  });
  it('keeps manager requests, assignments and revocation on the selected finalized date', async () => {
    const eventPath = 'Bands/' + band + '/Events/event';
    const day = offset => new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
    const first = {id:'early', title:'Opening set', type:'Rehearsal',
      date:day(4), startTime:'09:00', endTime:'10:00', venue:'First Hall', location:'First Street 1'};
    const second = {id:'late', title:'Evening concert', type:'Concert',
      date:day(5), startTime:'19:00', endTime:'21:30', venue:'Main Hall', location:'Second Street 20'};
    await db.ref(eventPath).update({
      isLocked:true, rehearsals:[first, second],
      ScheduleResponses:{early:{[uid.member]:{status:'Yes'}}, late:{[uid.member]:{status:'No'}}},
    });
    const id = 'scheduled_' + band;
    const slot = {
      SubRequestId:id, SlotId:'draft_same', BandId:band, EventId:'event', ScheduleItemId:second.id,
      RequestType:'Substitute', VoicePart:'Trumpet', Date:second.date + 'T00:00:00.000',
      StartTime:second.startTime, EndTime:second.endTime, Location:second.location, venue:second.venue,
      ReplacedMemberId:uid.member, Description:'Bring score', SearchSource:'search_all',
    };
    const publish = (who, overrides = {}) => call(who, 'publishSubRequestGroup', {
      bandId:band, requestGroupId:id, slots:[{...slot, ...overrides}],
    });
    await denied(publish('member'));
    await denied(publish('leader', {ScheduleItemId:'missing'}));
    await denied(publish('leader', {ScheduleItemId:first.id}));
    await db.ref(eventPath + '/rehearsals').set([first, second, second]);
    await denied(publish('leader'));
    await db.ref(eventPath + '/rehearsals').set([first, second]);
    await publish('leader');
    const req = (await db.ref('SubRequests/' + id).get()).val();
    assert.deepStrictEqual([req.ScheduleItemId, req.SlotId, req.EventTitle, req.Location],
      [second.id, id, second.title, second.location]);
    await call('target', 'respondToSubRequest', {subRequestId:id});
    const assign = {subRequestId:id, candidateUserId:uid.target, slotId:'wrong', replacedMemberId:uid.leader};
    await denied(call('member', 'assignSubstitute', assign));
    const {conversationId} = await call('leader', 'assignSubstitute', assign);
    const event = (await db.ref(eventPath).get()).val();
    assert.strictEqual(event.substituteAssignments[id].scheduleItemId, second.id);
    assert.strictEqual(event.substituteAssignments[id].replacedMemberId, uid.member);
    assert(!event.externalInvitees?.[uid.target] && !event.Responses?.[uid.target]);
    assert(!(await db.ref('Bands/' + band + '/Members_band/' + uid.target).get()).exists());
    const agreement = (await db.ref('conversations/' + conversationId + '/agreement').get()).val();
    assert.deepStrictEqual([agreement.scheduleItemId, agreement.eventTitle, agreement.venue, agreement.location],
      [second.id, second.title, second.venue, second.location]);
    const contract = db.ref('conversations/' + conversationId + '/agreement');
    await assert.rejects(call('leader', 'deleteSubRequest', {subRequestId:id}),
      {code:'functions/failed-precondition'});
    const reopened = await call('leader', 'revokeSubstituteAssignment', assign);
    assert.strictEqual(reopened.status, 'published');
    assert.deepStrictEqual((await contract.get()).val(), {...agreement, status:'assignment_revoked'});
    const reassigned = await call('leader', 'assignSubstitute', assign);
    assert.strictEqual(reassigned.conversationId, conversationId);
    assert.strictEqual((await contract.child('status').get()).val(), 'confirmed');
    await db.ref(eventPath + '/rehearsals').set([first]);
    const revoked = await call('leader', 'revokeSubstituteAssignment', assign);
    assert.strictEqual((await contract.child('status').get()).val(), 'assignment_revoked');
    assert.strictEqual(revoked.status, 'closed');
    assert(!(await db.ref(eventPath + '/substituteAssignments/' + id).get()).exists());
  });

  it('still lets a manager cancel an open event request', async () => {
    const id = await request();
    await call('leader', 'deleteSubRequest', {subRequestId:id});
    assert(!(await db.ref('SubRequests/' + id).get()).exists());
  });

  it('takes an own-performance request through assignment, Agreement and removal', async () => {
    const eventPath = 'Bands/' + band + '/Events/event';
    const dateFor = days => new Date(Date.now() + days * 86400000).toISOString().slice(0, 10);
    const first = {id:'first_show', title:'Opening set', type:'Rehearsal',
      date:dateFor(4), startTime:'09:00', endTime:'10:00', location:'First Street 1'};
    const selected = {id:'second_show', title:'Evening concert', type:'Concert',
      date:dateFor(5), startTime:'19:00', endTime:'21:30',
      venue:'Main Hall', location:'Second Street 20'};
    await db.ref().update({
      ['Bands/' + band + '/Members_band/' + uid.member + '/MusicalRole']: 'Trumpet',
      [eventPath + '/rehearsals']: [first, selected],
      [eventPath + '/startDateTime']: dateFor(4) + 'T00:00:00',
    });
    const scope = {bandId:band, eventId:'event', scheduleItemId:selected.id};
    const ownRequest = (who, action, extra = {}) => call(who, 'publishSubRequestGroup',
      {ownEventSubstitute:action, ...scope, ...extra});
    const preview = await ownRequest('member', 'preview');
    assert.strictEqual(preview.title, selected.title);
    assert.strictEqual(preview.date, selected.date);
    await assert.rejects(ownRequest('member', 'publish', {
      stamp:preview.stamp, replacedMemberId:uid.leader,
    }), {code:'functions/invalid-argument'});
    await assert.rejects(ownRequest('member', 'publish', {
      stamp:preview.stamp, scheduleItemId:first.id,
    }), {code:'functions/failed-precondition'});
    await assert.rejects(ownRequest('other', 'preview'), {code:'functions/permission-denied'});
    assert(!(await db.ref('SubRequests/' + preview.requestId).get()).exists());

    await ownRequest('member', 'publish', {stamp:preview.stamp});
    const id = preview.requestId;
    const feedPath = 'creatorSubRequestFeed/' + uid.member + '/' + id;
    const memberDb = env.authenticatedContext(uid.member).database();
    const substituteDb = env.authenticatedContext(uid.target).database();
    const outsiderDb = env.authenticatedContext(uid.other).database();
    const readOwnStatus = async () => (await assertSucceeds(memberDb.ref(feedPath).get())).val();
    const opened = await readOwnStatus();
    assert.deepStrictEqual([opened.subRequestId, opened.creatorUserId, opened.scheduleItemId, opened.status],
      [id, uid.member, selected.id, 'published']);
    await assertFails(substituteDb.ref(feedPath).get());
    await assertFails(memberDb.ref(feedPath + '/status').set('assigned'));

    // Use the canonical optional compensation fields in the synthetic fixture.
    await db.ref('SubRequests/' + id).update({PayAmountMinor:150050, Currency:'SEK'});
    await call('target', 'respondToSubRequest', {subRequestId:id});
    const assign = {subRequestId:id, candidateUserId:uid.target};
    await assert.rejects(call('member', 'assignSubstitute', assign),
      {code:'functions/permission-denied'});
    const {conversationId} = await call('leader', 'assignSubstitute', assign);
    const assigned = await readOwnStatus();
    assert.deepStrictEqual([assigned.scheduleItemId, assigned.status], [selected.id, 'assigned']);
    const conversation = 'conversations/' + conversationId;
    const saved = (await assertSucceeds(substituteDb.ref(conversation + '/agreement').get())).val();
    assert.deepStrictEqual(
      [saved.scheduleItemId, saved.eventTitle, saved.date, saved.startTime, saved.endTime,
        saved.venue, saved.location, saved.payAmountMinor, saved.currency],
      [selected.id, selected.title, selected.date, selected.startTime, selected.endTime,
        selected.venue, selected.location, 150050, 'SEK']);
    assert.strictEqual((await call('leader', 'createAgreementConversation', {
      subRequestId:id, applicantId:uid.target,
    })).conversationId, conversationId);
    await assertFails(outsiderDb.ref(conversation).get());
    await assertFails(substituteDb.ref(eventPath).get());
    const event = (await db.ref(eventPath).get()).val();
    assert.strictEqual(event.substituteAssignments[id].scheduleItemId, selected.id);
    assert(!event.externalInvitees?.[uid.target]);
    assert(!event.responses?.[uid.target]);
    assert(!(await db.ref('Bands/' + band + '/Members_band/' + uid.target).get()).exists());

    await db.ref(eventPath + '/rehearsals').set([first]);
    const revoked = await call('leader', 'revokeSubstituteAssignment', assign);
    assert.strictEqual(revoked.status, 'closed');
    assert.strictEqual((await readOwnStatus()).status, 'closed');
    assert(!(await db.ref(eventPath + '/substituteAssignments/' + id).get()).exists());
    assert(!(await db.ref('publicSubRequests/' + id).get()).exists());
    assert(!(await db.ref('userSubRequestFeed/' + uid.target + '/' + id).get()).exists());
  });

  it('missing and conflicting canonical band identity fail closed',async()=>{
    for (const record of [{BandId:null},{bandId:'authority_other'}]) {
      const id=await request(record);
      await denied(call('leader','deleteSubRequest',{subRequestId:id}));
    }
  });
  it('canonical exact creator retains allowed assign/agreement/revoke retries with one agreement',async()=>{
    const id=await request({CreatorUserId:uid.member,BandId:'freelance',EventId:null});
    const payload={subRequestId:id,candidateUserId:uid.target};
    await call('member','assignSubstitute',payload);
    async function assignmentNotifications() {
      const routes = (await db.ref('notificationRoutesV2/' + uid.target).get()).val() || {};
      return Object.keys(routes).filter(key =>
        routes[key].type === 'gig_finalized' && routes[key].subRequestId === id).sort();
    }
    const beforeIds = await assignmentNotifications();
    assert.strictEqual(beforeIds.length, 1);
    await call('member','assignSubstitute',payload);
    assert.deepStrictEqual(await assignmentNotifications(), beforeIds);
    const feed = (await db.ref('notificationFeedV2/' + uid.target + '/' + beforeIds[0]).get()).val();
    assert.strictEqual(feed.type, 'gig_finalized');
    const a=await call('member','createAgreementConversation',{subRequestId:id,applicantId:uid.target});
    const b=await call('member','createAgreementConversation',{subRequestId:id,applicantId:uid.target});
    assert.strictEqual(a.conversationId,b.conversationId);
    const conversations=(await db.ref('conversations').get()).val()||{};
    assert.strictEqual(Object.values(conversations).filter(c=>(c.Agreement?.SubRequestId ?? c.Agreement?.subRequestId)===id).length,1);
    await call('member','revokeSubstituteAssignment',{subRequestId:id});
    await call('member','revokeSubstituteAssignment',{subRequestId:id});
    assert.strictEqual((await db.ref(`SubRequests/${id}/Status`).get()).val(),'published');
  });
  for (const status of ['active','inactive']) {
    it(`former Leader creator now ${status} Member cannot manage band requests or write partial results`,async()=>{
      const id=await request();
      await db.ref(`Bands/${band}/Members_band/${uid.leader}`).set({Role:'Member',Status:status});
      await db.ref(`Bands/${band}/Members_band/${uid.admin}/Role`).set('Leader');
      const before=(await db.ref(`SubRequests/${id}`).get()).val();
      const roster=await members();
      const conversations=(await db.ref('conversations').get()).val();
      for (const name of ['assignSubstitute','revokeSubstituteAssignment','createAgreementConversation','deleteSubRequest']) {
        await denied(call('leader',name,{subRequestId:id,candidateUserId:uid.target,applicantId:uid.target}));
      }
      for (const supplied of [undefined,'freelance',band]) {
        await denied(call('leader','publishSubRequestGroup',{bandId:supplied,requestGroupId:`g_${id}`,slots:[{slotId:id,subRequestId:id}]}));
      }
      assert.deepStrictEqual((await db.ref(`SubRequests/${id}`).get()).val(),before);
      assert.deepStrictEqual(await members(),roster);
      assert.deepStrictEqual((await db.ref('conversations').get()).val(),conversations);
    });
  }
  it('retry ledger rejects injection, oversized IDs and changed payload; stays private and bounded',async()=>{
    for(const operationId of ['x/y','x.y','x#y','x$y','x[y','x]y','x'.repeat(129)]) {
      await denied(mutation('leader','metadata',{operationId,metadata:{Name:'Invalid'}}));
    }
    await mutation('leader','metadata',{operationId:'same_id',metadata:{Name:'Same'}});
    await mutation('leader','metadata',{operationId:'same_id',metadata:{Name:'Same'}});
    await denied(mutation('leader','metadata',{operationId:'same_id',metadata:{Name:'Different'}}));
    await denied(mutation('leader','metadata',{operationId:'same_id',metadata:{Name:'Same'},nickname:'Changed'}));
    const ledger=`membershipMutationOperations/${band}`;
    for(const who of ['leader','member','other']) {
      const client=env.authenticatedContext(uid[who]).database();
      await assertFails(client.ref(ledger).get());
      await assertFails(client.ref(ledger).set({forged:true}));
    }
    for(let i=0;i<66;i++) await mutation('leader','metadata',{operationId:`bounded_${i}`,metadata:{Name:`Bounded ${i}`}});
    const privateLedger=(await db.ref(ledger).get()).val();
    const receipts=(await db.ref(`Bands/${band}/_membershipOperations`).get()).val();
    assert.strictEqual(Object.keys(privateLedger).length,64);
    assert.strictEqual(Object.keys(receipts).length,64);
    assert(Object.values(privateLedger).every(r=>Object.keys(r).sort().join(',')==='fingerprint,timestamp' && /^[a-f0-9]{64}$/.test(r.fingerprint)));
    assert(Object.values(receipts).every(r=>typeof r==='number'));
    await denied(mutation('member','metadata',{operationId:'outsider',metadata:{Name:'No'}}));
    assert.strictEqual(Object.keys((await db.ref(ledger).get()).val()).length,64);
  });
  it('production registration/profile write shapes survive rules and auth reload without protected siblings',async()=>{
    const app=initializeApp({projectId:namespace,apiKey:'fake-api-key'},`registration_${ruleFile}`);
    const auth=getAuth(app);connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
    const email=`profile_${ruleFile.replace(/\W/g,'')}_${Date.now()}@example.test`,password='ProfilePass123!';
    try {
      const credential=await createUserWithEmailAndPassword(auth,email,password);
      const id=credential.user.uid;
      // Use the same real Auth session for production-shaped RTDB writes and reload.
      const realDb=getDatabase(app,`https://${namespace}.firebaseio.com`);
      connectDatabaseEmulator(realDb,'127.0.0.1',9000);
      const client={ref:(path='')=>{
        const reference=path ? databaseRef(realDb,path) : databaseRef(realDb);
        return {set:value=>databaseSet(reference,value),update:value=>databaseUpdate(reference,value),get:()=>databaseGet(reference)};
      }};
      const fields={DisplayName:'New Musician',Email:email,Level:'A = PRO',About:'About',Instruments:['Guitar','Piano'],Styles:['Jazz'],Genres:['Rock'],Contact:email,History:'History',Projects:'Projects',ProfilePictureUrl:'',SpotifyUrl:'',YoutubeUrl:'',AudioSnippetUrl:'',CollabRoles:['Musician'],CollabRemote:true,CollabBio:'Bio',MainInstrument:'Guitar',UserType:'Musician',Nickname:'Nick'};
      const updates={};
      for(const [k,v] of Object.entries(fields)) {
        updates[`users/${id}/info/${k}`]=v;
        if(['UserType','Nickname','DisplayName'].includes(k))updates[`users/${id}/${k}`]=v;
      }
      await assertSucceeds(client.ref().update(updates));
      await assertFails(client.ref(`users/${id}/info/Location`).set('Stockholm'));
      await assertSucceeds(client.ref().update({[`users/${id}/info/MainInstrument`]:'Piano',[`users/${id}/info/Instruments`]:['Piano','Guitar','Vocals'],[`users/${id}/info/Genres`]:['Jazz']}));
      await assertFails(client.ref(`users/${id}/info/PushToken`).set('local-test-token'));
      for(const [p,v] of [['Favorites/target',true],['metrics/buttonClicks/profile',2],['PublicEvents/event',{Title:'Public event'}]]) await assertSucceeds(client.ref(`users/${id}/${p}`).set(v));
      await assertFails(client.ref(`users/${id}/Bands/forged`).set({Role:'Leader'}));
      await assertFails(client.ref().update({[`users/${id}/info/DisplayName`]:'Atomic forbidden',[`users/${id}/Bands/forged`]:true}));
      assert.strictEqual((await client.ref(`users/${id}/info/DisplayName`).get()).val(),'New Musician');
      const outsider=env.authenticatedContext(uid.other).database();
      for(const p of ['info/MainInstrument','info/Instruments','info/Genres','info/DisplayName','info/PushToken','Nickname','DisplayName','Favorites/target','metrics/buttonClicks/profile','PublicEvents/event']) await assertFails(outsider.ref(`users/${id}/${p}`).set('forged'));
      await signOut(auth);await signInWithEmailAndPassword(auth,email,password);
      assert.strictEqual(auth.currentUser.uid,id);
      await assertFails(client.ref(`users/${id}`).get());
      await assertFails(client.ref(`users/${id}/info`).get());
      await assertFails(client.ref(`users/${id}/info/PushToken`).get());
      const [instrument,instruments,genres]=await Promise.all(
        ['MainInstrument','Instruments','Genres'].map(key=>client.ref(`users/${id}/info/${key}`).get()));
      assert.strictEqual(instrument.val(),'Piano');
      assert.deepStrictEqual(instruments.val(),['Piano','Guitar','Vocals']);
      assert.deepStrictEqual(genres.val(),['Jazz']);
    } finally { await deleteApp(app); }
  });
  it('account deletion end-to-end owns auth identity, safely retries interrupted RTDB work and removes Auth',async()=>{
    const app=initializeApp({projectId:namespace,apiKey:'fake-api-key'},`delete_e2e_${ruleFile}`);
    const auth=getAuth(app);connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
    const email=`delete_${ruleFile.replace(/\W/g,'')}_${Date.now()}@example.test`,password='DeletePass123!';
    try {
      const functions=getFunctions(app,'europe-west1');connectFunctionsEmulator(functions,'127.0.0.1',5001);
      const invoke=data=>httpsCallable(functions,'deleteUserAccount')(data);
      await assert.rejects(invoke({}),e=>e.code==='functions/unauthenticated');
      const credential=await createUserWithEmailAndPassword(auth,email,password),id=credential.user.uid;
      await denied(invoke({userId:uid.member}));
      assert((await adminApp.auth().getUser(uid.member)).uid===uid.member);
      const owned=`deletion_${band}`;
      await db.ref(`Bands/${owned}`).set({Name:'Deletion',Members_band:{[id]:{Role:'Leader',Status:'active'},[uid.admin]:{Role:'Admin',Status:'active'}}});
      await db.ref().update({[`userBandMembershipIndex/${id}/${owned}`]:true,[`users/${id}/Bands/${owned}`]:{Name:'Deletion'},[`users/${id}/info`]:{DisplayName:'Delete me'},[`bandconversations/${owned}/members/${id}`]:true,[`userNotifications/${id}/n`]:{text:'Historical notice'},[`notificationFeedV2/${id}/n`]:{type:'direct_message'},[`notificationRoutesV2/${id}/n`]:{type:'direct_message'},[`notificationFeedSignals/${id}`]:'signal',[`userSubRequestFeed/${id}/r`]:true,[`creatorSubRequestGroups/${id}/g`]:true,[`userConversations/${id}/c`]:true});
      await db.ref(`SubRequests/retained_${owned}`).set({CreatorUserId:id,BandId:owned,Status:'published'});
      await db.ref(`SubRequests/freelance_${owned}`).set({CreatorUserId:id,BandId:'freelance',Status:'published'});
      // Simulate interruption after the canonical departure succeeded but before account deletion.
      await require('../membership_authority').mutate(db,id,{action:'departAccount',bandId:owned,operationId:'delete_account'});
      const first=(await db.ref(`Bands/${owned}/Members_band`).get()).val();assert.strictEqual(first[uid.admin].Role,'Leader');
      await db.ref().update({[`userBandMembershipIndex/${id}/${owned}`]:true,[`users/${id}/Bands/${owned}`]:{Name:'Interrupted projection'},[`bandconversations/${owned}/members/${id}`]:true});
      await invoke({});
      assert.strictEqual((await db.ref(`Bands/${owned}/Members_band/${id}`).get()).val(),null);
      for(const p of [`users/${id}`,`userBandMembershipIndex/${id}`,`bandconversations/${owned}/members/${id}`,`notificationFeedV2/${id}`,`notificationRoutesV2/${id}`,`notificationFeedSignals/${id}`,`userSubRequestFeed/${id}`,`creatorSubRequestGroups/${id}`,`userConversations/${id}`]) assert.strictEqual((await db.ref(p).get()).val(),null);
      assert.deepStrictEqual((await db.ref(`userNotifications/${id}/n`).get()).val(),{text:'Historical notice'});
      assert.strictEqual((await db.ref(`SubRequests/retained_${owned}/Status`).get()).val(),'published');
      assert.strictEqual((await db.ref(`SubRequests/freelance_${owned}`).get()).val(),null);
      await assert.rejects(adminApp.auth().getUser(id),e=>e.code==='auth/user-not-found');
      await signOut(auth);await assert.rejects(signInWithEmailAndPassword(auth,email,password));
      const second=await createUserWithEmailAndPassword(auth,`sole_${email}`,password),sole=second.user.uid;
      const soleBand=`sole_${owned}`;
      await db.ref(`Bands/${soleBand}`).set({Name:'Sole',Members_band:{[sole]:{Role:'Leader',Status:'active'},[uid.member]:{Role:'Member',Status:'inactive'}}});
      await db.ref(`userBandMembershipIndex/${sole}/${soleBand}`).set(true);
      await denied(invoke({})); // No active successor: no false success, no Auth deletion.
      assert.strictEqual((await adminApp.auth().getUser(sole)).uid,sole);
      assert.strictEqual((await db.ref(`Bands/${soleBand}/Members_band/${sole}/Role`).get()).val(),'Leader');
      await db.ref(`Bands/${soleBand}/Members_band/${uid.member}`).remove();
      await invoke({});
      assert.strictEqual((await db.ref(`Bands/${soleBand}`).get()).val(),null);
      await assert.rejects(adminApp.auth().getUser(sole),e=>e.code==='auth/user-not-found');
      await signOut(auth);
      const finalAttempt=await createUserWithEmailAndPassword(auth,`partial_${email}`,password);
      // RTDB stage already completed; retry still deletes the remaining Auth account.
      await invoke({});
      await assert.rejects(adminApp.auth().getUser(finalAttempt.user.uid),e=>e.code==='auth/user-not-found');
    } finally { await deleteApp(app); }
  });
  it('inactive managers are denied assign, revoke, agreement and deletion for an exact band request',async()=>{
    const id=await request({CreatorUserId:uid.member,Status:'assigned',AssignedUserId:uid.target});
    for (const who of ['leader','admin']) {
      await db.ref(`Bands/${band}/Members_band/${uid[who]}/Status`).set('inactive');
      for (const name of ['assignSubstitute','revokeSubstituteAssignment','createAgreementConversation','deleteSubRequest']) {
        await denied(call(who,name,{subRequestId:id,candidateUserId:uid.target,applicantId:uid.target}));
      }
    }
    assert.strictEqual((await db.ref(`SubRequests/${id}/Status`).get()).val(),'assigned');
  });
  it('republishing another canonical owning band is denied before overwrite',async()=>{
    const id=await request();
    await denied(call('other','publishSubRequestGroup',{bandId:'authority_other',requestGroupId:`cross_${band}`,slots:[{subRequestId:id,slotId:id}]}));
    assert.strictEqual((await db.ref(`SubRequests/${id}/BandId`).get()).val(),band);
  });
  it('unavailable candidate is rejected before canonical assignment or membership changes',async()=>{
    const id=await request({Responses:{missing_candidate:true}});
    await denied(call('leader','assignSubstitute',{subRequestId:id,candidateUserId:'missing_candidate'}));
    assert.strictEqual((await db.ref(`SubRequests/${id}/Status`).get()).val(),'published');
    assert.strictEqual((await db.ref(`Bands/${band}/Members_band/missing_candidate`).get()).val(),null);
  });
  it('normalized legacy manager role/status retains publication authority',async()=>{
    await db.ref(`Bands/${band}/Members_band/${uid.admin}`).set({role:' aDmIn '});
    const result=await call('admin','publishSubRequestGroup',{bandId:band,requestGroupId:`${band}_group_${++seq}`,slots:[{slotId:`${band}_slot_${seq}`,eventId:'event'}]});
    assert.strictEqual(result.success,true);
  });
  it('only active Leader deletes a band and deletion clears derived membership indexes',async()=>{
    await denied(call('admin','deleteBand',{bandId:band}));
    await call('leader','deleteBand',{bandId:band});
    await call('leader','deleteBand',{bandId:band});
    assert.strictEqual((await db.ref(`Bands/${band}`).get()).val(),null);
    for (const id of [uid.leader,uid.admin,uid.member]) assert.strictEqual((await db.ref(`userBandMembershipIndex/${id}/${band}`).get()).val(),null);
  });
  it('own account deletion transfers leadership atomically to an active successor',async()=>{
    // A deleted Auth identity is permanent. Give each rule variant its own
    // destructive fixture instead of reusing a shared leader UID.
    const account = 'ma_delete_leader_' + rulesVariant;
    const app = initializeApp({ projectId: namespace, apiKey: 'fake-api-key' }, account);
    try {
      const auth = getAuth(app);
      connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true });
      await signInWithCustomToken(auth, await adminApp.auth().createCustomToken(account));
      await db.ref(`Bands/${band}/Members_band`).update({
        [uid.leader]: null, [account]: { Role: 'Leader', Status: 'active' },
      });
      let indexed=false;
      for(let attempt=0;attempt<100;attempt++){
        indexed=(await db.ref(`userBandMembershipIndex/${account}/${band}`).get()).exists();
        if(indexed)break;
        await new Promise(resolve=>setTimeout(resolve,100));
      }
      assert(indexed,'Membership index trigger did not converge');
      const functions = getFunctions(app, 'europe-west1');
      connectFunctionsEmulator(functions, '127.0.0.1', 5001);
      await httpsCallable(functions, 'deleteUserAccount')({});
      const value=await members();
      assert.strictEqual(value[account],undefined);assert.strictEqual(leaderCount(value),1);
      assert.strictEqual(value[uid.admin].Role,'Leader');
      assert.strictEqual((await db.ref(`userBandMembershipIndex/${account}`).get()).val(),null);
      assert.strictEqual((await db.ref(`userBandMembershipIndex/${account}/${band}`).get()).val(),null);
    } finally {
      await deleteApp(app);
    }
  });

 });
}

// No Functions binding in these namespaces: triggers cannot mask stale grants.
for (const file of ['database.rules.json','database.transitional.rules.json']) {
 describe(`Canonical chat membership rules: ${file}`,function(){
  this.timeout(20000);let env;
  before(async()=>{env=await initializeTestEnvironment({projectId:`demo-chat-authority-${file.includes('transitional')?'t':'f'}`,database:{host:'127.0.0.1',port:9000,rules:fs.readFileSync(path.join(__dirname,'../..',file),'utf8')}});});
  after(async()=>{if(env)await env.cleanup();});
  for(const status of [null,' ACTIVE ','on_hold','temporarily_off','inactive','removed','pending']) {
   it(`canonical status ${status} controls chat despite a stale true projection`,async()=>{
    await env.withSecurityRulesDisabled(async ctx=>{
      await ctx.database().ref('Bands/b/Members_band/u').set({Role:'Member',...(status==null?{}:{Status:status})});
      await ctx.database().ref('bandconversations/b/members/u').set(true);
      await ctx.database().ref('bandconversations/b/messages/m').remove();
    });
    const write=env.authenticatedContext('u').database().ref('bandconversations/b/messages/m').set({SenderId:'u',Text:'Hello'});
    if(['inactive','removed','pending'].includes(status))await assertFails(write);else await assertSucceeds(write);
   });
  }
  it('missing canonical membership cannot use a true conversation projection',async()=>{
    await env.withSecurityRulesDisabled(async ctx=>{await ctx.database().ref('Bands/b/Members_band/u').remove();await ctx.database().ref('bandconversations/b/members/u').set(true);});
    await assertFails(env.authenticatedContext('u').database().ref('bandconversations/b/messages/missing').set({SenderId:'u',Text:'No'}));
  });
 });
}
