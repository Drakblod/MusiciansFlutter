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

function addressCityKey(value) {
  const name = key(value);
  const city = byName.get(name);
  return city ? key(city.name) : addressAliases.get(name) ?? name;
}

// Match the entire locality. "Solnavägen" is not evidence for Solna.
function resolveKnownCityCentroid(label) {
  return byName.get(addressCityKey(label)) ?? null;
}

module.exports = { byName, addressAliases, addressCityKey, resolveKnownCityCentroid };
