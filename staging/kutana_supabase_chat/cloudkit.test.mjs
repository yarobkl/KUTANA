import test from "node:test";
import assert from "node:assert/strict";
import {createAppleLookup,createIdentityFingerprint} from "./cloudkit.mjs";
const name="00000000-0000-4000-8000-000000000001";
test("limits the Apple token to reading its owner's proof, and reads public listings anonymously",async ()=>{
  const calls=[];
  const lookup=createAppleLookup({container:"iCloud.fr.yaroconsulting.kutana",environment:"development",
    apiToken:"test-key",fetcher:async(url,request)=>{
      const parsed=new URL(url);
      assert.equal(parsed.origin,"https://api.apple-cloudkit.com");
      assert.equal(parsed.pathname,"/database/1/iCloud.fr.yaroconsulting.kutana/development/public/records/lookup");
      assert.equal(parsed.searchParams.get("ckAPIToken"),"test-key");
      assert.equal(request.redirect,"error");
      calls.push([parsed.searchParams.get("ckWebAuthToken"),JSON.parse(request.body)]);
      return Response.json({records:[{recordName:name}]});
    }});
  await lookup(name,["state","expiresAt"]);
  await lookup("kchat-"+name,["proofVersion"],"once+/=");
  assert.deepEqual(calls,[[null,{records:[{recordName:name}],desiredKeys:["state","expiresAt"]}],
    ["once+/=",{records:[{recordName:"kchat-"+name}],desiredKeys:["proofVersion"]}]]);
  await assert.rejects(lookup(name,["state","expiresAt"],"once"),/Invalid lookup/);
  await assert.rejects(lookup(name,["cv"]),/Invalid lookup/);
  await assert.rejects(lookup("kchat-"+name,["proofVersion"]),/Invalid lookup/);
});
test("CloudKit identity mapping is stable and separated by environment",async ()=>{
  const secret=Buffer.alloc(32,7).toString("base64");
  const dev=createIdentityFingerprint(secret,"development"),prod=createIdentityFingerprint(secret,"production");
  assert.match(await dev(name),/^[0-9a-f]{64}$/);
  assert.equal(await dev(name),await dev(name));
  assert.notEqual(await dev(name),await prod(name));
});
