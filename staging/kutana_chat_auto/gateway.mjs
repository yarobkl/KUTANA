import {moderationReport} from "./moderation.mjs";

const utf8=new TextEncoder();
const uuid=(v)=>typeof v==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const token=(v)=>typeof v==="string"&&v.length>=8&&v.length<=4096&&/^[!-~]+$/.test(v);
const appleUser=(v)=>typeof v==="string"&&v!=="_defaultOwner"&&v!=="__defaultOwner__"&&/^[A-Za-z0-9_.-]{1,200}$/.test(v);
const hex=(bytes)=>Array.from(bytes,b=>b.toString(16).padStart(2,"0")).join("");
const digest=async(text)=>hex(new Uint8Array(await crypto.subtle.digest("SHA-256",utf8.encode(text))));
const response=(n,b)=>new Response(JSON.stringify(b),{status:n,headers:{"content-type":"application/json","cache-control":"no-store"}});
const smallBody=async(req)=>{
  const reader=req.body?.getReader();
  if(!reader) throw Error();
  const dec=new TextDecoder("utf-8",{fatal:true});let text="",n=0;
  try {
    for(;;) {
      const {done,value}=await reader.read();
      if(done) return JSON.parse(text+dec.decode());
      if((n+=value.byteLength)>28000){await reader.cancel();throw Error();}
      text+=dec.decode(value,{stream:true});
    }
  } finally {reader.releaseLock();}
};

export function appleReader({environment,apiToken,fetcher=fetch,diagnose=()=>{}}) {
  if(!["development","production"].includes(environment)||!token(apiToken))throw Error("Invalid configuration");
  const base="https://api.apple-cloudkit.com/database/1/iCloud.fr.yaroconsulting.kutana/"+environment+"/public/";
  async function read(path,body,webAuth) {
    const url=new URL(base+path);
    url.searchParams.set("ckAPIToken",apiToken);
    if(webAuth)url.searchParams.set("ckWebAuthToken",webAuth);
    const r=await fetcher(url,{method:body?"POST":"GET",body:body?JSON.stringify(body):undefined,redirect:"error",
      signal:AbortSignal.timeout(6000),
      headers:{"content-type":"text/plain","cache-control":"no-store","origin":"https://xwhjzftrzikgqweowtus.supabase.co"}});
    if([400,401,403].includes(r.status)&&webAuth){
      diagnose("caller_http_"+r.status);
      return null;
    }
    if(!r.ok)throw Error("CloudKit unavailable");
    return r.json();
  }
  return {
    async owner(webAuth) {
      if(!token(webAuth))return null;
      const r=await read("users/caller",null,webAuth);
      if(!r)return null;
      const identity=Array.isArray(r.users)&&r.users.length===1?r.users[0]:null;
      const direct=identity?.userRecordName, nested=identity?.lookupInfo?.userRecordName;
      if(r.serverErrorCode||!identity||identity.serverErrorCode||
         (direct!=null&&nested!=null&&direct!==nested)||!appleUser(direct??nested)){
        diagnose(r.serverErrorCode||identity?.serverErrorCode?"caller_apple_error":"caller_identity_unavailable");
        return null;
      }
      return direct??nested;
    },
    async proof(reference,webAuth,now=Date.now()) {
      if(!uuid(reference)||!token(webAuth))return null;
      const name="kchat-"+reference.toLowerCase();
      const r=await read("records/lookup",{records:[{recordName:name}],desiredKeys:["proofVersion"]},webAuth);
      const record=Array.isArray(r?.records)&&r.records.length===1?r.records[0]:null;
      const author=record?.created?.userRecordName;
      const created=record?.created?.timestamp;
      if(r?.serverErrorCode||record?.serverErrorCode||record?.deleted||
         record?.recordType!=="ChatIdentityProof"||record.recordName!==name||
         (record.zoneID&&record.zoneID.zoneName!=="_defaultZone")||
         typeof created!=="number"||!Number.isFinite(created)||now-created < -15000||now-created > 180000||
         record.fields?.proofVersion?.value!==1||!appleUser(author)){
        diagnose("proof_unavailable");
        return null;
      }
      return author;
    },
    async listing(id,now=Date.now()) { return this.publication(id,"listing",now); },
    async publication(id,kind,now=Date.now()) {
      if(!["job","listing"].includes(kind))return null;
      const recordType=kind==="job"?"PublicJob":"PublicListing";
      if(!uuid(id))return null;
      const name=id.toLowerCase();
      const r=await read("records/lookup",{records:[{recordName:name}],desiredKeys:["state","expiresAt","title"]},null);
      const v=r?.records?.length===1?r.records[0]:null;
      const owner=v?.created?.userRecordName;
      if(v?.recordName!==name||v?.recordType!==recordType||v?.deleted||v?.serverErrorCode||
        (v?.zoneID&&v.zoneID.zoneName!=="_defaultZone")||!appleUser(owner)||v?.fields?.state?.value!=="published"||
        (kind==="listing"&&(typeof v?.fields?.expiresAt?.value!=="number"||v.fields.expiresAt.value<=now)))return null;
      const title=v.fields.title?.value;
      return {owner,title:typeof title==="string"?[...title].slice(0,80).join(""):null};
    }
  };
}

export function gateway({apple,apiToken,fingerprint,rpc,wakePush=()=>{}}) {
  return async(req)=>{
    if(req.method!=="POST")return response(405,{error:"method_not_allowed"});
    let input;
    try{input=await smallBody(req);}catch{return response(400,{error:"invalid_request"});}
    if(!input||typeof input!=="object"||Array.isArray(input))return response(400,{error:"invalid_request"});
    try {
      if(input.action==="configuration")return response(200,{apple_api_token:apiToken});
      if(input.action==="session"){
        const owner=await apple.owner(input.web_auth_token);
        if(!appleUser(owner))return response(401,{error:"apple_identity"});
        const secret=hex(crypto.getRandomValues(new Uint8Array(32)));
        const ok=await rpc("kutana_chat_auto_session",{p_owner:await fingerprint(owner),p_digest:await digest(secret)});
        if(ok!==true)throw Error("Session not confirmed");
        return response(200,{token:secret,expires_in:900});
      }
      if(input.action==="proof_session"){
        if(!uuid(input.reference)||!token(input.web_auth_token))return response(400,{error:"invalid_request"});
        const owner=await apple.proof(input.reference,input.web_auth_token);
        if(!appleUser(owner))return response(401,{error:"apple_identity"});
        const secret=hex(crypto.getRandomValues(new Uint8Array(32)));
        const ok=await rpc("kutana_chat_auto_proof_session",{p_proof:input.reference,
          p_owner:await fingerprint(owner),p_digest:await digest(secret)});
        if(ok!==true)return response(401,{error:"apple_identity"});
        return response(200,{token:secret,expires_in:900});
      }
      const secret=/^Bearer ([0-9a-f]{64})$/.exec(req.headers.get("authorization")??"")?.[1];
      if(input.action==="engagement"){
        if(!uuid(input.reference)||!["job","listing"].includes(input.kind)||
          !["stats","view","favorite"].includes(input.operation)||
          (input.operation==="favorite"?typeof input.favorite!=="boolean":input.favorite!==undefined))
          return response(400,{error:"invalid_request"});
        const hasAuth=req.headers.has("authorization");
        if(!secret&&(hasAuth||input.operation!=="stats"))return response(401,{error:"bad_session"});
        const d=secret?await digest(secret):null;
        if(d&&await rpc("kutana_chat_auto_access",{p_digest:d,p_action:"validate"})!==true)
          return response(401,{error:"bad_session"});
        const publication=await apple.publication(input.reference,input.kind);
        if(!publication)return response(404,{error:"publication_unavailable"});
        return response(200,await rpc("kutana_publication_engagement",{p_kind:input.kind,
          p_reference:input.reference,p_action:input.operation,p_digest:d,
          p_owner:await fingerprint(publication.owner),p_favorite:input.favorite??null}));
      }
      if(input.action==="push_device"){
        const remove=input.operation==="remove";
        if((!remove&&input.operation!=="register")||
           !/^[0-9a-f]{64}$/.test(input.installation??"")||
           Object.keys(input).some(k=>!["action","operation","installation","token","messages","applications"].includes(k))||
           (remove?[input.token,input.messages,input.applications].some(v=>v!==undefined):
            !/^(?:[0-9a-f]{2}){16,128}$/.test(input.token??"")||!["boolean","boolean"].every((t,i)=>typeof [input.messages,input.applications][i]===t)))
          return response(400,{error:"invalid_request"});
        if(!secret&&!remove)return response(401,{error:"bad_session"});
        const ok=await rpc("kutana_push_device",{p_digest:secret?await digest(secret):null,
          p_install_hash:await digest(input.installation),p_token:input.token??null,
          p_messages:input.messages??null,p_applications:input.applications??null,p_remove:remove});
        return response(200,ok);
      }
      if(!secret)return response(401,{error:"bad_session"});
      const opts={p_digest:await digest(secret),p_action:input.action};
      if(input.action==="moderation_report")
        return await moderationReport(input,opts.p_digest,{apple,fingerprint,rpc,response});
      if(input.action==="alerts"){
        const op=input.operation;
        if(!["list","open"].includes(op) || (op==="open"?!uuid(input.reference):input.reference!==undefined) ||
           Object.keys(input).some(k=>!["action","operation","reference"].includes(k)))
          return response(400,{error:"invalid_request"});
        const result=await rpc("kutana_alert_access",{p_digest:opts.p_digest,p_action:op,
          p_id:input.reference??null});
        if(op==="open" && result?.kind==="quick_application"){
          try {
            const job=await apple.publication(result.destination,"job");
            if(job?.title)
              result.title=job.title;
          } catch { /* archived or offline catalogue: keep the exact private applicant record */ }
        }
        return response(200,result);
      }
      if(input.action==="chat_profile"){
        const operation=input.operation;
        if(!["self","save","hide","listing","thread"].includes(operation))return response(400,{error:"invalid_request"});
        const withTarget=operation==="listing"||operation==="thread";
        if((withTarget&&!uuid(input.reference))||(!withTarget&&input.reference!==undefined)||
           input.peer!==undefined||input.owner!==undefined||input.phone!==undefined||input.email!==undefined)
          return response(400,{error:"invalid_request"});
        let args={p_digest:opts.p_digest,p_operation:operation};
        if(operation==="save"){
          const name=typeof input.display_name==="string"?input.display_name.trim():"";
          const a=input.avatar_jpeg;
          if(!name||[...name].length>44||/[\p{Cc}@]/u.test(name)||/^[+0-9(). -]+$/.test(name)||
             (a!=null&&(typeof a!=="string"||a.length>18668||a.length%4!==0||!/^[A-Za-z0-9+/]+={0,2}$/.test(a))))
            return response(400,{error:"invalid_request"});
          args.p_name=name;
          args.p_avatar=a??null;
        }else if(input.display_name!==undefined||input.avatar_jpeg!==undefined)
          return response(400,{error:"invalid_request"});
        if(operation==="thread")args.p_reference=input.reference;
        if(operation==="listing"){
          if(await rpc("kutana_chat_auto_access",{p_digest:opts.p_digest,p_action:"validate"})!==true)
            return response(401,{error:"bad_session"});
          const listing=await apple.listing(input.reference);
          if(!listing)return response(404,{error:"contact_unavailable"});
          args.p_peer=await fingerprint(listing.owner);
        }
        return response(200,await rpc("kutana_chat_profile_access",args));
      }

      if(input.action==="quick_apply"||input.action==="quick_applications"){
        const sending=input.action==="quick_apply";
        if(!uuid(input.reference))return response(400,{error:"invalid_request"});
        const name=v=>typeof v==="string"&&[...v.trim()].length>=1&&[...v.trim()].length<=80&&
          !/\p{Cc}/u.test(v);
        if(sending&&(!name(input.given_name)||!name(input.family_name)||typeof input.phone!=="string"||
          !/^\+?[0-9]{8,15}$/.test(input.phone)))return response(400,{error:"invalid_request"});
        if(input.before!==undefined&&(sending||typeof input.before!=="string"||input.before.length>40||
          !/^\d{4}-\d{2}-\d{2}T/.test(input.before)||!Number.isFinite(Date.parse(input.before))))
          return response(400,{error:"invalid_request"});
        if(await rpc("kutana_chat_auto_access",{p_digest:opts.p_digest,p_action:"validate"})!==true)
          return response(401,{error:"bad_session"});
        const job=await apple.publication(input.reference,"job");
        if(!job)return response(404,{error:"contact_unavailable"});
        const receipt=await rpc("kutana_quick_application",{p_digest:opts.p_digest,p_job:input.reference,
          p_recruiter:await fingerprint(job.owner),p_action:sending?"send":"list",
          ...(sending?{p_given:input.given_name.trim(),p_family:input.family_name.trim(),p_phone:input.phone}:
            {p_before:input.before??null})});
        if(sending&&receipt?.submitted) try { wakePush(); } catch {}
        return response(200,receipt);
      }

      if(input.action==="open_listing"||input.action==="send_listing"){
        if(!uuid(input.reference))return response(400,{error:"invalid_request"});
        if(await rpc("kutana_chat_auto_access",{p_digest:opts.p_digest,p_action:"validate"})!==true)
          return response(401,{error:"bad_session"});
        const v=await apple.listing(input.reference);
        if(!v)return response(404,{error:"contact_unavailable"});
        opts.p_peer=await fingerprint(v.owner);
        opts.p_label=v.title;
      }else if(["messages","send","delivered","read"].includes(input.action)){
        if(!uuid(input.reference))return response(400,{error:"invalid_request"});
        opts.p_reference=input.reference;
      }else if(input.action!=="inbox")return response(400,{error:"invalid_request"});
      if(input.action==="delivered"||input.action==="read"){
        if(!uuid(input.id))return response(400,{error:"invalid_request"});
        opts.p_id=input.id;
      }
      if(input.action==="send_listing"||input.action==="send"){
        const body=typeof input.body==="string"?input.body.trim():"";
        if(!uuid(input.id)||!body||[...body].length>4000||utf8.encode(body).length>16000)return response(400,{error:"invalid_request"});
        opts.p_id=input.id;
        opts.p_body=body;
      }
      const result=await rpc("kutana_chat_auto_access",opts);
      if(["send","send_listing"].includes(input.action) && result?.thread_id) try { wakePush(); } catch {}
      return response(200,result);
    }catch(error){
      const code=error?.code;
      if(code==="28000")return response(401,{error:"bad_session"});
      if(code==="42501")return response(404,{error:"contact_unavailable"});
      if(code==="23505")return response(409,{error:"unconfirmed"});
      if(code==="54000")return response(429,{error:"slow_down"});
      if(code==="22023")return response(400,{error:"invalid_request"});
      return response(503,{error:"unavailable"});
    }
  };
}

