import test from 'node:test';
import assert from 'node:assert/strict';
import {appleReader,gateway} from './gateway.mjs';
const id='00000000-0000-4000-8000-000000000022', token='fixture-token-for-icloud';
test('proof uses only the Apple-authenticated record and rejects stale or ownerless proof',async()=>{
  let now=1800000000000;
  let record={recordName:'kchat-'+id,recordType:'ChatIdentityProof',
    zoneID:{zoneName:'_defaultZone'},created:{timestamp:now-1000,userRecordName:'_verified'},
    fields:{proofVersion:{value:1},owner:{value:'not_trusted'}}};
  const apple=appleReader({environment:'production',apiToken:'fixture-api-token',fetcher:async(url,request)=>{
    assert.match(url.pathname,/records\/lookup$/);
    assert.equal(url.searchParams.get('ckWebAuthToken'),token);
    assert.deepEqual(JSON.parse(request.body),{records:[{recordName:'kchat-'+id}],desiredKeys:['proofVersion']});
    return Response.json({records:[record]});
  }});
  assert.equal(await apple.proof(id,token,now),'_verified');
  assert.equal(await apple.proof(id,token,now+200000),null);
  record.created.userRecordName='_defaultOwner';
  assert.equal(await apple.proof(id,token,now),null);
});
test('session grant requires verified proof and its one-time consumption',async()=>{
  let count=0;
  const h=gateway({apple:{proof:async (ref,proofToken)=>ref===id&&proofToken===token?'_verified':null},
    fingerprint:async v=>{assert.equal(v,'_verified');return 'd'.repeat(64);},rpc:async(name,opts)=>{
      assert.equal(name,'kutana_chat_auto_proof_session');
      assert.equal(opts.p_proof,id);
      assert.equal(opts.p_owner,'d'.repeat(64));
      return ++count===1;
    }});
  const req=(web_auth_token)=>new Request('https://example.test',{method:'POST',
    body:JSON.stringify({action:'proof_session',reference:id,web_auth_token,owner:'not_trusted'})});
  assert.equal((await h(req("wrong-token"))).status,401);
  assert.equal((await h(req(token))).status,200);
  assert.equal((await h(req(token))).status,401);
});
