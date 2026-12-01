import {appleReader,gateway} from "./gateway.mjs";
import {createIdentityFingerprint} from "./cloudkit.mjs";
const get=(name:string)=>{
  const value=Deno.env.get(name);
  if(!value)throw new Error("Missing required chat configuration");
  return value;
};
const base="https://xwhjzftrzikgqweowtus.supabase.co";
if(new URL(get("SUPABASE_URL")).origin!==base)throw new Error("Wrong project");
const environment="production";
const apiToken=get("KUTANA_CLOUDKIT_PRODUCTION_API_TOKEN");
const key=get("SUPABASE_SERVICE_ROLE_KEY");
const apple=appleReader({environment,apiToken,diagnose:(stage:string)=>console.warn("KUTANA iCloud verification: "+stage)});
const fingerprint=createIdentityFingerprint(get("KUTANA_CHAT_FINGERPRINT_SECRET"),environment);
const names=new Set(["kutana_chat_auto_session","kutana_chat_auto_access","kutana_chat_auto_proof_session","kutana_quick_application","kutana_publication_engagement","kutana_chat_profile_access"]);
const rpc=async(name:string,args:Record<string,unknown>)=>{
  if(!names.has(name))throw new Error("Wrong function");
  const r=await fetch(base+"/rest/v1/rpc/"+name,{method:"POST",body:JSON.stringify(args),redirect:"error",
    signal:AbortSignal.timeout(6000),headers:{apikey:key,authorization:"Bearer "+key,"content-type":"application/json"}});
  const data=await r.json();
  if(!r.ok)throw {code:typeof data.code==="string"?data.code:""};
  return data;
};
Deno.serve(gateway({apple,apiToken,fingerprint,rpc}));

