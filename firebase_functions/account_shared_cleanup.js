'use strict';

const {key: validKey} = require('./event_read_models');
const {validMember} = require('./band_membership_index');

// Former participants (especially removed band members) may no longer have an
// inbox entry. Use canonical rows, paged by key. Never delete on a name match.
async function forEachPage(db, path, visit) {
  let after;
  for (;;) {
    let query = db.ref(path).orderByKey();
    if (after != null) query = query.startAfter(after);
    const page = await query.limitToFirst(12).get();
    const rows = [];
    page.forEach(child => {
      after = child.key;
      rows.push(child);
    });
    await Promise.all(rows.map(child => visit(child.key, child.val())));
    if (rows.length < 12) return;
  }
}

function sentBy(message, uid) {
  const ids = [message?.senderId, message?.SenderId].filter(id => id != null);
  return ids.length > 0 && ids.every(id => id === uid);
}

function quoteKey(text, name) {
  return typeof text === 'string' && text ? JSON.stringify([text, name || '']) : null;
}

function chatChanges(row, uid) {
  const removed = new Set();
  const quotes = new Set();
  const others = new Set();
  const messages = Object.entries(row.messages || {});
  const previews = new Set();
  const changes = {};
  for (const [id, message] of messages) {
    if (!message) continue;
    const text = message.Text ?? message.text;
    const key = quoteKey(text, message.SenderName ?? message.senderName);
    if (!sentBy(message, uid)) {
      if (key) others.add(key);
      continue;
    }
    removed.add(id);
    changes['messages/' + id] = null;
    if (key) quotes.add(key);
    const timestamp = message.Timestamp ?? message.timestamp;
    if (timestamp != null && text) previews.add(JSON.stringify([text, timestamp]));
  }
  // Old clients copy the quoted text and display name without a message ID.
  // Never remove the respondent's own text or guess between identical sources.
  for (const [id, message] of messages) {
    if (!message || removed.has(id)) continue;
    const source = message.replyToMessageId ?? message.ReplyToMessageId;
    const quote = quoteKey(message.ReplyToText ?? message.replyToText,
      message.ReplyToSenderName ?? message.replyToSenderName);
    if (source ? !removed.has(source) : !quotes.has(quote) || others.has(quote)) continue;
    for (const field of ['replyToText', 'ReplyToText', 'replyToSenderName', 'ReplyToSenderName',
      'replyToMessageId', 'ReplyToMessageId']) {
      if (message[field] != null) changes['messages/' + id + '/' + field] = null;
    }
  }
  return {changes, previews};
}

function members(map) {
  return Array.isArray(map) ? map.filter(id => typeof id === 'string') :
    Object.keys(map || {}).filter(id => map[id] && map[id] !== 'false');
}

async function cleanConversation(db, id, row, uid) {
  const {changes, previews} = chatChanges(row, uid);
  const participants = members(row.participants ?? row.Participants);
  const shared = ['messages_group', 'session_chat', 'band_section'].includes(row.conversationType);
  const leaving = shared && participants.includes(uid);
  const peers = participants.filter(peer => peer !== uid && validKey(peer));
  if (!participants.includes(uid) && !Object.keys(changes).length) return;

  // Scrub copies before removing their source. A retry can still identify
  // them after interruption. Never restore an absent index or clear a newer preview.
  await Promise.all(peers.map(async peer => {
    const ref = db.ref('userConversations/' + peer + '/' + id);
    await ref.transaction(current => {
      if (!current) return current;
      const next = {...current};
      const pair = JSON.stringify([current.lastMessageText, current.lastMessageTimestamp]);
      if (current.lastMessageSenderId === uid || (!current.lastMessageSenderId && previews.has(pair))) {
        delete next.lastMessageText;
        delete next.lastMessageSenderId;
        delete next.lastMessageSenderName;
        next.hasUnread = false;
      }
      if (!shared && current.otherUserId === uid) next.otherUserName = 'Deleted user';
      if (leaving && current.participantCount === participants.length) next.participantCount = peers.length;
      return next;
    });
  }));

  const ref = db.ref('conversations/' + id);
  if (leaving) {
    // If this runs before the band departure trigger, preserve its section
    // handoff to a remaining member. Never grant a band role or a new seat.
    let successors = new Set();
    if (row.conversationType === 'band_section' && row.admins?.[uid] && validKey(row.bandId)) {
      const roster = (await db.ref('Bands/' + row.bandId + '/Members_band').get()).val() || {};
      successors = new Set(peers.filter(peer => validMember(roster[peer])));
    }
    await ref.transaction(current => {
      if (!current) return current;
      const currentMembers = members(current.participants ?? current.Participants);
      const next = {...current};
      for (const field of ['participants', 'Participants']) {
        const map = current[field];
        if (Array.isArray(map)) next[field] = map.filter(member => member !== uid);
        else if (map && typeof map === 'object') {
          next[field] = {...map};
          delete next[field][uid];
        }
      }
      if (next.admins) {
        next.admins = {...next.admins};
        delete next.admins[uid];
        if (current.conversationType === 'band_section' && current.bandId === row.bandId &&
            current.admins[uid] && !members(next.admins).length) {
          const successor = currentMembers.find(member => successors.has(member));
          if (successor) next.admins[successor] = true;
        }
      }
      if (next.participantCount != null) next.participantCount = currentMembers.filter(member => member !== uid).length;
      return next;
    });
  }
  if (Object.keys(changes).length) await ref.update(changes);
}

function noteChanges(event, uid) {
  const changes = {};
  function clear(path, response) {
    for (const field of ['comment', 'uncertainReason']) {
      if (response?.[field] != null) changes[path + '/' + uid + '/' + field] = null;
    }
  }
  for (const path of ['Responses', 'responses', 'externalInvitees']) clear(path, event[path]?.[uid]);
  for (const field of ['ScheduleResponses', 'scheduleResponses']) {
    for (const [part, responses] of Object.entries(event[field] || {})) {
      clear(field + '/' + part, responses?.[uid]);
    }
  }
  return changes;
}

async function cleanupSharedContent(db, uid) {
  await forEachPage(db, 'conversations', (id, row) => cleanConversation(db, id, row, uid));
  await forEachPage(db, 'eventRoomChats', async (bandId, events) => {
    for (const [eventId, rooms] of Object.entries(events)) {
      for (const [roomId, room] of Object.entries(rooms)) {
        const {changes} = chatChanges(room, uid);
        if (room.access?.[uid] != null) changes['access/' + uid] = null;
        if (Object.keys(changes).length) {
          await db.ref(`eventRoomChats/${bandId}/${eventId}/${roomId}`).update(changes);
        }
      }
    }
  });
  // Ordinary band messages and legacy composite event-room paths.
  await forEachPage(db, 'bandconversations', async (id, row) => {
    const {changes} = chatChanges(row, uid);
    if (Object.keys(changes).length) await db.ref('bandconversations/' + id).update(changes);
  });
  await forEachPage(db, 'Bands', async (id, band) => {
    const ref = db.ref('Bands/' + id);
    for (const [post, data] of Object.entries(band.GigsNews || {})) {
      if (data?.authorId === uid) {
        await ref.child('GigsNews/' + post).transaction(current =>
          current?.authorId === uid ? null : current);
      }
    }
    for (const [eventId, event] of Object.entries(band.Events || {})) {
      if (!event) continue;
      const changes = noteChanges(event, uid);
      if (Object.keys(changes).length) await ref.child('Events/' + eventId).update(changes);
    }
  });
  for (const path of ['Collabs/Applications', 'Collabs/SessionResponses']) {
    await forEachPage(db, path, async (id, rows) => {
      if (rows[uid] != null) await db.ref(path + '/' + id + '/' + uid).remove();
    });
  }
}

module.exports = {cleanupSharedContent};
