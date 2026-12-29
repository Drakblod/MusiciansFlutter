'use strict';
const {HttpsError}=require('firebase-functions/v2/https');
const {createHash,randomUUID}=require('node:crypto');
const {key,manualInvite,legacyCalendarEvent,eventPayment,schedulePin}=require('./event_read_models');
const {requireManager}=require('./membership_authority');
const {eligible,scheduleObligations}=require('./event_readiness');
const {assertActive,filterFields,filterText,eventChat}=require('./user_safety');
const {effectiveRsvpDeadlineMs,isBeforeRsvpDeadline,timelineFor,isShortTimeline}=require('./rsvp_deadline');
const record=value=>value!==null&&typeof value==='object'&&!Array.isArray(value);
const text=(value,max=4000)=>typeof value==='string'&&value.trim().length>0&&
  value.trim().length<=max?value.trim():undefined;
const boundedInt=value=>Number.isSafeInteger(value)&&value>=0?value:undefined;
function fields(input,previous={}) {
  if(!record(input)||JSON.stringify(input).length>65536)
    throw new HttpsError('invalid-argument','Invalid Event data.');
  filterFields(input,['title','description','eventType','location','venue','additionalNotes','city']);
  const out={};
  for(const field of ['title','description','eventType','location','venue','startDateTime',
    'endDateTime','additionalNotes','parentEventId','city','placeId','locationPrecision',
    'locationStatus']){
    if(!Object.hasOwn(input,field))continue;
    const value=text(input[field],field==='title'?200:4000);
    if(value)out[field]=value;
    else if(input[field]===null||input[field]==='')out[field]=null;
    else throw new HttpsError('invalid-argument',`Invalid ${field}.`);
  }
  if(!text(out.title??previous.title,200)||!text(out.startDateTime??previous.startDateTime,100))
    throw new HttpsError('invalid-argument','Event title and start time are required.');
  for(const field of ['requireResponse'])if(Object.hasOwn(input,field)){
    if(typeof input[field]!=='boolean')throw new HttpsError('invalid-argument',`Invalid ${field}.`);
    out[field]=input[field];
  }
  for(const field of ['rsvpDeadline','reminderIntervalHours','subEventSequence'])
    if(Object.hasOwn(input,field)){
      if(input[field]===null){out[field]=null;continue;}
      const value=boundedInt(input[field]);
      if(value===undefined)throw new HttpsError('invalid-argument',`Invalid ${field}.`);
      out[field]=value;
    }
  for(const field of ['latitude','longitude'])if(Object.hasOwn(input,field)){
    const value=input[field];
    if(value===null){out[field]=null;continue;}
    if(typeof value!=='number'||!Number.isFinite(value)||
      Math.abs(value)>(field==='latitude'?90:180))
      throw new HttpsError('invalid-argument',`Invalid ${field}.`);
    out[field]=value;
  }
  // Older clients omit payment on edit. Only an explicit null clears it.
  if(Object.hasOwn(input,'payment')){
    out.payment=eventPayment(input.payment);
    filterText(out.payment?.details);
    if(input.payment!==null && !out.payment)
      throw new HttpsError('invalid-argument','Invalid event payment.');
  }
  if(Object.hasOwn(input,'rehearsals')){
    if(!Array.isArray(input.rehearsals)||input.rehearsals.length>100)
      throw new HttpsError('invalid-argument','Invalid Event schedule.');
    // Older manager projections omitted every pin field. Preserve a pin on
    // an unrelated edit only when both schedules identify the same part.
    const previousParts=Object.values(previous.rehearsals??previous.Rehearsals??{});
    const pinFields=['latitude','longitude','locationPrecision','locationStatus','city','placeId'];
    out.rehearsals=input.rehearsals.map((part,index)=>{
      if(!record(part))throw new HttpsError('invalid-argument','Invalid Event schedule item.');
      filterFields(part,['title','location','venue','description','type','city']);
      const safe={id:key(part.id)?part.id:String(index)};
      for(const field of ['title','date','startTime','endTime','location','venue','description',
        'type','city','placeId','locationPrecision','locationStatus']){
        const value=text(part[field],4000);if(value)safe[field]=value;
      }
      for(const field of ['latitude','longitude'])if(typeof part[field]==='number'&&
        Number.isFinite(part[field])&&Math.abs(part[field])<=(field==='latitude'?90:180))
        safe[field]=part[field];
      if(key(part.id)&&!pinFields.some(field=>Object.hasOwn(part,field))&&
          input.rehearsals.filter(item=>item?.id===part.id).length===1){
        const matches=previousParts.filter(item=>item?.id===part.id);
        if(matches.length===1&&text(matches[0].location)===safe.location){
          Object.assign(safe,schedulePin(matches[0]));
        }
      }
      return safe;
    });
  }
  if(Object.hasOwn(input,'excludedMemberIds')){
    if(!Array.isArray(input.excludedMemberIds)||input.excludedMemberIds.length>500||
      !input.excludedMemberIds.every(key))
      throw new HttpsError('invalid-argument','Invalid excluded member list.');
    out.excludedMemberIds=[...new Set(input.excludedMemberIds)];
  }
  if(Object.hasOwn(input,'externalInvitees')){
    if(!record(input.externalInvitees)||Object.keys(input.externalInvitees).length>100)
      throw new HttpsError('invalid-argument','Invalid invitation list.');
    const preserved=record(previous.externalInvitees)?previous.externalInvitees:{};
    const next={};
    for(const [uid,invite] of Object.entries(preserved))
      if(key(uid)&&!manualInvite(invite))next[uid]=invite;
    for(const [uid,invite] of Object.entries(input.externalInvitees)){
      if(!key(uid)||!record(invite))throw new HttpsError('invalid-argument','Invalid invitation.');
      if(invite.source!=null&&!['manual','direct'].includes(String(invite.source).toLowerCase()))continue;
      const old=preserved[uid];
      if(manualInvite(old)){next[uid]=old;continue;}
      next[uid]={userId:uid,status:'pending',source:'manual',
        invitedAt:Date.now(),...(text(invite.displayName,200)?{displayName:text(invite.displayName,200)}:{}),
        ...(text(invite.instrument,200)?{instrument:text(invite.instrument,200)}:{})};
    }
    out.externalInvitees=next;
  }
  return out;
}

async function mutate(db,uid,data) {
  if(!key(uid)||!record(data)||JSON.stringify(data).length>70000)
    throw new HttpsError('invalid-argument','Invalid Event mutation.');
  await assertActive(db,uid);
  const {action,bandId,eventId}=data;
  if(!key(bandId)||!key(eventId))throw new HttpsError('invalid-argument','Invalid Event identity.');
  const ref=db.ref(`Bands/${bandId}/Events/${eventId}`);
  if(action==='openChat'){
    const chat=await eventChat(db,uid,bandId,eventId);
    if(data.roomId!==chat.roomId)throw new HttpsError('permission-denied','Event room unavailable.');
    // Rules also require live membership and the same room and audience.
    await db.ref(chat.path+'/access/'+uid).set(chat.audience);
    return {success:true,eventId};
  }
  if(action==='inviteResponse'){
    const status=text(data.status,20)?.toLowerCase();
    if(!['attending','maybe','declined'].includes(status))
      throw new HttpsError('invalid-argument','Invalid invitation response.');
    filterText(data.comment);
    const comment=data.comment==null?null:text(data.comment,1000);
    if(data.comment!=null&&!comment)throw new HttpsError('invalid-argument','Invalid comment.');
    const snapshot=await ref.get();
    const responseError=event=>{
      if(!manualInvite(event?.externalInvitees?.[uid]))
        return new HttpsError('permission-denied','Invitation unavailable.');
      if(event.isLocked===true || (timelineFor(event) &&
        (!event.requireResponse || !isBeforeRsvpDeadline(effectiveRsvpDeadlineMs(event)))))
        return new HttpsError('failed-precondition','Event responses are locked or the deadline passed.');
      return null;
    };
    let rejected=responseError(snapshot.val());
    if(rejected)throw rejected;
    const result=await ref.transaction(event=>{
      // RTDB may make an initial proposal against an empty local cache,
      // then retry against the server value. Preserve null on that proposal.
      if(event==null)return event;
      rejected=responseError(event);
      if(rejected)return;
      return {...event,externalInvitees:{...event.externalInvitees,
        [uid]:{...event.externalInvitees[uid],status,comment}}};
    });
    if(!result.committed||!result.snapshot.exists())
      throw rejected ?? new HttpsError('not-found','Event unavailable.');
    return {success:true,eventId};
  }
  const manager=await requireManager(db,bandId,uid);
  if(action==='saveCalendar'){
    const safe=legacyCalendarEvent(bandId,eventId,data.event);
    if(!safe)throw new HttpsError('invalid-argument','Calendar title is required.');
    filterFields(safe,['Title','title','Description','description','eventType','Location','location','Venue','venue']);
    await db.ref(`Bands/${bandId}/Calendar/${eventId}`).set({...safe,CreatorId:uid});
    return {success:true,eventId};
  }
  const prior=(await ref.get()).val();
  const roomId=prior?.temporaryRoomId;
  const roomPath=key(roomId) ? `Bands/${bandId}/eventRooms/${roomId}` : null;
  if(action==='delete'){
    const changes={[`Bands/${bandId}/Events/${eventId}`]:null,
      [`eventRoomChats/${bandId}/${eventId}`]:null};
    if(roomPath){
      const room=(await db.ref(roomPath).get()).val();
      if(room?.eventId===eventId && room.bandId===bandId)changes[roomPath]=null;
    }
    await db.ref().update(changes);
    return {success:true,eventId};
  }
  if(action==='closeChat'||action==='deleteChat'){
    // requireManager above checks the current band role. The menu belongs to
    // the creator only. Never accept a room from a different event or band.
    if(!roomPath || data.roomId!==roomId || prior.createdBy!==uid)
      throw new HttpsError('permission-denied','Event room unavailable.');
    const roomRef=db.ref(roomPath);
    const matches=room=>room?.bandId===bandId && room.eventId===eventId && room.createdBy===uid;
    if(!matches((await roomRef.get()).val()))
      throw new HttpsError('permission-denied','Event room unavailable.');
    if(action==='closeChat'){
      // Do not recreate a room if a concurrent deletion wins.
      const result=await roomRef.transaction(room=>{
        if(room==null)return room;
        if(!matches(room))return;
        return {...room,isClosed:true};
      });
      if(!result.committed || !result.snapshot.exists())
        throw new HttpsError('not-found','Event room unavailable.');
    }else{
      // Remove only this chat, its grants and the event pointer in one write.
      await db.ref().update({
        [roomPath]:null,
        [`eventRoomChats/${bandId}/${eventId}/${roomId}`]:null,
        [`Bands/${bandId}/Events/${eventId}/temporaryRoomId`]:null,
        [`Bands/${bandId}/Events/${eventId}/chatAudienceVersion`]:null,
      });
    }
    return {success:true,eventId};
  }
  if(action==='save'){
    const {createEventChat}=data;
    if(createEventChat!==undefined && typeof createEventChat!=='boolean')
      throw new HttpsError('invalid-argument','Invalid Event chat option.');
    const safe=fields(data.event,prior||{});
    if(prior==null){
      const now=Date.now();
      const event={...safe,createdBy:uid,createdAt:now,updatedAt:now};
      if(timelineFor(data.event) && event.requireResponse===true){
        event.rsvpTimeline=data.event.rsvpTimeline;
        event.rsvpDeadline=effectiveRsvpDeadlineMs(event);
        delete event.reminderIntervalHours;
      }
      if(event.requireResponse===true && eligible(event,{[uid]:manager},uid)){
        const response={status:'YES',timestamp:new Date(now).toISOString()};
        event.Responses={[uid]:response};
        const {ids}=scheduleObligations(event);
        if(ids.length){
          event.ScheduleResponses=Object.fromEntries(ids.map(id=>[id,{[uid]:response}]));
        }
      }
      // Publish the event, optional room and both short reminder jobs atomically.
      const writes={};
      const eventPath=`Bands/${bandId}/Events/${eventId}`;
      if(isShortTimeline(event)){
        const plan=timelineFor(event);
        const id=createHash('sha256').update(JSON.stringify([bandId,eventId,now])).digest('hex');
        for(const offset of [plan.first,plan.final]){
          const due=now+offset;
          writes[`shortRsvpJobs/${due}_${id}`]={bandId,eventId,createdAt:now,due};
        }
      }
      if(createEventChat){
        // A retry for the same event must refer to the same room.
        const roomId='event_'+createHash('sha256').update(eventId).digest('hex');
        const room={
          eventId,bandId,name:`${event.title} Chat`,createdAt:now,createdBy:uid,
          isTemporary:true,isClosed:false,members:{[uid]:'leader'},
        };
        event.chatAudienceVersion=randomUUID();
        event.temporaryRoomId=roomId;
        writes[`Bands/${bandId}/eventRooms/${roomId}`]=room;
      }
      writes[eventPath]=event;
      await db.ref().update(writes);
    }else{
      if(timelineFor(prior)){
        delete safe.rsvpDeadline;
        safe.reminderIntervalHours=null;
      }
      // An exclusion list is an array, so RTDB rules cannot query it by uid.
      // Invalidate prior room access atomically when that audience changes.
      if(prior.temporaryRoomId && Object.hasOwn(safe,'excludedMemberIds') &&
          JSON.stringify(safe.excludedMemberIds)!==JSON.stringify(prior.excludedMemberIds??[])){
        safe.chatAudienceVersion=randomUUID();
      }
      await ref.update({...safe,updatedAt:Date.now()});
    }
    return {success:true,eventId};
  }
  if(!record(prior))throw new HttpsError('not-found','Event unavailable.');
  if(action==='lock'||action==='unlock'){
    const locked=action==='lock';
    await ref.update({isLocked:locked,lockedAt:locked?Date.now():null,
      lockedBy:locked?uid:null,updatedAt:Date.now()});
  }else if(action==='setRoom'){
    if(!key(data.roomId))throw new HttpsError('invalid-argument','Invalid Event room.');
    await ref.update({temporaryRoomId:data.roomId,chatAudienceVersion:randomUUID(),updatedAt:Date.now()});
  }else if(action==='addInvitees'){
    if(!Array.isArray(data.userIds)||data.userIds.length>100||!data.userIds.every(key))
      throw new HttpsError('invalid-argument','Invalid invitation targets.');
    const updates={};
    for(const target of new Set(data.userIds)){
      if(prior.externalInvitees?.[target])continue;
      updates[`externalInvitees/${target}`]={userId:target,status:'pending',source:'manual',invitedAt:Date.now()};
    }
    updates.updatedAt=Date.now();await ref.update(updates);
  }else throw new HttpsError('invalid-argument','Unknown Event mutation.');
  return {success:true,eventId};
}
module.exports={mutate,fields};
