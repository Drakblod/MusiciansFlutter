'use strict';

// This offline catalogue also generates Flutter's synchronous lookup tables.
// After editing the JSON run: node tool/generate_swedish_cities.js
const cities = require('./swedish_cities.json');
const byName = new Map();
const addressAliases = new Map();
const key = value => String(value ?? '').normalize('NFC').trim().toLowerCase().replace(/\s+/gu, ' ');

for (const city of cities) {
  for (const name of [city.name, ...(city.aliases ?? [])]) byName.set(key(name), city);
  for (const alias of city.addressAliases ?? []) addressAliases.set(key(alias), key(city.name));
}

// Lookup only. Mirror LocationService._addressLookupText. The saved label
// and address used to authorize the lookup must remain unchanged.
function addressLookupText(value) {
  return value.trim().replace(/\s+/gu, ' ').replace(/\s*,\s*/gu, ',')
    .replace(/(^|[ ,])se[- ](?=\d{3} ?\d{2}(?:[ ,]|$))/giu, '$1')
    .replace(/ (sweden|sverige)$/iu, ',$1')
    .replace(/,([\p{L}\p{M} .-]+) (\d{3} ?\d{2})(?=,|$)/u, ',$2 $1');
}

function addressCityKey(value) {
  const name = key(value);
  const city = byName.get(name);
  return city ? key(city.name) : addressAliases.get(name) ?? name;
}

// Match the entire locality. "Solnavägen" is not evidence for Solna.
function resolveKnownCityCentroid(label) {
  return byName.get(addressCityKey(label)) ?? null;
}

module.exports = { byName, addressAliases, addressCityKey, addressLookupText, resolveKnownCityCentroid };
