const { HttpsError } = require('firebase-functions/v2/https');
const { isDeepStrictEqual } = require('node:util');

const text = (record, upper, lower) => (record?.[upper] ?? record?.[lower] ?? '').toString().trim();
const normalize = value => String(value ?? '').normalize('NFKC').toLowerCase().trim().replace(/\s+/gu, ' ');
const sweden = /^(sweden|sverige|se)$/i;

const publicationLocalities = new Map([
  // Approximate point for the Lidingö urban area (Wikidata Q54349).
  ['lidingö', { lat: 59.3642, lng: 18.1310, name: 'Lidingö' }],
]);

function parseLocality(label) {
  const [city = '', country = ''] = label.split(',').map(part => part.trim())
    .filter(part => part && !/^\d{3}\s?\d{2}$/u.test(part));
  // The event editor and resolveMapAddress accept these whole-city names.
  // Never rewrite the entered street label or infer a foreign locality.
  const town = city.replace(/^\d{3}\s?\d{2}\s+/u, '');
  if (!country || sweden.test(country)) {
    const key = normalize(town);
    if (['lidingo', 'lidingo stad', 'lidingö stad'].includes(key)) return { city: 'Lidingö', country };
    if (['stockholmstad', 'stockholm stad', 'stockholms stad'].includes(key)) return { city: 'Stockholm', country };
  }
  return { city: town, country };
}

function addressLocality(address) {
  const [first, ...parts] = address.split(',').map(part => part.trim()).filter(Boolean);
  if (!first) return null;
  const numberedStreet = /^.+\s+\d+(?:\s?\p{L})?$/u.test(first);
  const suffix = first.match(/^.+?\s+\d+\p{L}?\s+(\p{L}.*)$/u)?.[1];
  if (parts.length === 1 && sweden.test(parts[0])) {
    return { city: numberedStreet ? '' : suffix || first, country: parts[0] };
  }
  if (parts.length) return parseLocality(parts.join(','));
  return suffix && !numberedStreet ? parseLocality(suffix) : null;
}

function knownCentroid(city, country, knownCity) {
  if (!city || (country && !sweden.test(country))) return null;
  const label = normalize(city);
  const point = publicationLocalities.get(label) ?? knownCity(city);
  if (!point || (label !== normalize(point.name) && !(label === 'gothenburg' && point.name === 'Göteborg'))) {
    return null;
  }
  return { latitude: point.lat, longitude: point.lng, city: point.name, precision: 'city' };
}

function savedLocality(record, knownCity) {
  const city = text(record, 'City', 'city');
  if (city) return parseLocality(city);
  const address = text(record, 'Location', 'location');
  const explicit = addressLocality(address);
  if (explicit?.city) return explicit;
  return text(record, 'LocationPrecision', 'locationPrecision') === 'city' || knownCentroid(address, '', knownCity)
    ? parseLocality(address) : null;
}

function eventSchedule(event) {
  if (event?.Rehearsals != null && event.rehearsals != null &&
      !isDeepStrictEqual(event.Rehearsals, event.rehearsals)) return [];
  const items = event?.rehearsals ?? event?.Rehearsals;
  return items && typeof items === 'object' ? Object.values(items).filter(Boolean) : [];
}

function eventLocality(event, schedule, knownCity) {
  const root = savedLocality(event, knownCity);
  if (root?.city) return root;
  const locations = schedule.map(item => savedLocality(item, knownCity));
  const [first] = locations;
  return first?.city && locations.every(location =>
    normalize(location?.city) === normalize(first.city) && normalize(location?.country) === normalize(first.country))
    ? first : null;
}

function savedPoint(record) {
  const coordinate = value => typeof value === 'string' && value.trim() ? Number(value) : value;
  const latitude = coordinate(record?.Latitude ?? record?.latitude);
  const longitude = coordinate(record?.Longitude ?? record?.longitude);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude) ||
      Math.abs(latitude) > 90 || Math.abs(longitude) > 180 || (latitude === 0 && longitude === 0)) return null;
  const precision = text(record, 'LocationPrecision', 'locationPrecision') === 'city' ? 'city' : 'exact';
  return { latitude, longitude, precision };
}

function pointForAddress(record, address, locality, knownCity) {
  if (!address || normalize(text(record, 'Location', 'location')) !== normalize(address)) return null;
  const saved = savedLocality(record, knownCity);
  if (saved?.city && locality?.city && normalize(saved.city) !== normalize(locality.city)) return null;
  const point = savedPoint(record);
  return point && { ...point, city: saved?.city || locality?.city };
}

function resolvePublicationLocation(slot, existing, event, knownCity) {
  const address = text(slot, 'Location', 'location');
  const schedule = eventSchedule(event);
  const linked = eventLocality(event, schedule, knownCity);
  const explicit = addressLocality(address);
  const addressCity = explicit?.city ? null : knownCentroid(address, '', knownCity);
  const linkedMatchesCountry = !explicit?.country || !linked?.country ||
    normalize(explicit.country) === normalize(linked.country) || (sweden.test(explicit.country) && sweden.test(linked.country));
  const locality = explicit?.city ? explicit : addressCity || (linkedMatchesCountry ? linked : null);
  const records = [existing, event, ...(schedule.length === 1 ? schedule : [])];

  // Only saved coordinates associated with this address can supply an exact pin.
  let point = records.map(record => pointForAddress(record, address, locality, knownCity)).find(Boolean);
  if (!point) point = addressCity || knownCentroid(locality?.city, explicit?.country || locality?.country, knownCity);
  if (!point && locality?.city) {
    for (const record of records.slice(1)) {
      const saved = savedLocality(record, knownCity);
      const country = explicit?.country || locality.country;
      if (normalize(saved?.city) !== normalize(locality.city) ||
          (country && normalize(saved?.country) !== normalize(country))) continue;
      const cityPoint = savedPoint(record);
      if (cityPoint?.precision === 'city') {
        point = { ...cityPoint, city: saved.city };
        break;
      }
    }
  }
  if (!address || !point) {
    throw new HttpsError('failed-precondition',
      'Add or correct the locality in the address, or turn off map visibility to publish in the list.',
      { reason: 'map-address-unresolved' });
  }
  return {
    ...slot,
    Location: address, location: address,
    City: point.city || null, city: point.city || null,
    Latitude: point.latitude, latitude: point.latitude,
    Longitude: point.longitude, longitude: point.longitude,
    LocationPrecision: point.precision, locationPrecision: point.precision,
    LocationStatus: 'resolved', locationStatus: 'resolved',
    mapAddressResolved: true,
  };
}

module.exports = { resolvePublicationLocation, knownCentroid };
