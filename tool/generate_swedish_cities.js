'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { byName, addressAliases } = require('../firebase_functions/swedish_cities');

function render() {
  const quote = value => "'" + value.replace(/['$\\]/g, c => '\\' + c) + "'";
  const lines = [
    '// Generated from firebase_functions/swedish_cities.json. Do not edit.',
    '// Run node tool/generate_swedish_cities.js to update.',
    'const swedishCities = <String, ({double lat, double lng, String name})>{',
  ];
  for (const [key, { lat, lng, name }] of byName) {
    lines.push('  ' + quote(key) + ': (lat: ' + lat + ', lng: ' + lng + ', name: ' + quote(name) + '),');
  }
  lines.push('};', '', 'const swedishAddressAliases = <String, String>{');
  for (const [alias, key] of addressAliases) lines.push('  ' + quote(alias) + ': ' + quote(key) + ',');
  return lines.concat('};', '').join('\n');
}

if (require.main === module) {
  const file = path.join(__dirname, '../lib/data/swedish_cities.dart');
  if (process.argv.includes('--check')) {
    if (fs.readFileSync(file, 'utf8').replace(/\r\n/g, '\n') !== render()) {
      throw new Error('City list out of date. Run node tool/generate_swedish_cities.js');
    }
  } else {
    fs.writeFileSync(file, render());
  }
}

module.exports = { render };
