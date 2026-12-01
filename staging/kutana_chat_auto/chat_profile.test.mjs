import test from "node:test";
import assert from "node:assert/strict";
import {gateway} from "./gateway.mjs";
const first="00000000-0000-4000-8000-000000000022";
const second="00000000-0000-4000-8000-000000000023";
const request=(data,key=true)=>new Request("https://fixture.invalid",
  {method:"POST",headers:key?{authorization:"Bearer "+"a".repeat(64)}:{},
   body:JSON.stringify({action:"chat_profile",...data})});

test("profile lookup resolves exact listing owner, not its title or client input",async()=>{
  let lookups=0;
  const h=gateway({apiToken:"not-a-real-token",apple:{listing:async id=>{
    lookups++; return {owner:id===first?"owner-a":"owner-b",title:"Même annonce"};
  }},fingerprint:async id=>"bound:"+id,rpc:async (name,args)=>{
    if(name==="kutana_chat_auto_access")return true;
    return {display_name:args.p_peer};
  }});
  assert.equal((await h(request({operation:"listing",reference:first},false))).status,401);
  assert.equal((await h(request({operation:"listing",reference:first,peer:"spoof"}))).status,400);
  assert.equal(lookups,0);
  assert.deepEqual(await (await h(request({operation:"listing",reference:first}))).json(),{display_name:"bound:owner-a"});
  assert.deepEqual(await (await h(request({operation:"listing",reference:second}))).json(),{display_name:"bound:owner-b"});
});

test("thread access uses only the requested thread, and only chosen alias can be stored",async()=>{
  const h=gateway({apple:{listing:async()=>{throw Error("Unexpected listing")}},rpc:async (_,args)=>{
    if(args.p_operation==="thread"){assert.equal(args.p_reference,first);throw {code:"42501"}}
    return {display_name:args.p_name,avatar_jpeg:args.p_avatar};
  }});
  assert.equal((await h(request({operation:"thread",reference:first}))).status,404);
  assert.equal((await h(request({operation:"save",display_name:"test@example.invalid"}))).status,400);
  assert.equal((await h(request({operation:"save",display_name:"+33612345678"}))).status,400);
  assert.deepEqual(await (await h(request({operation:"save",display_name:" Camille ",avatar_jpeg:"/9j/2Q=="}))).json(),
    {display_name:"Camille",avatar_jpeg:"/9j/2Q=="});
});
