import test from "node:test";
import assert from "node:assert/strict";
import {appleReader,gateway} from "./gateway.mjs";
const listing="00000000-0000-4000-8000-000000000001";
const message="00000000-0000-4000-8000-000000000002";
const web="apple-one-time+/=";
const secret="b".repeat(64);
const request=(data,bearer)=>new Request("https://example.test/",{method:"POST",
  ...(bearer?{headers:{authorization:"Bearer "+bearer}}:{}),body:JSON.stringify(data)});
test("a single-use Apple token checks only the current user; listing checks are independent",async()=>{
  const apple=appleReader({environment:"production",apiToken:"test-api-123",fetcher:async(url,req)=>{
    assert.equal(url.origin,"https://api.apple-cloudkit.com");
    assert.equal(req.redirect,"error");
    if(url.pathname.endsWith("/users/caller")){
      assert.equal(req.method,"GET");
      assert.equal(url.searchParams.get("ckWebAuthToken"),web);
      return Response.json({users:[{userRecordName:"_owner"}]});
    }
    assert.equal(url.searchParams.get("ckWebAuthToken"),null);
    assert.deepEqual(JSON.parse(req.body).desiredKeys,["state","expiresAt","title"]);
    return Response.json({records:[{recordName:listing,recordType:"PublicListing",created:{userRecordName:"_seller"},
      fields:{owner:{value:"_wrong"},state:{value:"published"},expiresAt:{value:2300000000000},title:{value:"Parfums"}}}]});
  }});
  assert.equal(await apple.owner(web),"_owner");
  assert.deepEqual(await apple.listing(listing),{owner:"_seller",title:"Parfums"});
});
test("session is tied only to Apple’s verified identity and opaque tokens stay out of storage",async()=>{
  let supplied;
  const h=gateway({apiToken:"test-api-123",apple:{owner:async t=>t===web?"_verified":null},
    fingerprint:async v=>{assert.equal(v,"_verified");return "a".repeat(64);},
    rpc:async(name,args)=>{assert.equal(name,"kutana_chat_auto_session");supplied=args;return true;}});
  assert.equal((await h(request({action:"session",owner:"_attacker"}))).status,401);
  const a=await h(request({action:"session",web_auth_token:web,owner:"_attacker"}));
  assert.equal(a.status,200);
  const d=await a.json();
  assert.match(d.token,/^[0-9a-f]{64}$/);assert.notEqual(supplied.p_digest,d.token);
  assert.equal(supplied.p_owner,"a".repeat(64));
});
test("no invite or seller activation is required; unauthenticated callers do not even read Apple",async()=>{
  let reads=0;
  const h=gateway({apiToken:"test-api-123",apple:{listing:async()=>{reads++;return {owner:"_seller",title:"Parfums"};}},
    fingerprint:async v=>{assert.equal(v,"_seller");return "c".repeat(64);},
    rpc:async(_,args)=>{
      if(args.p_action==="validate")return true;
      assert.equal(args.p_action,"send_listing");
      assert.equal(args.p_peer,"c".repeat(64));
      assert.equal(args.p_body,"Bonjour");
      return {id:message,mine:true,thread_id:listing};
    }});
  const data={action:"send_listing",reference:listing,id:message,body:" Bonjour ",peer:"_forged"};
  assert.equal((await h(request(data))).status,401);
  assert.equal(reads,0);
  assert.equal((await h(request(data,secret))).status,200);
  assert.equal(reads,1);
});
test("expired session cannot resolve listings; denied threads stay indistinguishable",async()=>{
  const h=gateway({apiToken:"test-api-123",apple:{listing:()=>assert.fail("Apple read before session check")},
    rpc:async(_,args)=>{throw {code:args.p_action==="validate"?"28000":"42501"};}});
  assert.equal((await h(request({action:"open_listing",reference:listing},secret))).status,401);
  assert.equal((await h(request({action:"messages",reference:listing},secret))).status,404);
});

test("receipt route sends only a verified action and exact thread and anchor to the private database",async()=>{
  const h=gateway({apiToken:"test-api-123",rpc:async(_,args)=>{
    assert.equal(args.p_action,"read");assert.equal(args.p_reference,listing);
    assert.equal(args.p_id,message);assert.equal(args.p_peer,undefined);return true;
  }});
  assert.equal((await h(request({action:"read",reference:listing,id:message,peer:"_forged"},secret))).status,200);
  assert.equal((await h(request({action:"read",reference:listing},secret))).status,400);
});

test("caller accepts the documented nested iCloud lookup identity and rejects disagreement",async()=>{
  let user={lookupInfo:{userRecordName:"_owner"}};
  const apple=appleReader({environment:"production",apiToken:"test-api-123",fetcher:async()=>Response.json({users:[user]})});
  assert.equal(await apple.owner("test-web-token"),"_owner");
  user={userRecordName:"_owner",lookupInfo:{userRecordName:"_other"}};
  assert.equal(await apple.owner("test-web-token"),null);
  user={lookupInfo:{emailAddress:"not-used@example.test"}};
  assert.equal(await apple.owner("test-web-token"),null);
});
