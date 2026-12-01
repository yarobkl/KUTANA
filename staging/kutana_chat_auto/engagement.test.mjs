import test from 'node:test';
import assert from 'node:assert/strict';
import {appleReader,gateway} from './gateway.mjs';
const id='00000000-0000-4000-8000-000000000021', session='a'.repeat(64);
const request=(data,token)=>new Request('https://example.test',{method:'POST',
  headers: token ? {authorization:'Bearer '+token}:undefined,
  body:JSON.stringify({action:'engagement',reference:id,kind:'job',...data})});
test('public counts are read-only; authentication and canonical creator protect writes', async()=>{
  const calls=[];
  const handle=gateway({apple:{publication:async (ref,kind)=>ref===id&&kind==='job'?{owner:'_cloudOwner'}:null},
    fingerprint:async v=>{assert.equal(v,'_cloudOwner');return 'b'.repeat(64);},
    rpc:async(name,opts)=>{calls.push([name,opts]);return name.endsWith('access')?true:{views:1,favorites:0,is_favorite:null};}});
  assert.equal((await handle(request({operation:'view'}))).status,401);
  assert.equal((await handle(request({operation:'favorite',favorite:true}))).status,401);
  assert.equal((await handle(request({operation:'favorite',favorite:'yes'},session))).status,400);
  assert.equal(calls.length,0);
  assert.equal((await handle(request({operation:'stats'}))).status,200);
  assert.equal(calls[0][1].p_digest,null);
  assert.equal((await handle(request({operation:'view',kind:'listing'},session))).status,404);
  assert.equal((await handle(request({operation:'favorite',favorite:false, owner:'someone'},session))).status,200);
  assert.equal(calls.at(-1)[1].p_favorite,false);
  assert.equal(calls.at(-1)[1].p_owner,'b'.repeat(64));
});
test('lookup accepts published jobs without listing TTL and rejects expired or wrong kind',async()=>{
  let type='PublicJob';
  const reader=appleReader({environment:'development',apiToken:'fixture-token',fetcher:async()=>{
    return Response.json({records:[{recordName:id,recordType:type,created:{userRecordName:'_cloudOwner'},
      fields:{state:{value:'published'},expiresAt:{value:1}}}]});
  }});
  assert.equal((await reader.publication(id,'job',2)).owner,'_cloudOwner');
  assert.equal(await reader.listing(id,2),null);
  type='PublicListing';
  assert.equal(await reader.publication(id,'job',2),null);
  assert.equal(await reader.listing(id,2),null);
  assert.equal((await reader.listing(id,0)).owner,'_cloudOwner');
});
