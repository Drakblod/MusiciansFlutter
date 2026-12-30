'use strict';

const { HttpsError } = require('firebase-functions/v2/https');
const gate = require('./city_verification');
const { requireManager } = require('./membership_authority');
const { isOpenStaffingRequest, validateMemberPin } = require('./sub_request_map_visibility');
const { addressCityKey, addressLookupText } = require('./swedish_cities');
const { knownCentroid } = require('./sub_request_publication_location');
const bucket = 'mapAddressRateState';
const norm = v => String(v ?? '').normalize('NFC').trim().toLowerCase().replace(/\s+/g, ' ');
// Keep the event editor's accepted spellings for the lookup only. The feed
// and its access check continue to use the original address verbatim.
const locality = v => {
  const name = norm(v).split(',')[0].trim().replace(/^\d{3}\s?\d{2}\s+/, '');
  return addressCityKey(name);
};

// Use only a numbered street and a matching locality from a visible row or authorized draft.
// Never send venue names, user IDs, audience information or other event data.
function addressOf(row) {
  const raw = row.location;
  if (typeof raw !== 'string' || raw.length > 200 || /[\r\n@:/]/.test(raw)) return null;
  const parts = addressLookupText(norm(raw)).split(',');
  // Postal code may be a separate field in a pasted Swedish address.
  if (/^\d{3}\s?\d{2}$/.test(parts[1]) && parts[2]) {
    parts.splice(1, 2, parts[1] + ' ' + parts[2]);
  }
  const [line, ...tail] = parts;
  const match = /^([\p{L}\p{M} .'-]+)\s+(\d{1,5}\s?\p{L}?)(?:\s+(.+))?$/u.exec(line);
  if (!match) return null;
  if (match[3]) {
    if (tail.length && !/^(sverige|sweden|se)$/.test(tail[0])) return null;
    tail.unshift(match[3]);
  }
  const [town, country, ...rest] = tail;
  if (rest.length) return null;
  const city = locality(town || row.city);
  if (!city || !/^[\p{L}\p{M} .'-]+$/u.test(city) ||
      (row.city && locality(row.city) !== city)) return null;
  const street = norm(match[1]), number = match[2].replace(' ', '');
  const postalCode = town?.match(/^\d{3}\s?\d{2}\s+/)?.[0] || '';
  const query = [street + ' ' + number, postalCode + city, country].filter(Boolean).join(', ');
  return {street, number, city, country, query};
}

function matchPoint(payload, address, row) {
  if (payload?.status !== 'OK' || payload.results?.length !== 1) return null;
  const item = payload.results[0];
  if (item.partial_match || item.geometry?.location_type !== 'ROOFTOP') return null;
  const has = (types, value) => item.address_components?.some(c =>
    types.some(type => c.types.includes(type)) &&
    (types.includes('street_number') ? norm(c.long_name).replace(/^(\d+) (\p{L})$/u, '$1$2')
      : norm(c.long_name)) === value);
  if (!has(['route'], address.street) ||
      !has(['street_number'], address.number) ||
      !has(['locality','postal_town'], address.city)) return null;
  const {lat, lng} = item.geometry.location || {};
  if (![lat,lng,row.latitude,row.longitude].every(Number.isFinite) ||
      Math.abs(lat) > 90 || Math.abs(lng) > 180 || (!lat && !lng)) return null;
  // A homonymous locality far from the original point is not a match.
  const km = 111.32 * Math.hypot(lat - row.latitude,
    (lng - row.longitude) * Math.cos(lat * Math.PI / 180));
  return km <= 35 ? {latitude:lat, longitude:lng} : null;
}

async function visibleRow(db, uid, id, source) {
  const paths = source === 'request'
    ? ['publicSubRequests', 'userSubRequestFeed/' + uid, 'creatorSubRequestFeed/' + uid]
    : [source === 'public_calendar' ? 'publicMapEventFeed' : 'userMapEventFeed/' + uid];
  for (const path of paths) {
    const row = (await db.ref(path + '/' + id).get()).val();
    if (row) return row;
  }
  return null;
}

async function resolveMapAddress(request, db, key, isNewMember, lookup = fetch) {
  if (!request.auth) throw new HttpsError('unauthenticated','Sign in first.');
  const uid = request.auth.uid;
  const {id, source, address, city} = request.data || {};
  // A new draft has no feed row. Allow a manager to preview only an
  // explicit, numbered street in a supported town on Set Map View Pin.
  if (source === 'request_draft') {
    const {bandId} = request.data;
    if (Object.keys(request.data).some(k => !['source','bandId','address'].includes(k))) {
      throw new HttpsError('invalid-argument', 'Invalid draft preview.');
    }
    await requireManager(db, bandId, uid);
    const target = addressOf({location:address});
    if (!target || !/^[\p{L}\p{M} .,'0-9-]+$/u.test(address)) return null;
    const centre = knownCentroid(target.city, target.country);
    if (!centre) return null;
    return locate(db, uid, key, lookup, target, centre);
  }
  if (!['request','public_calendar','private_band'].includes(source) ||
      typeof id !== 'string' || !id || id.length > 350 || /[.#$/\[\]\x00-\x1f\x7f]/.test(id) ||
      typeof address !== 'string' || typeof city !== 'string') {
    throw new HttpsError('invalid-argument','Invalid map item.');
  }
  const row = await visibleRow(db, uid, id, source);
  if (!row || row.locationPrecision !== 'city' || row.location !== address ||
      (row.city || '') !== city) return null;
  let target;
  if (source === 'request' && isNewMember(row)) {
    // Derive the band only from the viewer-authorized feed. Never accept an
    // address or band ID from the caller as the lookup target.
    const band = row.bandId;
    if (row.showOnMapView !== true || typeof band !== 'string' || !band || /[.#$/\[\]\x00-\x1f\x7f]/.test(band) ||
        !city) return null;
    if (Number.isSafeInteger(row.memberPinRevision)) {
      // Read the point only after verifying the viewer's feed. A stale copy
      // must not expose a different publication, a hidden pin or a new audience.
      const saved = (await db.ref('SubRequests/' + id).get()).val();
      if (!isOpenStaffingRequest(saved) || !isNewMember(saved) || saved.moderated ||
          saved.showOnMapView !== true || saved.BandId !== band ||
          !saved.PublicationId || saved.PublicationId !== row.publicationId ||
          (saved.mapVisibilityRevision ?? 0) !== row.memberPinRevision ||
          (saved.City ?? saved.city) !== city || !saved.memberMapPin) return null;
      const {latitude, longitude} = validateMemberPin(saved.memberMapPin, city);
      return {latitude, longitude};
    }
    if (row.useBandMapAddress !== true) return null;
    const official = (await db.ref('Bands/' + band + '/Address').get()).val();
    target = addressOf({location:official, city});
  } else {
    if (source === 'request'
      ? row.showOnMapView !== true || row.mapAddressResolved !== true
      : row.source !== source) return null;
    target = addressOf(row);
  }
  if (!target) return null;
  return locate(db, uid, key, lookup, target, row);
}

async function locate(db, uid, key, lookup, target, row) {
  const lease = await gate.reserveRate(db, uid, Date.now(), bucket);
  try {
    const url = new URL('https://maps.googleapis.com/maps/api/geocode/json');
    url.searchParams.set('address', target.query);
    url.searchParams.set('key', key());
    const response = await lookup(url, {signal:AbortSignal.timeout(3500), redirect:'error'});
    if (!response.ok) return null;
    // Do not persist provider data or expose provider labels in the app.
    return matchPoint(await response.json(), target, row);
  } catch {
    return null;
  } finally {
    await gate.releaseRate(db, lease, bucket);
  }
}

module.exports = {addressOf, matchPoint, resolveMapAddress};
