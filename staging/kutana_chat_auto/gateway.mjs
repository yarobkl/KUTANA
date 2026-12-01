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

export function appleReader({environment,apiToken,fetcher=fetch}) {
  if(!["development","production"].includes(environment)||!token(apiToken))throw Error("Invalid configuration");
  const base="https://api.apple-cloudkit.com/database/1/iCloud.fr.yaroconsulting.kutana/"+environment+"/public/";
  async function read(path,body,webAuth) {
    const url=new URL(base+path);
    url.searchParams.set("ckAPIToken",apiToken);
    if(webAuth)url.searchParams.set("ckWebAuthToken",webAuth);
    const r=await fetcher(url,{method:body?"POST":"GET",body:body?JSON.stringify(body):undefined,redirect:"error",
      signal:AbortSignal.timeout(6000),
      headers:{"content-type":"text/plain","cache-control":"no-store","origin":"https://xwhjzftrzikgqweowtus.supabase.co"}});
    if([400,401,403].includes(r.status)&&webAuth)return null;
    if(!r.ok)throw Error("CloudKit unavailable");
    return r.json();
  }
  return {
    async owner(webAuth) {
      if(!token(webAuth))return null;
      const r=await read("users/caller",null,webAuth);
      const n=r?.users?.length===1?r.users[0]?.userRecordName:null;
      return !r?.serverErrorCode&&appleUser(n)?n:null;
    },
    async listing(id,now=Date.now()) { return this.publication(id,"listing",now); },
    async publication(id,kind,now=Date.now()) {
      const recordType={job:"PublicJob",listing:"PublicListing"}[kind];
      if(!recordType)return null;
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

export function gateway({apple,apiToken,fingerprint,rpc}) {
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
      if(!secret)return response(401,{error:"bad_session"});
      const opts={p_digest:await digest(secret),p_action:input.action};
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
      return response(200,await rpc("kutana_chat_auto_access",opts));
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

