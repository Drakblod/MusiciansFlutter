'use strict';
const assert = require('node:assert/strict');
const {addressOf, matchPoint, resolveMapAddress} = require('../map_address');
const {buildEventProjections} = require('../event_projection');

describe('Map View address display', () => {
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
