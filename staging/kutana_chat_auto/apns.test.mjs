import assert from "node:assert/strict";
import test from "node:test";
import {apnsPayload,apnsProvider} from "./apns.mjs";
const id="84844c08-e71f-4732-8980-1c53eb769a12";
test("locked payload exposes only generic text, a category and the opaque alert ID",()=>{
  const p=apnsPayload(id,"message");assert.deepEqual(p,{aps:{alert:{title:"KUTANA",body:"Nouveau message"},category:"KUTANA_MESSAGE_V1",sound:"default"},kutana_event_id:id});
  assert.equal(apnsPayload(id,"quick_application").aps.category,"KUTANA_APPLICATION_V1");
  assert.throws(()=>apnsPayload(id,"__proto__"));
  assert.throws(()=>apnsPayload("other-device","message"));
});
test("provider attaches production topic, stable ID and verifiable ES256 authorization",async()=>{
  const {privateKey,publicKey}=await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
  const pem="-----BEGIN PRIVATE KEY-----\n"+btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.exportKey("pkcs8",privateKey))))+"\n-----END PRIVATE KEY-----";
  const seen=[];
  const provider=apnsProvider({keyId:"TESTKEY123",teamId:"TESTTEAM12",privateKey:pem,
    fetcher:async(url,params)=>{seen.push({url,params});return seen.length===1?new Response(null,{status:200}):
      new Response(JSON.stringify({reason:"Unregistered"}),{status:410});}});
  const job={deviceToken:"a1".repeat(32),eventId:id,deliveryId:id,kind:"message"};
  assert.equal((await provider(job)).outcome,"accepted");
  assert.equal((await provider(job)).outcome,"unregistered");
  const [{url,params:{headers,body}}]=seen;
  assert.equal(url,"https://api.push.apple.com/3/device/"+job.deviceToken);
  assert.equal(headers["apns-topic"],"fr.yaroconsulting.kutana");
  assert.equal(headers["apns-id"],id);
  assert.equal(headers.authorization,seen[1].params.headers.authorization);
  assert.deepEqual(JSON.parse(body),apnsPayload(id,"message"));
  const [h,p,s]=headers.authorization.slice(7).split(".");
  assert.ok(await crypto.subtle.verify({name:"ECDSA",hash:"SHA-256"},publicKey,
    Buffer.from(s,"base64url"),new TextEncoder().encode(h+"."+p)));
});
