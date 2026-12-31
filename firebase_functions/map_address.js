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
  return {street, number, city, country, postalCode: postalCode.replace(/\s/g, ''), query};
}

function matchPoint(payload, address, row) {
  if (payload?.status !== 'OK' || !Array.isArray(payload.results) || payload.results.length !== 1) return null;
  const item = payload.results[0];
  if (!item || item.partial_match || !Array.isArray(item.address_components)) return null;
  const parts = type => item.address_components.filter(c => Array.isArray(c?.types) && c.types.includes(type));
  const routes = parts('route');
  const towns = parts('postal_town');
  const cities = towns.length ? towns : parts('locality');
  if (routes.length !== 1 || norm(routes[0].long_name) !== address.street ||
      cities.length !== 1 || addressCityKey(cities[0].long_name) !== address.city) return null;
  if (address.postalCode && parts('postal_code').some(c =>
    norm(c.long_name).replace(/\s/g, '') !== address.postalCode)) return null;
  if (knownCentroid(address.city, address.country) &&
      parts('country').some(c => !/^(se|sweden|sverige)$/.test(norm(c.short_name || c.long_name)))) return null;

  const numbers = parts('street_number');
  const type = item.geometry?.location_type;
  // Never downgrade a contradictory house number to a street match. A centre
  // is usable only for a route itself, never a district, building or postcode.
  if (type === 'ROOFTOP' || type === 'RANGE_INTERPOLATED') {
    if (numbers.length !== 1 ||
        norm(numbers[0].long_name).replace(/^(\d+) (\p{L})$/u, '$1$2') !== address.number) return null;
  } else if (type !== 'GEOMETRIC_CENTER' || !Array.isArray(item.types) ||
      !item.types.includes('route') || numbers.length !== 0) {
    return null;
  }
  const {lat, lng} = item.geometry.location || {};
  if (![lat,lng,row.latitude,row.longitude].every(Number.isFinite) ||
      Math.abs(lat) > 90 || Math.abs(lng) > 180 || (!lat && !lng)) return null;
  // A homonymous locality far from the original point is not a match.
  const km = 111.32 * Math.hypot(lat - row.latitude,
    (lng - row.longitude) * Math.cos(lat * Math.PI / 180));
  if (km > 35) return null;
  return {latitude:lat, longitude:lng, ...(type === 'ROOFTOP' ? {} : {approximate:true})};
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
  // Drafts have no feed row. Calendar authors can preview only their own
  // input, never a saved band address, feed item or caller-supplied point.
  if (source === 'request_draft' || source === 'calendar_draft') {
    const {bandId, allowApproximate = false} = request.data;
    const fields = ['source', 'address', 'allowApproximate'];
    if (source === 'request_draft') fields.push('bandId');
    if (typeof allowApproximate !== 'boolean' || Object.keys(request.data).some(k => !fields.includes(k))) {
      throw new HttpsError('invalid-argument', 'Invalid draft preview.');
    }
    if (source === 'request_draft') await requireManager(db, bandId, uid);
    await require('./user_safety').assertActive(db, uid);
    if ((await db.ref('accountContentState/' + uid + '/deleting').get()).val() != null) {
      throw new HttpsError('permission-denied', 'This action is unavailable.');
    }
    const target = addressOf({location:address});
    if (!target || !/^[\p{L}\p{M} .,'0-9-]+$/u.test(address)) return null;
    const centre = knownCentroid(target.city, target.country);
    if (!centre) return null;
    return locate(db, uid, key, lookup, target, centre, allowApproximate);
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
  // Older clients treat every returned point as exact. Only clients which
  // understand the approximation flag may receive an estimated position.
  return locate(db, uid, key, lookup, target, row, request.data.allowApproximate === true);
}

async function locate(db, uid, key, lookup, target, row, allowApproximate = false) {
  const lease = await gate.reserveRate(db, uid, Date.now(), bucket);
  try {
    const url = new URL('https://maps.googleapis.com/maps/api/geocode/json');
    url.searchParams.set('address', target.query);
    if (!target.country && knownCentroid(target.city, '')) url.searchParams.set('components', 'country:SE');
    url.searchParams.set('key', key());
    const response = await lookup(url, {signal:AbortSignal.timeout(3500), redirect:'error'});
    if (!response.ok) return null;
    // Do not persist provider data or expose provider labels in the app.
    const point = matchPoint(await response.json(), target, row);
    return point?.approximate && !allowApproximate ? null : point;
  } catch {
    return null;
  } finally {
    await gate.releaseRate(db, lease, bucket);
  }
}

module.exports = {addressOf, matchPoint, resolveMapAddress};
