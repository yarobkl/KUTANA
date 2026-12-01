import test from "node:test";
import assert from "node:assert/strict";
import {gateway} from "./gateway.mjs";

const id="0264f975-95e3-4f90-bd7a-010101010101";
const ref="0264f975-95e3-4f90-bd7a-020202020202";
const secret="b".repeat(64);
const data={action:"moderation_report",id,kind:"listing",reference:ref,reason:"abuse",details:"  Texte de test  "};
const req=(data,token=secret)=>new Request("https://example.test/",{method:"POST",
  ...(token ? {headers:{authorization:"Bearer "+token}} : {}),body:JSON.stringify(data)});

test("signed-in publication report verifies source and accepts only matching database receipt",async()=>{
  let supplied;
  const h=gateway({apiToken:"test",apple:{publication:async (refIn,kind)=>{
    assert.equal(refIn,ref);assert.equal(kind,"listing");return {owner:"_verified",title:"Do not persist"};
  }},fingerprint:async owner=>{assert.equal(owner,"_verified");return "e".repeat(64);},rpc:async (name,args)=>{
    if(name==="kutana_chat_auto_access"){assert.equal(args.p_action,"validate");return true;}
    assert.equal(name,"kutana_moderation_submit");supplied=args;return {id};
  }});
  const result=await h(req(data));
  assert.equal(result.status,200);assert.deepEqual(await result.json(),{id});
  assert.deepEqual(Object.keys(supplied).sort(),["p_digest","p_id","p_kind","p_reference","p_target_owner","p_reason","p_details"].sort());
  assert.equal(supplied.p_target_owner,"e".repeat(64));assert.notEqual(supplied.p_digest,secret);
  assert.equal(supplied.p_details,"Texte de test");
});
test("guest, expired session and disallowed report fields do not read CloudKit or write",async()=>{
  const h=gateway({apiToken:"test",apple:{publication:()=>assert.fail("Unexpected external read")},
    rpc:async(name)=>{
      assert.equal(name,"kutana_chat_auto_access");
      throw {code:"28000"};
    }});
  assert.equal((await h(req(data,null))).status,401);
  assert.equal((await h(req({...data,target_owner:"_extra"}))).status,400);
  assert.equal((await h(req({...data,reason:"technical"}))).status,400);
  assert.equal((await h(req({...data,details:"a".repeat(2001)}))).status,400);
  assert.equal((await h(req(data))).status,401);
});
test("app problems have no target; private conversation relies on database membership",async()=>{
  const h=gateway({apiToken:"test",apple:{publication:()=>assert.fail("Unexpected external read")},rpc:async(name,args)=>{
    assert.equal(name,"kutana_moderation_submit");
    assert.equal(args.p_target_owner,null);
    if(args.p_kind==="appProblem"){assert.equal(args.p_reference,null);return {id};}
    assert.equal(args.p_kind,"conversation");assert.equal(args.p_reference,ref);
    throw {code:"42501"};
  }});
  const appProblem={action:"moderation_report",id,kind:"appProblem",reason:"technical",details:"Test d’aide"};
  assert.equal((await h(req(appProblem))).status,200);
  assert.equal((await h(req({...appProblem,reference:null}))).status,400);
  assert.equal((await h(req({...appProblem,details:"  "}))).status,400);
  assert.equal((await h(req({...data,kind:"conversation"}))).status,404);
});
test("database absence, conflict and rate limit cannot be mistaken for success",async()=>{
  let response;
  const h=gateway({apiToken:"test",apple:{publication:async()=>null},rpc:async(name,args)=>{
    if(name==="kutana_chat_auto_access")return true;
    assert.equal(args.p_target_owner,null);
    if(response instanceof Error || response?.code)throw response;
    return response;
  }});
  for (const [result,status] of [[null,503],[{id:ref},503],[{code:"23505"},409],[{code:"54000"},429],[{code:"42501"},404],[{id},200]]) {
    response=result;
    assert.equal((await h(req(data))).status,status);
  }
});
