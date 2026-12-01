import test from "node:test";
import assert from "node:assert/strict";
import {createGateway} from "./gateway.mjs";
const me="00000000-0000-4000-8000-000000000001";
const listing="00000000-0000-4000-8000-000000000002";
const op="00000000-0000-4000-8000-000000000003";
const challenge="00000000-0000-4000-8000-000000000004";
const now=1800000000000;
const request=(data,token="valid")=>new Request("https://chat.test/api",{method:"POST",
  headers:{authorization:"Bearer "+token},body:JSON.stringify(data)});
function setup({records,call,auth}={}) {
  const calls=[];
  const h=createGateway({authenticate:auth ?? (async token=>token==="valid"?me:null),
    appleLookup:records ?? (async ()=>null),fingerprint:async id=>"hashed:"+id,now:()=>now,
    callService:async (name,args)=>{calls.push([name,args]);return call?.(name,args);}});
  return {h,calls};
}
test("rejects an unauthenticated caller before DB or Apple access",async ()=>{
  const {h,calls}=setup({records:()=>assert.fail("Apple lookup should not run")});
  assert.equal((await h(request({action:"challenge"},"invalid"))).status,401);
  assert.deepEqual(calls,[]);
});
test("binds only the CloudKit system creator to the authenticated caller",async ()=>{
  const {h,calls}=setup({records:async(name,keys,token)=>{
    assert.equal(token,"one-time-token");assert.deepEqual(keys,["proofVersion"]);assert.equal(name,"kchat-"+challenge);
    return {recordName:name,recordType:"ChatIdentityProof",created:{timestamp:now-10000,userRecordName:"system_owner"},
      fields:{proofVersion:{value:1},owner:{value:"wrong_owner"}}};
  },call:()=>true});
  assert.equal((await h(request({action:"bind",webAuthToken:"one-time-token",challenge,user:"injected"}))).status,200);
  assert.deepEqual(calls,[["kutana_chat_bind_proof",{p_user:me,p_challenge:challenge,p_cloudkit_hash:"hashed:system_owner"}]]);
});
test("rejects stale proofs and inactive listings without service calls",async ()=>{
  const {h,calls}=setup({records:async name=>name.startsWith("kchat-")
    ?{recordName:name,recordType:"ChatIdentityProof",created:{timestamp:now-200000,userRecordName:"peer"},fields:{proofVersion:{value:1}}}
    :{recordName:name,recordType:"PublicListing",created:{userRecordName:"peer"},fields:{state:{value:"published"},expiresAt:{value:now-1}}}});
  assert.equal((await h(request({action:"bind",webAuthToken:"one-time-token",challenge}))).status,403);
  assert.equal((await h(request({action:"send_listing",listing,operation:op,message:"Bonjour"}))).status,404);
  assert.deepEqual(calls,[]);
});
test("passes only the verified listing creator and confirms the same message ID",async ()=>{
  const {h,calls}=setup({records:async name=>({recordName:name,recordType:"PublicListing",created:{userRecordName:"peer"},
    fields:{state:{value:"published"},expiresAt:{value:now+60000},ownerID:{value:"attacker"}}}),
    call:()=>[{sender_id:me,message_id:op,body:"Bonjour"}]});
  const result=await h(request({action:"send_listing",listing,operation:op,message:" Bonjour ",peer:"injected"}));
  assert.equal(result.status,200);
  assert.deepEqual(calls,[["kutana_chat_start_verified",{p_user:me,p_peer_hash:"hashed:peer",p_id:op,p_body:"Bonjour"}]]);
});

test("does not ask Apple to read a private proof without user authorization",async ()=>{
  const {h,calls}=setup({records:()=>assert.fail("Apple lookup should not run")});
  assert.equal((await h(request({action:"bind",challenge}))).status,400);
  assert.deepEqual(calls,[]);
});
