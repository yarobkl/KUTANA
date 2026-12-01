import test from 'node:test';
import assert from 'node:assert/strict';
import {gateway,appleReader} from './gateway.mjs';
const id='00000000-0000-4000-8000-000000000021', session='a'.repeat(64);
test('a quick application requires a phone and authenticates before reading the verified job', async()=>{
  const calls=[];
  const h=gateway({apple:{publication:async (ref,kind)=>{assert.deepEqual([ref,kind],[id,'job']);return {owner:'_cloudOwner'};}},
    fingerprint:async v=>{assert.equal(v,'_cloudOwner');return 'b'.repeat(64);},
    rpc:async(name,opts)=>{calls.push([name,opts]);return name.endsWith('access')?true:{submitted:true,already_submitted:false};}});
  const req=(data,token=session)=>new Request('https://example.test',{method:'POST',
    headers: token ? {authorization:'Bearer '+token}:undefined,
    body:JSON.stringify({action:'quick_apply',reference:id,given_name:'Camille',family_name:'Exemple',...data})});
  assert.equal((await h(req({phone:'99999999'},''))).status,401);
  assert.equal((await h(req({}))).status,400);
  assert.equal((await h(req({phone:'---'}))).status,400);
  assert.equal(calls.length,0);
  assert.equal((await h(req({phone:'99999999',recruiter:'_untrusted',cv:'nothing'}))).status,200);
  assert.equal(calls.at(-1)[1].p_recruiter,'b'.repeat(64));
  assert.equal(calls.at(-1)[1].p_phone,'99999999');
  assert.equal(calls.at(-1)[1].p_action,'send');
  assert.ok(!JSON.stringify(calls).includes('_untrusted'));
});
test('job lookup requires exact published job, not a marketplace record',async()=>{
  let kind='PublicJob';
  const reader=appleReader({environment:'production',apiToken:'fixture-token',fetcher:async()=>
    Response.json({records:[{recordName:id,recordType:kind,created:{userRecordName:'_cloudOwner'},
      fields:{state:{value:'published'}}}]})});
  assert.equal((await reader.publication(id,'job')).owner,'_cloudOwner');
  kind='PublicListing';
  assert.equal(await reader.publication(id,'job'),null);
});
