'use strict';
const assert = require('node:assert/strict');
const {addressOf, matchPoint, resolveMapAddress} = require('../map_address');
const {resolvePublicationLocation} = require('../sub_request_publication_location');
const {buildEventProjections} = require('../event_projection');

describe('Map View address display', () => {
  it('keeps the Flutter lookup in sync with the Firebase city list', () => {
    const {render} = require('../../tool/generate_swedish_cities');
    const file = require('node:path').join(__dirname, '../../lib/data/swedish_cities.dart');
    const dart = require('node:fs').readFileSync(file, 'utf8').replace(/\r\n/g, '\n');
    assert.equal(dart, render(), 'Regenerate with node tool/generate_swedish_cities.js');
  });

  it('publishes every known city and alias at the shared coordinates', () => {
    const seen = new Set();
    for (const point of require('../swedish_cities.json')) {
      assert(Number.isFinite(point.lat) && Math.abs(point.lat) <= 90);
      assert(Number.isFinite(point.lng) && Math.abs(point.lng) <= 180);
      for (const name of [point.name, ...(point.aliases ?? []), ...(point.addressAliases ?? [])]) {
        const key = name.trim().toLowerCase();
        assert(!seen.has(key), 'Duplicate city or alias: ' + name);
        seen.add(key);
        const location = 'Testgatan 1, ' + name;
        const row = resolvePublicationLocation({location}, null, null);
        assert.equal(row.location, location);
        assert.deepEqual([row.city, row.latitude, row.longitude, row.locationPrecision],
          [point.name, point.lat, point.lng, 'city']);
        assert.equal(addressOf(row).city, point.name.toLowerCase());
      }
    }
  });

  it('accepts the same explicit city spellings for publishing and pin lookup', () => {
    for (const [location, city] of [
      ['Ankdammsgatan 32, Solna', 'Solna'],
      ['Ankdammsgatan 32, 171 43 Solna, Sverige', 'Solna'],
      ['Ankdammsgatan 32 Solna', 'Solna'],
      ['Solnavägen 1, Stockholm', 'Stockholm'],
      ['Agavägen 29, Lidingö stad', 'Lidingö'],
      ['Askrikevägen 2, Lidingo', 'Lidingö'],
      ['Askrikevägen 2 A, SE-181 28 Lidingö, Sverige', 'Lidingö'],
      ['Askrikevägen 2A, 181 28, Lidingö, Sverige', 'Lidingö'],
      ['Askrikevägen 2, Lidingö 181 28', 'Lidingö'],
      ['Askrikevägen 2A Lidingö, Sweden', 'Lidingö'],
      ['Askrikevägen 2 A 181 28 Lidingö Sverige', 'Lidingö'],
      ['Askrikevägen 2, SE 18128 Lidingö', 'Lidingö'],
      ['Kungsgatan 63, Stockholmstad', 'Stockholm'],
    ]) {
      const request = resolvePublicationLocation({location}, null, null);
      assert.equal(request.location, location);
      assert.equal(request.city, city);
      assert.equal(request.locationPrecision, 'city');
      assert.equal(addressOf(request).city, city.toLowerCase());
    }
    for (const location of ['Agavägen 29, Lidingön', 'Agavägen 29, Lidingo, France', 'Agavägen 29',
      'Solnavägen 1', 'Testgatan 1, Solnaby', 'Testgatan 1, Solna, Norway',
      'Solna, Stockholm', 'Testgatan 1 Solna, Stockholm',
      'Testgatan 1, Solna, Stockholm', 'Testgatan 1, Solna, Sverige, Stockholm']) {
      assert.throws(() => resolvePublicationLocation({location}, null, null),
        err => err.details?.reason === 'map-address-unresolved');
    }
  });

  it('uses the saved point only for the same Solna address', () => {
    const inline = resolvePublicationLocation({location:'Ankdammsgatan 32 A 171 43 Solna'}, null, null);
    assert.equal(inline.city, 'Solna');
    const location = 'Ankdammsgatan 32, Solna';
    const saved = {location, latitude:59.361, longitude:18.002, locationPrecision:'exact'};
    const same = resolvePublicationLocation({location}, saved, null);
    assert.deepEqual([same.latitude, same.longitude, same.locationPrecision], [59.361, 18.002, 'exact']);
    const changed = resolvePublicationLocation({location:'Ankdammsgatan 34, Solna'}, saved, null);
    assert.deepEqual([changed.latitude, changed.longitude, changed.locationPrecision], [59.36, 18.001, 'city']);
  });

  const row = {location:'Askrikevägen 2, 181 28 Lidingö, Sverige', city:'Lidingö',
    latitude:59.3642, longitude:18.131, locationPrecision:'city',
    showOnMapView:true, mapAddressResolved:true, requestType:'Substitute'};
  const address = addressOf(row);
  const result = {
    geometry:{location_type:'ROOFTOP',location:{lat:59.36,lng:18.14}},
    address_components:[{types:['route'],long_name:'Askrikevägen'},
      {types:['street_number'],long_name:'2'},{types:['postal_town'],long_name:'Lidingö'}],
  };
  const payload = {status:'OK',results:[result]};
  const data = {source:'request',id:'slot',address:row.location,city:row.city};
  const request = {auth:{uid:'alice'},data};
  function dbFor(rows) {
    return {ref:path => ({
      get:async () => ({val:()=>rows[path]}),
      transaction:async f => ({committed:!!f(null)}),
      remove:async()=>{},
    })};
  }
  it('previews a manager draft and resolves the same official band address on the published pin', async () => {
    const place = 'Agavägen 29, Lidingö';
    const draft = {auth:request.auth, data:{source:'request_draft', bandId:'north', address:place}};
    const rows = {
      'Bands/north/Members_band/alice':{Role:'Leader',Status:'active'},
      'Bands/north/Address':place,
      'userSubRequestFeed/alice/slot':{...row,location:'Lidingö',bandId:'north',
        requestType:'New Member',useBandMapAddress:true,mapAddressResolved:false},
    };
    const db = dbFor(rows);
    let calls = 0;
    const resolve = req => resolveMapAddress(req, db, ()=>'synthetic',
      r=>r.requestType==='New Member', async url=>{
        calls++;
        assert.equal(url.searchParams.get('address'), 'agavägen 29, lidingö');
        return {ok:true,json:async()=>({status:'OK',results:[{...result,address_components:[
          {types:['route'],long_name:'Agavägen'}, {types:['street_number'],long_name:'29'},
          {types:['postal_town'],long_name:'Lidingö'},
        ]}]})};
      });
    const expected = {latitude:59.36,longitude:18.14};
    assert.deepEqual(await resolve(draft),expected);
    const visible = {...request,data:{...data,address:'Lidingö'}};
    assert.deepEqual(await resolve(visible),expected);
    // Edit Band may store the street and confirmed city separately.
    rows['Bands/north/Address'] = 'Agavägen 29';
    assert.deepEqual(await resolve(visible),expected);
    await assert.rejects(resolve({...draft,auth:{uid:'bob'}}),{code:'permission-denied'});
    await assert.rejects(resolve({...draft,data:{...draft.data,uid:'alice'}}),{code:'invalid-argument'});
    for (const address of ['Agavägen 29', 'Agavägen, Lidingö','Agavägen 29, Lidingö, France']) {
      assert.equal(await resolve({...draft,data:{...draft.data,address}}),null);
    }
    assert.equal(calls,3);
  });
  it('accepts a separate postal code and spaced house suffix but rejects another number', () => {
    const target = addressOf({location:'Askrikevägen 2A, 181 28, Lidingö, Sweden'});
    const components = result.address_components.map(c=>c.types[0]==='street_number'
      ? {...c,long_name:'2 A'} : c);
    assert.deepEqual(matchPoint({...payload,results:[{...result,address_components:components}]},target,row),
      {latitude:59.36,longitude:18.14});
    assert.equal(matchPoint(payload,target,row),null);
  });
  it('resolves a visible recruitment pin only through the owning band and confirmed city', async () => {
    const member = {...row, location:row.city, requestType:'New Member', bandId:'north',
      mapAddressResolved:false, useBandMapAddress:true};
    const viewer = {auth:{uid:'alice'}, data:{...data,location:row.city,address:row.city,bandId:'south'}};
    const rows = {'userSubRequestFeed/alice/slot':member, 'Bands/north/Address':row.location,
      'Bands/south/Address':'Other 4, Stockholm', 'Bands/north/RehearsalLocation':row.location};
    let calls = 0;
    const resolve = (who = viewer) => resolveMapAddress(who,dbFor(rows),()=>'synthetic',
      x=>x.requestType==='New Member',async url=>{
        calls++;
        assert.equal(url.searchParams.get('address'),address.query);
        return {ok:true,json:async()=>payload};
      });
    assert.deepEqual(await resolve(),{latitude:59.36,longitude:18.14});
    assert.equal(await resolve({...viewer,auth:{uid:'bob'}}),null);
    member.showOnMapView = false;
    assert.equal(await resolve(),null);
    member.showOnMapView = true;
    delete member.useBandMapAddress;
    assert.equal(await resolve(),null);
    member.useBandMapAddress = true;
    for (const invalid of [null, 'Askrikevägen, Lidingö', 'Strandvägen 12, Stockholm']) {
      rows['Bands/north/Address'] = invalid;
      assert.equal(await resolve(),null);
    }
    assert.equal(calls,1);
  });
  it('accepts a unique numbered rooftop, including linked locality and postcode', () => {
    assert.equal(address.city,'lidingö');
    assert.equal(addressOf({...row,location:'Askrikevägen 2'}).city,'lidingö');
    assert.equal(addressOf({...row,location:'Askrikevägen 2, Stockholm'}),null);
    assert.equal(addressOf({...row,location:'Lidingö, Sweden'}),null);
    assert.deepEqual(matchPoint(payload,address,row),{latitude:59.36,longitude:18.14});
  });
  it('normalizes event locality aliases without relaxing the rooftop check', () => {
    const target = addressOf({...row, location:'Askrikevägen 2, 181 28 Lidingo, Sweden'});
    assert.equal(target.query,'askrikevägen 2, 181 28 lidingö, sweden');
    assert.deepEqual(matchPoint(payload,target,row),{latitude:59.36,longitude:18.14});
    assert.equal(addressOf({...row, location:'Askrikevägen 2, Liding'}),null);
    const stockholm = addressOf({location:'Kungsgatan 63, Stockholmstad', city:'Stockholm'});
    assert.equal(stockholm.query,'kungsgatan 63, stockholm');
    assert.equal(matchPoint(payload,stockholm,row),null);
  });
  it('rejects partial, ambiguous, wrong house, street or locality, and city centroids', () => {
    for (const variant of [
      {...result,partial_match:true},
      {...result,geometry:{...result.geometry,location_type:'APPROXIMATE'}},
      {...result,geometry:{...result.geometry,location:{lat:56,lng:18}}},
    ]) assert.equal(matchPoint({status:'OK',results:[variant]},address,row),null);
    for (const part of ['number','street','city']) {
      assert.equal(matchPoint(payload,{...address,[part]:'other'},row),null);
    }
    assert.equal(matchPoint({status:'OK',results:[result,result]},address,row),null);
  });
  it('only uses the viewer feed and never queries hidden, stale, exact or New Member pins', async () => {
    let calls = 0;
    const run = (req, record) => resolveMapAddress(req, dbFor({'userSubRequestFeed/alice/slot':record}),
      ()=>'synthetic', x=>x.requestType==='New Member', async () => {
        calls++;
        return {ok:true,json:async()=>payload};
      });
    await assert.rejects(run({data},row),e=>e.code==='unauthenticated');
    for (const record of [{...row,locationPrecision:'exact'}, {...row,showOnMapView:false},
      {...row,mapAddressResolved:false}, {...row,requestType:'New Member'}, {...row,location:'Other 3'}]) {
      assert.equal(await run(request,record),null);
    }
    assert.equal(await run({...request,auth:{uid:'bob'}},row),null);
    assert.equal(calls,0);
    assert.deepEqual(await run(request,row),{latitude:59.36,longitude:18.14});
    assert.equal(calls,1);
  });
  it('resolves an authorized private event part and fails closed on timeout', async () => {
    const source = 'private_band';
    const db = dbFor({'userMapEventFeed/alice/slot':{...row,source}});
    const run = provider => resolveMapAddress({...request,data:{...data,source}},db,
      ()=>'synthetic',()=>false,provider);
    assert.deepEqual(await run(async()=>({ok:true,json:async()=>payload})),
      {latitude:59.36,longitude:18.14});
    assert.equal(await run(async()=>{throw new Error('timeout');}),null);
  });
  it('public Calendar uses the street when a venue is also present', () => {
    const [item] = buildEventProjections('public_calendar',{...row,location:'The club',
      venueName:'The club',address:row.location,startDateTime:'2030-05-01T18:00:00Z',
      endDateTime:'2030-05-01T21:00:00Z',status:'published',isPublic:true},
      'ev',null,'',new Date('2030-04-01'));
    assert.equal(item.location,row.location);
  });
});
