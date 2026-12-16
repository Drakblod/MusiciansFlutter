'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const admin=require('firebase-admin');
const {initializeTestEnvironment,assertFails,assertSucceeds}=require('@firebase/rules-unit-testing');
const {initializeApp,deleteApp}=require('firebase/app');
const {getAuth,connectAuthEmulator,createUserWithEmailAndPassword,signOut,signInWithEmailAndPassword}=require('firebase/auth');
const {getDatabase,connectDatabaseEmulator,ref,get,update}=require('firebase/database');
const {getFunctions,connectFunctionsEmulator,httpsCallable}=require('firebase/functions');

for(const ruleFile of ['database.rules.json','database.transitional.rules.json']){
 describe(`CLEAN-SCHEMA-PRIVACY-CUTOVER-01 ${ruleFile}`,function(){
  this.timeout(180000);
  const projectId='demo-musicians-test',tag=ruleFile.includes('transitional')?'t':'f';
  const band=`clean_band_${tag}`,request=`clean_request_${tag}`;
  let env,app,db;const clients=[];const ids={};
  const client=uid=>env.authenticatedContext(uid).database();
  async function call(who,name,data){return (await httpsCallable(clients[who].functions,name)(data)).data;}
  async function waitFor(p,test){
    for(let i=0;i<200;i++){const v=(await db.ref(p).get()).val();if(test(v))return v;await new Promise(r=>setTimeout(r,100));}
    throw new Error(`Projection did not converge: ${p}`);
  }
  before(async()=>{
    app=admin.initializeApp({projectId,databaseURL:`http://127.0.0.1:9000?ns=${projectId}`},`clean_schema_${tag}`);db=app.database();
    env=await initializeTestEnvironment({projectId,database:{host:'127.0.0.1',port:9000,
      rules:fs.readFileSync(path.join(__dirname,'../..',ruleFile),'utf8')}});
    for(const role of ['leader','member','applicant','outsider']){
      const a=initializeApp({projectId,apiKey:'fake-api-key'},`clean_${tag}_${role}`);
      const auth=getAuth(a);connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
      const credential=await createUserWithEmailAndPassword(auth,`clean_${tag}_${role}_${Date.now()}@example.test`,'local-test-password');
      const functions=getFunctions(a,'europe-west1');connectFunctionsEmulator(functions,'127.0.0.1',5001);
      const database=getDatabase(a,`https://${projectId}.firebaseio.com`);connectDatabaseEmulator(database,'127.0.0.1',9000);
      clients[role]={app:a,functions,auth,database,email:credential.user.email};ids[role]=credential.user.uid;
    }
  });
  after(async()=>{for(const c of Object.values(clients))await deleteApp(c.app);await env.cleanup();await app.delete();});

  it('bootstraps new accounts, sole Leader, member, Event, response, assignment and Agreement without legacy copies',async()=>{
    assert.equal((await db.ref(`Bands/${band}`).get()).exists(),false);
    for(const [role,uid] of Object.entries(ids)){
      assert.equal((await db.ref(`users/${uid}`).get()).exists(),false);
      const {database,email}=clients[role];
      await assertSucceeds(update(ref(database,`users/${uid}/info`),
        {DisplayName:'New musician',Email:email,MainInstrument:'Guitar'}));
      await waitFor(`publicUserProfiles/${uid}`,v=>v?.DisplayName==='New musician');
      const profile=(await client(ids.outsider).ref(`publicUserProfiles/${uid}`).get()).val();
      assert(!JSON.stringify(profile).includes(email));
    }
    await call('leader','mutateBandMembership',{action:'create',bandId:band,operationId:'create',metadata:{Name:'New Band'}});
    let members=(await db.ref(`Bands/${band}/Members_band`).get()).val();
    assert.deepEqual(Object.keys(members),[ids.leader]);assert.equal(members[ids.leader].Role,'Leader');
    await call('leader','mutateBandMembership',{action:'add',bandId:band,operationId:'add',userId:ids.member,role:'Member'});
    await waitFor(`publicBandProfiles/${band}`,v=>v?.Name==='New Band'&&v?.activeMemberCount===2);
    await assertSucceeds(client(ids.outsider).ref(`publicBandProfiles/${band}`).get());
    await call('leader','mutateBandEvent',{action:'save',bandId:band,eventId:'event',event:{title:'Private concert',startDateTime:'2027-12-01T18:00:00Z',description:'Participant instructions'}});
    await waitFor(`bandMemberEvents/${band}/event`,v=>v?.title==='Private concert');
    await assertSucceeds(client(ids.member).ref(`Bands/${band}/Events/event/Responses/${ids.member}`).set({status:'YES',timestamp:'2027-01-01T00:00:00Z'}));
    await waitFor(`userEventReadModels/${ids.member}/${band}/event`,v=>v?.Responses?.[ids.member]?.status==='YES');
    const participant=clients.member;
    const projected=ref(participant.database,`userEventReadModels/${ids.member}/${band}/event`);
    await assertSucceeds(get(projected));
    await signOut(participant.auth);
    await assertFails(get(projected));
    await signInWithEmailAndPassword(participant.auth,participant.email,'local-test-password');
    assert.equal((await assertSucceeds(get(projected))).val().Responses[ids.member].status,'YES');
    await call('leader','publishSubRequestGroup',{bandId:band,requestGroupId:`group_${tag}`,slots:[{subRequestId:request,slotId:request,eventId:'event',voicePart:'Guitar',searchSource:'search_all',date:'2027-12-01'}]});
    await call('applicant','respondToSubRequest',{subRequestId:request});
    assert.equal((await db.ref(`SubRequests/${request}/Responses/${ids.applicant}`).get()).exists(),true);
    const result=await call('leader','assignSubstitute',{subRequestId:request,candidateUserId:ids.applicant});
    let agreementId;
    for (const [role, counterpart] of [['leader', 'applicant'], ['applicant', 'leader']]) {
      const database = clients[role].database;
      const inbox = (await assertSucceeds(get(ref(database, `userConversations/${ids[role]}`)))).val();
      const entries = Object.entries(inbox || {}).filter(([, thread]) => thread.conversationType === 'agreement');
      assert.equal(entries.length, 1, `${role} has exactly one Agreement in their inbox`);
      const [[id, thread]] = entries;
      agreementId ??= id;
      assert.equal(id, agreementId, 'Both parties open the same Agreement');
      assert.equal(thread.otherUserId, ids[counterpart]);
      const conversation = (await assertSucceeds(get(ref(database, `conversations/${id}`)))).val();
      const agreement = conversation?.Agreement ?? conversation?.agreement;
      assert.equal(agreement?.SubRequestId ?? agreement?.subRequestId, request);
      await assertSucceeds(get(ref(database, `conversations/${id}/messages`)));
    }
    await assertFails(get(ref(clients.outsider.database, `conversations/${agreementId}`)));
    await assertFails(get(ref(clients.outsider.database, `conversations/${agreementId}/messages`)));
    for(const uid of Object.values(ids))for(const root of ['Bands','SubRequests','Agreements'])
      assert.equal((await db.ref(`users/${uid}/${root}`).get()).exists(),false,`legacy users/${root}`);
    for(const root of ['SubRequestResponses','Agreements','PublishedSubRequests','Notifications'])
      assert.equal((await db.ref(`BandEvents/${root}/${request}`).get()).exists(),false);
    assert(result);
  });

  it('creates scheduled Events and optional chats together without client room writes',async()=>{
    const first={id:'first',title:'Soundcheck',date:'2027-12-01',startTime:'18:00',endTime:'19:00',
      location:'Testgatan 12, Stockholm',venue:'Demo Hall',description:'Use the stage entrance.'};
    const second={id:'second',title:'Second show',date:'2027-12-02',startTime:'20:00',endTime:'21:00',
      location:'Demovägen 34, Uppsala',description:'Use the side entrance.'};
    const save=(eventId,rehearsals,options={})=>({
      action:'save',bandId:band,eventId,...options,
      event:{title:'Tour rehearsal',startDateTime:'2027-12-01T00:00:00',rehearsals},
    });
    const events=db.ref(`Bands/${band}/Events`);
    const rooms=db.ref(`Bands/${band}/eventRooms`);
    const noChat=save('without_chat',[first]);
    await call('leader','mutateBandEvent',noChat);
    assert.equal((await events.child('without_chat/temporaryRoomId').get()).exists(),false);

    await assertFails(client(ids.leader).ref(`Bands/${band}/eventRooms/direct-write`).set({eventId:'without_chat'}));
    for (const [eventId,slots] of [['one_with_chat',[first]],['two_with_chat',[first,second]]]) {
      const request=save(eventId,slots,{createEventChat:true});
      const result=await call('leader','mutateBandEvent',request);
      assert.deepEqual(result,{success:true,eventId});
      const saved=(await events.child(eventId).get()).val();
      assert.deepEqual(saved.rehearsals,slots);
      const room=(await rooms.child(saved.temporaryRoomId).get()).val();
      assert.deepEqual(room,{eventId,bandId:band,name:'Tour rehearsal Chat',createdAt:saved.createdAt,
        createdBy:ids.leader,isTemporary:true,isClosed:false,members:{[ids.leader]:'leader'}});
      const model=`bandManagerEvents/${band}/${eventId}`;
      await waitFor(model,v=>v?.temporaryRoomId===saved.temporaryRoomId);
      assert.deepEqual((await client(ids.leader).ref(model).get()).val().rehearsals,slots);
      await assertFails(client(ids.member).ref(model).get());
      await assertFails(client(ids.outsider).ref(`bandMemberEvents/${band}/${eventId}`).get());
      const response={status:'YES',timestamp:'2027-01-01T00:00:00Z'};
      await assertSucceeds(client(ids.member).ref(
        `Bands/${band}/Events/${eventId}/Responses/${ids.member}`).set(response));

      // The first save was committed, but its response never reached the form.
      await call('leader','mutateBandEvent',request);
      const retried=(await events.child(eventId).get()).val();
      assert.equal(retried.temporaryRoomId,saved.temporaryRoomId);
      assert.equal(retried.createdAt,saved.createdAt);
      assert.deepEqual(retried.Responses[ids.member],response);
      assert.deepEqual((await rooms.child(saved.temporaryRoomId).get()).val(),room);
    }

    for (const role of ['member','outsider']){
      const eventId=`rejected_${role}`;
      await assert.rejects(call(role,'mutateBandEvent',save(eventId,[first,second],{createEventChat:true})),
        error=>error.code==='functions/permission-denied');
      assert.equal((await events.child(eventId).get()).exists(),false);
    }
    await assert.rejects(call('leader','mutateBandEvent',save('invalid_chat',[first],{createEventChat:'true'})),
      error=>error.code==='functions/invalid-argument');
    assert.equal((await events.child('invalid_chat').get()).exists(),false);
    assert.equal((await rooms.get()).numChildren(),2);
  });

  it('records Yes only for the included creator of a new Event with RSVP',async()=>{
    const rsvp=require('../event_readiness');
    const start=new Date(Date.now()+7*86400000).toISOString();
    const end=new Date(Date.now()+7*86400000+2*3600000).toISOString();
    const event={title:'Automatic creator RSVP',startDateTime:start,endDateTime:end,requireResponse:true};
    const save=(eventId,overrides={},createEventChat=false)=>call('leader','mutateBandEvent',{
      action:'save',bandId:band,eventId,createEventChat,event:{...event,...overrides},
    });
    const pathFor=eventId=>'Bands/'+band+'/Events/'+eventId;
    const read=async eventId=>(await db.ref(pathFor(eventId)).get()).val();
    const perform=id=>({id,date:start.slice(0,10),startTime:'18:00',endTime:'20:00'});
    const members=(await db.ref('Bands/'+band+'/Members_band').get()).val();

    for(const [eventId,idsForSchedule] of [
      ['creator_single',[]],['creator_one_part',['one']],['creator_two_parts',['first','second']],
    ]){
      await save(eventId,{
        rehearsals:idsForSchedule.map(perform),
        createdBy:ids.member,
        Responses:{[ids.member]:{status:'YES',timestamp:start}},
        ScheduleResponses:{one:{[ids.member]:{status:'YES',timestamp:start}}},
      },eventId==='creator_two_parts');
      const saved=await read(eventId);
      assert.equal(saved.createdBy,ids.leader);
      const response={status:'YES',timestamp:new Date(saved.createdAt).toISOString()};
      assert.deepEqual(saved.Responses,{[ids.leader]:response});
      if(idsForSchedule.length){
        assert.deepEqual(saved.ScheduleResponses,
          Object.fromEntries(idsForSchedule.map(id=>[id,{[ids.leader]:response}])));
      }else assert.equal(saved.ScheduleResponses,undefined);
      assert.equal(rsvp.owesRsvp(saved,members,ids.leader),false);
      assert.equal(rsvp.owesRsvp(saved,members,ids.member),true);
      const managerModel='bandManagerEvents/'+band+'/'+eventId;
      const ownModel='userEventReadModels/'+ids.leader+'/'+band+'/'+eventId;
      const manager=await waitFor(managerModel,v=>v?.Responses?.[ids.leader]?.status==='YES');
      await waitFor(ownModel,v=>v?.Responses?.[ids.leader]?.status==='YES');
      const own=(await assertSucceeds(client(ids.leader).ref(ownModel).get())).val();
      assert.deepEqual(own.Responses,{[ids.leader]:response});
      assert.deepEqual(own.ScheduleResponses,manager.ScheduleResponses);
      for(const id of idsForSchedule)assert.deepEqual(own.ScheduleResponses[id],{[ids.leader]:response});
      await assertFails(client(ids.member).ref(ownModel).get());
    }

    const no={status:'NO',timestamp:new Date().toISOString()};
    await assertSucceeds(client(ids.leader).ref(
      pathFor('creator_two_parts')+'/ScheduleResponses/first/'+ids.leader).set(no));
    await assertSucceeds(client(ids.leader).ref(
      pathFor('creator_two_parts')+'/Responses/'+ids.leader).set(no));
    const prior=await read('creator_two_parts');
    await save('creator_two_parts',{title:'Updated title',rehearsals:['first','second'].map(perform)},true);
    const edited=await read('creator_two_parts');
    assert.equal(edited.temporaryRoomId,prior.temporaryRoomId);
    assert.deepEqual(edited.Responses,prior.Responses);
    assert.deepEqual(edited.ScheduleResponses,prior.ScheduleResponses);

    await save('creator_rsvp_off',{requireResponse:false,rehearsals:[perform('one')]});
    await save('creator_excluded',{excludedMemberIds:[ids.leader],rehearsals:[perform('one')]});
    for(const id of ['creator_rsvp_off','creator_excluded']){
      const saved=await read(id);
      assert.equal(saved.Responses,undefined);
      assert.equal(saved.ScheduleResponses,undefined);
    }
    await save('creator_rsvp_off',{requireResponse:true});
    assert.equal((await read('creator_rsvp_off')).Responses,undefined);
  });

  for(const audience of ['anonymous','outsider']){
    it(`${audience} cannot enumerate private roots or read canonical private descendants`,async()=>{
      const c=audience==='anonymous'?env.unauthenticatedContext().database():client(ids.outsider);
      for(const p of ['users','Bands','BandEvents',`users/${ids.leader}/info`,`Bands/${band}`,`Bands/${band}/Events/event`,
        `Bands/${band}/Events/event/substituteAssignments`,`SubRequests/${request}/Responses`,
        'subRequestAudience','eventReadProjectionIndex','membershipMutationOperations'])await assertFails(c.ref(p).get());
    });
  }
  it('ordinary member reads approved data and only own target, never manager or applicants',async()=>{
    const c=client(ids.member);
    await assertSucceeds(c.ref(`Bands/${band}/Name`).get());
    await assertSucceeds(c.ref(`bandMemberEvents/${band}/event`).get());
    await assertSucceeds(c.ref(`userEventReadModels/${ids.member}/${band}/event`).get());
    for(const p of [`bandManagerEvents/${band}/event`,`userEventReadModels/${ids.leader}/${band}/event`,
      `SubRequests/${request}/Responses`,`Bands/${band}/Events/event`])await assertFails(c.ref(p).get());
  });
  it('applicant reads only own canonical response and cannot forge another response',async()=>{
    const c=client(ids.applicant);
    await assertSucceeds(c.ref(`SubRequests/${request}/Responses/${ids.applicant}`).get());
    await assertFails(c.ref(`SubRequests/${request}/Responses/${ids.member}`).get());
    await assertFails(c.ref(`SubRequests/${request}/Responses/${ids.member}`).set(true));
  });
  it('legacy reads and writes fail closed even for their former owner',async()=>{
    const c=client(ids.leader);
    for(const p of [`users/${ids.leader}/Bands`,`users/${ids.leader}/SubRequests`,`users/${ids.leader}/Agreements`,
      'BandEvents/SubRequestResponses','BandEvents/Agreements','BandEvents/Notifications']){
      await assertFails(c.ref(p).get());await assertFails(c.ref(`${p}/forged`).set({value:true}));
    }
  });
  it('all projection and server-index roots reject forged client writes',async()=>{
    const c=client(ids.leader);
    for(const p of ['publicUserProfiles','publicBandProfiles','bandMemberEvents','bandManagerEvents','bandMemberCalendarEvents',
      'userEventReadModels','userBandMembershipIndex','subRequestAudience','eventReadProjectionIndex'])
      await assertFails(c.ref(`${p}/forged`).set({value:true}));
  });
  it('a noncreator Admin has exact-band aggregate access and loses it on demotion',async()=>{
    await call('leader','mutateBandMembership',{action:'role',bandId:band,operationId:'promote',userId:ids.member,role:'Admin'});
    const manager=client(ids.member);
    await assertSucceeds(manager.ref(`SubRequests/${request}/Responses`).get());
    await assertSucceeds(manager.ref(`bandManagerEvents/${band}/event`).get());
    await assertFails(manager.ref('bandManagerEvents/another_band/event').get());
    await call('leader','mutateBandMembership',{action:'role',bandId:band,operationId:'demote',userId:ids.member,role:'Member'});
    await assertFails(manager.ref(`SubRequests/${request}/Responses`).get());
    await assertFails(manager.ref(`bandManagerEvents/${band}/event`).get());
  });
  it('Calendar creation uses canonical callable and existing member projection, never BandEvents',async()=>{
    await call('leader','mutateBandEvent',{action:'saveCalendar',bandId:band,eventId:'calendar',event:{Title:'Calendar rehearsal',Date:'2027-12-01'}});
    await waitFor(`bandMemberCalendarEvents/${band}/calendar`,v=>v?.Title==='Calendar rehearsal');
    await assertSucceeds(client(ids.member).ref(`bandMemberCalendarEvents/${band}/calendar`).get());
    await assertFails(client(ids.outsider).ref(`bandMemberCalendarEvents/${band}/calendar`).get());
    await assertFails(client(ids.member).ref(`Bands/${band}/Calendar/calendar`).get());
    assert.equal((await db.ref(`BandEvents/${band}/calendar`).get()).exists(),false);
    await assert.rejects(call('member','mutateBandEvent',{action:'saveCalendar',bandId:band,eventId:'forged',event:{Title:'Forbidden'}}),e=>e.code==='functions/permission-denied');
  });
  it('Session RSVP comments are creator-and-own only, never included in discovery',async()=>{
    const session=`session_${tag}`;
    const owner=client(ids.leader),member=client(ids.member),other=client(ids.outsider);
    const source={CreatorId:ids.leader,Title:'Public session',Description:'Public description',SessionType:'Remote',Status:'active'};
    await assertFails(owner.ref(`Collabs/Sessions/${session}`).set({...source,Responses:{private:{comment:'secret'}}}));
    await assertSucceeds(owner.ref(`Collabs/Sessions/${session}`).set(source));
    await assertSucceeds(member.ref(`Collabs/Applications/${session}/${ids.member}`).set({CreatorId:ids.leader,Status:'pending'}));
    await call('leader','updateSessionApplicationStatus',{sessionId:session,applicantId:ids.member,status:'accepted'});
    const response={status:'UNCERTAIN',timestamp:'2027-01-01T12:00:00Z',comment:'Private comment',uncertainReason:'Private reason'};
    await assertSucceeds(member.ref(`Collabs/SessionResponses/${session}/${ids.member}`).set(response));
    await assertSucceeds(member.ref(`Collabs/SessionResponses/${session}/${ids.member}`).get());
    await assertSucceeds(owner.ref(`Collabs/SessionResponses/${session}`).get());
    for(const p of [`Collabs/SessionResponses/${session}`,`Collabs/SessionResponses/${session}/${ids.member}`])
      await assertFails(other.ref(p).get());
    await assertFails(member.ref(`Collabs/SessionResponses/${session}`).get());
    await assertFails(member.ref(`Collabs/SessionResponses/${session}/${ids.outsider}`).set(response));
    const listed=(await other.ref(`Collabs/Sessions/${session}`).get()).val();
    assert.deepEqual(listed,source);
    await assertSucceeds(other.ref(`Collabs/Applications/${session}/${ids.outsider}`).set({CreatorId:ids.leader,Status:'pending'}));
    await call('leader','updateSessionApplicationStatus',{sessionId:session,applicantId:ids.outsider,status:'accepted'});
    await assertFails(other.ref(`Collabs/SessionResponses/${session}/${ids.member}`).get());
    await assertSucceeds(owner.ref(`Collabs/Applications/${session}`).get());
    await assertFails(member.ref(`Collabs/Applications/${session}`).get());
    await assertFails(other.ref(`Collabs/Applications/${session}`).get());
  });

  it('creates a private Messages group across bands and preserves access and messages after re-login',async()=>{
    const newClient=initializeApp({projectId,apiKey:'fake-api-key'},'private_group_guest_'+tag);
    const auth=getAuth(newClient);
    connectAuthEmulator(auth,'http://127.0.0.1:9099',{disableWarnings:true});
    const email='private_guest_'+tag+'_'+Date.now()+'@example.test';
    const guest=await createUserWithEmailAndPassword(auth,email,'local-test-password');
    const functions=getFunctions(newClient,'europe-west1');
    connectFunctionsEmulator(functions,'127.0.0.1',5001);
    const database=getDatabase(newClient,'https://'+projectId+'.firebaseio.com');
    connectDatabaseEmulator(database,'127.0.0.1',9000);
    clients.guest={app:newClient,auth,functions,database,email};
    ids.guest=guest.user.uid;
    await assertSucceeds(update(ref(database,'users/'+ids.guest+'/info'),{DisplayName:'Visiting musician'}));
    await waitFor('publicUserProfiles/'+ids.guest,row=>row?.DisplayName==='Visiting musician');
    const secondBand='private_messages_band_'+tag;
    await call('guest','mutateBandMembership',{
      action:'create',bandId:secondBand,operationId:'private-group-other-band',
      metadata:{Name:'Another Band'},
    });
    assert.equal((await db.ref('Bands/'+secondBand+'/Members_band/'+ids.leader).get()).exists(),false);
    assert.equal((await db.ref('Bands/'+band+'/Members_band/'+ids.guest).get()).exists(),false);

    const listPrivate=async role=>{
      const list=(await get(ref(clients[role].database,'userConversations/'+ids[role]))).val()||{};
      return Object.entries(list).filter(([,row])=>row.conversationType==='messages_group');
    };
    const create=participantIds=>call('leader','createMessagesGroupConversation',{
      groupName:'  Cross-band rehearsal  ',participantIds,
    });
    await assert.rejects(create([ids.leader]),error=>error.code==='functions/invalid-argument');
    await assert.rejects(create([ids.guest,'unregistered_user']),error=>error.code==='functions/failed-precondition');
    for (const role of ['leader','guest','member','outsider']) {
      assert.deepEqual(await listPrivate(role),[]);
    }

    const {conversationId}=await create([ids.guest,ids.member,ids.guest]);
    const conversation='conversations/'+conversationId;
    const canonical=(await get(ref(clients.leader.database,conversation))).val();
    assert.equal(canonical.groupName,'Cross-band rehearsal');
    assert.equal(canonical.bandId,undefined);
    assert.deepEqual(canonical.participants,{
      [ids.leader]:true,[ids.guest]:true,[ids.member]:true,
    });
    for (const role of ['leader','guest','member']) {
      assert.deepEqual((await listPrivate(role)).map(([id])=>id),[conversationId]);
      assert.equal((await get(ref(clients[role].database,conversation))).val().groupName,canonical.groupName);
      await assertFails(client(ids[role]).ref(conversation+'/messages/client_write').set({text:'Direct write'}));
    }
    assert.deepEqual(await listPrivate('outsider'),[]);
    for (const path of ['conversations',conversation,conversation+'/messages',
      'userConversations/'+ids.guest+'/'+conversationId]) {
      await assertFails(client(ids.outsider).ref(path).get());
    }
    const send=(role,text)=>call(role,'sendBandSectionMessage',{conversationId,text});
    await assert.rejects(send('outsider','Uninvited message'),error=>error.code==='functions/permission-denied');
    await assert.rejects(call('outsider','markBandSectionConversationRead',{conversationId}),
      error=>error.code==='functions/permission-denied');
    await assert.rejects(call('leader','sendDirectMessage',{conversationId,text:'Wrong protocol'}),
      error=>error.code==='functions/failed-precondition');
    await assert.rejects(call('leader','markDirectConversationRead',{conversationId}),
      error=>error.code==='functions/failed-precondition');
    assert.equal((await db.ref(conversation+'/messages').get()).exists(),false);

    await send('leader','First message from band A');
    for (const role of ['leader','guest','member','outsider']) {
      await signOut(clients[role].auth);
      await signInWithEmailAndPassword(clients[role].auth,clients[role].email,'local-test-password');
    }
    for (const role of ['leader','guest','member']) {
      assert.deepEqual((await listPrivate(role)).map(([id])=>id),[conversationId]);
      const messages=(await get(ref(clients[role].database,conversation+'/messages'))).val();
      assert.deepEqual(Object.values(messages).map(row=>row.text),['First message from band A']);
    }
    assert.deepEqual(await listPrivate('outsider'),[]);
    await assertFails(client(ids.outsider).ref(conversation).get());
    await send('guest','Reply from band B');
    for (const role of ['leader','guest','member']) {
      const row=(await listPrivate(role))[0][1];
      assert.equal(row.lastMessageText,'Reply from band B');
      assert.equal(row.hasUnread,role!=='guest');
    }
    const history=(await get(ref(clients.leader.database,conversation+'/messages'))).val();
    assert.deepEqual(Object.values(history).map(row=>row.senderId),[ids.leader,ids.guest]);
    await call('leader','markBandSectionConversationRead',{conversationId});
    assert.equal((await listPrivate('leader'))[0][1].hasUnread,false);
    assert.equal((await listPrivate('member'))[0][1].hasUnread,true);
    const direct=await call('leader','getOrCreateDirectConversation',{otherUserId:ids.guest});
    assert.notEqual(direct.conversationId,conversationId);
    const directMessage=await call('leader','sendDirectMessage',{
      conversationId:direct.conversationId,text:'One-to-one note',
    });
    const directRef=ref(clients.guest.database,
      'conversations/'+direct.conversationId+'/messages/'+directMessage.messageId);
    assert.equal((await get(directRef)).val().text,'One-to-one note');
    await call('guest','markDirectConversationRead',{conversationId:direct.conversationId});
    assert.equal((await get(directRef)).val().isRead,true);
    assert.equal((await listPrivate('guest'))[0][1].lastMessageText,'Reply from band B');
  });

  describe('New Group canonical membership and atomic creation',()=>{
    let groupBand,sequence=0;
    beforeEach(async()=>{
      groupBand=`new_group_${tag}_${++sequence}`;
      await db.ref(`Bands/${groupBand}`).set({Name:'Current band',Members_band:{
        [ids.member]:{Role:'Member',Status:'active'},
        [ids.leader]:{Role:'Leader',Status:'active'},
      }});
    });
    const create=participantIds=>call('member','createBandSectionConversation',{
      bandId:groupBand,groupName:'Exact selected group',participantIds,
    });
    async function assertNoGroup(){
      assert.equal((await db.ref(`bandSectionConversations/${groupBand}`).get()).exists(),false);
      const conversations=(await db.ref('conversations').get()).val()||{};
      assert.equal(Object.values(conversations).some(c=>c.bandId===groupBand),false);
      for(const uid of Object.values(ids)){
        const entries=(await db.ref(`userConversations/${uid}`).get()).val()||{};
        assert.equal(Object.values(entries).some(c=>c.bandId===groupBand),false);
      }
    }
    for(const [label,status] of [
      ['legacy',{}],['active',{Status:'active'}],['on_hold',{Status:'on_hold'}],
      ['temporarily_off',{Status:'temporarily_off'}],['case and spaces',{Status:' ACTIVE '}],
      ['lowercase alias',{status:'on_hold'}],['two permitted aliases',{Status:'active',status:'temporarily_off'}],
    ])it(`${label} creator and participant retain chat access`,async()=>{
      await db.ref(`Bands/${groupBand}/Members_band`).set({
        [ids.member]:{Role:'Member',...status},[ids.leader]:{Role:'Leader',...status},
      });
      const result=await create([ids.leader,ids.member,ids.leader]);
      const id=result.conversationId;assert(id);
      const row=(await assertSucceeds(client(ids.member).ref(`conversations/${id}`).get())).val();
      assert.equal(row.groupName,'Exact selected group');assert.equal(row.bandId,groupBand);
      assert.deepEqual(row.participants,{[ids.member]:true,[ids.leader]:true});
      assert.equal(row.participantCount,2);
      await assertSucceeds(client(ids.leader).ref(`conversations/${id}`).get());
      assert.equal((await db.ref(`bandSectionConversations/${groupBand}/${id}`).get()).val(),true);
      for(const uid of [ids.member,ids.leader])
        assert.equal((await db.ref(`userConversations/${uid}/${id}/groupName`).get()).val(),'Exact selected group');
    });
    for(const [label,status] of [
      ['inactive',{Status:'inactive'}],['removed',{Status:'removed'}],['invited',{Status:'invited'}],
      ['unknown',{Status:'unknown'}],['empty',{Status:''}],['wrong type',{Status:42}],
      ['disallowed whitespace',{Status:'\tactive\t'}],
      ['denied lowercase alias',{status:'inactive'}],
      ['conflicting eligibility',{Status:'active',status:'inactive'}],
    ]){
      it(`${label} creator is denied without a conversation or indexes`,async()=>{
        await db.ref(`Bands/${groupBand}/Members_band/${ids.member}`).set({Role:'Member',...status});
        await assert.rejects(create([ids.leader]),e=>e.code==='functions/permission-denied');
        await assertNoGroup();
      });
      it(`${label} selected participant rejects the entire otherwise-valid group`,async()=>{
        await db.ref(`Bands/${groupBand}/Members_band/${ids.outsider}`).set({Role:'Member',...status});
        await assert.rejects(create([ids.leader,ids.outsider]),e=>e.code==='functions/permission-denied');
        await assertNoGroup();
      });
    }
    it('another-band creator is denied with no writes',async()=>{
      await db.ref(`Bands/${groupBand}/Members_band/${ids.member}`).remove();
      await db.ref(`Bands/${groupBand}_other/Members_band/${ids.member}`).set({Role:'Leader',Status:'active'});
      await assert.rejects(create([ids.leader]),e=>e.code==='functions/permission-denied');
      await assertNoGroup();
    });
    it('another-band participant rejects the whole group rather than being silently dropped',async()=>{
      await db.ref(`Bands/${groupBand}_other/Members_band/${ids.outsider}`).set({Role:'Member',Status:'active'});
      await assert.rejects(create([ids.leader,ids.outsider]),e=>e.code==='functions/permission-denied');
      await assertNoGroup();
    });
    for(const participantIds of [null,'not-a-list',[null],[''],[42]])
      it(`malformed participant input ${JSON.stringify(participantIds)} writes nothing`,async()=>{
        await assert.rejects(create(participantIds),e=>e.code==='functions/invalid-argument');
        await assertNoGroup();
      });
  });

  describe('Edit Group rename authorization and atomic name indexes',()=>{
    let groupBand,conversationId,sequence=0;
    const rename=who=>call(who,'manageBandSectionConversation',{
      conversationId,action:'rename',groupName:'  Renamed group  ',
    });
    beforeEach(async()=>{
      groupBand=`edit_group_${tag}_${++sequence}`;
      await db.ref(`Bands/${groupBand}`).set({Name:'Rename band',Members_band:{
        [ids.member]:{Role:'Member'},[ids.leader]:{Role:'Member'},[ids.applicant]:{Role:'Member'},
      }});
      ({conversationId}=await call('member','createBandSectionConversation',{
        bandId:groupBand,groupName:'Original group',participantIds:[ids.leader,ids.applicant],
      }));
      await db.ref(`conversations/${conversationId}/admins/${ids.applicant}`).set(true);
      await db.ref(`conversations/${conversationId}/messages/existing`).set({senderId:ids.leader,text:'Keep this message'});
    });
    async function snapshot(){
      const indexes={};
      for(const uid of Object.values(ids))
        indexes[uid]=(await db.ref(`userConversations/${uid}/${conversationId}`).get()).val();
      return {conversation:(await db.ref(`conversations/${conversationId}`).get()).val(),indexes,
        bandIndex:(await db.ref(`bandSectionConversations/${groupBand}`).get()).val()};
    }
    async function assertDenied(who,awaitMembershipRemoval=false){
      // Canonical revocation already schedules the existing membership cleanup.
      // Let its atomic removal finish before measuring writes by the denied rename.
      if(awaitMembershipRemoval)
        await waitFor(`conversations/${conversationId}/participants/${ids[who]}`,v=>v==null);
      const before=await snapshot();
      await assert.rejects(rename(who),e=>e.code==='functions/permission-denied');
      assert.deepEqual(await snapshot(),before,'Denied rename must not change conversation, messages or indexes');
    }
    async function assertRenamed(who){
      const before=await snapshot();
      assert.equal((await rename(who)).success,true);
      const after=await snapshot();
      assert.equal(typeof after.conversation.updatedTimestamp,'string');
      before.conversation.updatedTimestamp=after.conversation.updatedTimestamp;
      before.conversation.groupName='Renamed group';
      for(const row of Object.values(before.indexes))if(row)row.groupName='Renamed group';
      assert.deepEqual(after,before,'Only name, name indexes and update timestamp may change');
    }
    for(const [label,status] of [
      ['legacy missing status',{}],['active',{Status:'active'}],['on hold',{Status:'on_hold'}],
      ['temporarily off',{Status:'temporarily_off'}],['case and spaces',{Status:' AcTiVe '}],
      ['lowercase alias',{status:' ON_HOLD '}],['both allowed aliases',{Status:'active',status:'temporarily_off'}],
    ])for(const who of ['member','applicant'])
      it(`${label}: participating ${who==='member'?'creator':'group admin'} renames and can read the same conversation`,async()=>{
        await db.ref(`Bands/${groupBand}/Members_band/${ids[who]}`).set({Role:'Member',...status});
        await assertSucceeds(client(ids[who]).ref(`conversations/${conversationId}`).get());
        await assertRenamed(who);
        const row=(await assertSucceeds(client(ids[who]).ref(`conversations/${conversationId}`).get())).val();
        assert.equal(row.groupName,'Renamed group');
      });
    for(const who of ['member','applicant'])
      it(`former participating ${who==='member'?'creator':'group admin'} loses local rename authority`,async()=>{
        await call(who,'manageBandSectionConversation',{conversationId,action:'leave'});
        // Even a retained stale group-admin flag must not restore authority.
        await db.ref(`conversations/${conversationId}/admins/${ids[who]}`).set(true);
        await assertDenied(who);
        await assertFails(client(ids[who]).ref(`conversations/${conversationId}`).get());
      });
    for(const [label,status,removalExpected=true] of [
      ['inactive',{Status:'inactive'}],['removed',{Status:'removed'}],['invited',{Status:'invited'}],
      ['unknown',{Status:'unknown'}],['empty',{Status:''}],['wrong type',{Status:42}],
      ['tab whitespace',{Status:'\tactive\t'},false],['denied lowercase alias',{status:'inactive'}],
      ['conflicting aliases',{Status:'active',status:'inactive'},false],
    ])for(const [who,role] of [['member','Member'],['applicant','Member'],['outsider','Admin']])
      it(`${label}: ${who} cannot rename or read`,async()=>{
        await db.ref(`Bands/${groupBand}/Members_band/${ids[who]}`).set({Role:role,...status});
        await assertDenied(who,removalExpected && who!=='outsider');
        await assertFails(client(ids[who]).ref(`conversations/${conversationId}`).get());
      });
    it('ordinary participating member cannot rename',async()=>{await assertDenied('leader');});
    it('a group creator without a current canonical band membership cannot rename',async()=>{
      await db.ref(`Bands/${groupBand}/Members_band/${ids.member}`).remove();
      await assertDenied('member',true);
    });
    it('a Leader of another band cannot rename this conversation',async()=>{
      await db.ref(`Bands/${groupBand}_other/Members_band/${ids.outsider}`).set({Role:'Leader'});
      await assertDenied('outsider');
    });
    for(const role of ['Leader','Admin','MOD'])
      it(`${role} retains exact-band rename authority without participation or new read access`,async()=>{
        await db.ref(`Bands/${groupBand}/Members_band/${ids.outsider}`).set({Role:role,Status:'on_hold'});
        await assertFails(client(ids.outsider).ref(`conversations/${conversationId}`).get());
        await assertRenamed('outsider');
        await assertFails(client(ids.outsider).ref(`conversations/${conversationId}`).get());
        assert.equal((await db.ref(`userConversations/${ids.outsider}/${conversationId}`).get()).exists(),false);
      });
  });

  it('current Leader reads manager data; role loss denies member/manager projections and canonical creator request access',async()=>{
    const c=client(ids.leader);
    const section=await call('leader','createBandSectionConversation',{
      bandId:band,groupName:'Private section',participantIds:[ids.member],
    });
    await assertSucceeds(c.ref(`SubRequests/${request}/Responses`).get());
    await assertSucceeds(c.ref(`bandManagerEvents/${band}/event`).get());
    await db.ref(`Bands/${band}/Members_band/${ids.leader}/Status`).set('inactive');
    await assertFails(c.ref(`bandManagerEvents/${band}/event`).get());
    // Real-band creator identity is not management authority.
    await assertFails(c.ref(`SubRequests/${request}/Responses`).get());
    await assertFails(c.ref(`bandMemberEvents/${band}/event`).get());
    await assertFails(c.ref(`conversations/${section.conversationId}`).get());
    await waitFor(`userConversations/${ids.leader}/${section.conversationId}`,value=>value==null);
  });
 });
}
