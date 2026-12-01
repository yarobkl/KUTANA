import test from "node:test";
import assert from "node:assert/strict";
import {createPublicKey, createHash, verify, generateKeyPairSync} from "node:crypto";
import {createAppleLookup,createIdentityFingerprint} from "./cloudkit.mjs";
const name="00000000-0000-4000-8000-000000000001";
test("signs a fixed CloudKit endpoint and requests only public catalog metadata",async ()=>{
  const {publicKey,privateKey}=generateKeyPairSync("ec",{namedCurve:"prime256v1"});
  const lookup=createAppleLookup({container:"iCloud.fr.yaroconsulting.kutana",environment:"development",
    privateKey:privateKey.export({format:"pem",type:"pkcs8"}),keyID:"test-key",now:()=>1800000000123,
    fetcher:async(url,request)=>{
      const parsed=new URL(url);
      assert.equal(parsed.origin,"https://api.apple-cloudkit.com");
      assert.equal(parsed.pathname,"/database/1/iCloud.fr.yaroconsulting.kutana/development/public/records/lookup");
      assert.equal(request.redirect,"error");
      const date=request.headers["X-Apple-CloudKit-Request-ISO8601Date"];
      assert.ok(date.endsWith("Z")&&!date.includes("."));
      const digest=createHash("sha256").update(request.body).digest("base64");
      const signature=Buffer.from(request.headers["X-Apple-CloudKit-Request-SignatureV1"],"base64");
      assert.equal(verify("sha256",Buffer.from(date+":"+digest+":"+parsed.pathname),createPublicKey(publicKey.export({type:"spki",format:"pem"})),signature),true);
      assert.deepEqual(JSON.parse(request.body),{records:[{recordName:name}],desiredKeys:["state","expiresAt"]});
      return Response.json({records:[{recordName:name}]});
    }});
  assert.equal((await lookup(name,["state","expiresAt"])).recordName,name);
  await assert.rejects(lookup(name,["cv"]),/Invalid lookup/);
});
test("CloudKit identity mapping is stable and separated by environment",async ()=>{
  const secret=Buffer.alloc(32,7).toString("base64");
  const dev=createIdentityFingerprint(secret,"development"),prod=createIdentityFingerprint(secret,"production");
  assert.match(await dev(name),/^[0-9a-f]{64}$/);
  assert.equal(await dev(name),await dev(name));
  assert.notEqual(await dev(name),await prod(name));
});
