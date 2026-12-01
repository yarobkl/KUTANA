import {appleReader,gateway} from "./gateway.mjs";
import {apnsProvider} from "./apns.mjs";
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
const names=new Set(["kutana_chat_auto_session","kutana_chat_auto_access","kutana_chat_auto_proof_session","kutana_quick_application","kutana_publication_engagement","kutana_chat_profile_access","kutana_alert_access","kutana_push_device","kutana_claim_push","kutana_finish_push","kutana_moderation_submit"]);
const rpc=async(name:string,args:Record<string,unknown>)=>{
  if(!names.has(name))throw new Error("Wrong function");
  const r=await fetch(base+"/rest/v1/rpc/"+name,{method:"POST",body:JSON.stringify(args),redirect:"error",
    signal:AbortSignal.timeout(6000),headers:{apikey:key,authorization:"Bearer "+key,"content-type":"application/json"}});
  const data=await r.json();
  if(!r.ok)throw {code:typeof data.code==="string"?data.code:""};
  return data;
};
let deliver: ReturnType<typeof apnsProvider> | undefined;
const apnsKey = Deno.env.get("KUTANA_APNS_PRIVATE_KEY");
if (apnsKey && Deno.env.get("KUTANA_APNS_ENABLED") === "true") {
  try {
    deliver=apnsProvider({privateKey:apnsKey,teamId:get("KUTANA_APNS_TEAM_ID"),keyId:get("KUTANA_APNS_KEY_ID")});
  } catch { console.warn("KUTANA APNs configuration unavailable"); }
}
let draining=false;
const wakePush=()=>{
  const send=deliver;
  if (!send||draining) return;
  draining=true;
  const task=(async()=>{
    for(let batch=0;batch<3;batch++){
      const rows=await rpc("kutana_claim_push",{});
      if(!Array.isArray(rows)||!rows.length)return;
      await Promise.all(rows.map(async(row)=>{
        let outcome="retry";
        try { outcome=(await send(row)).outcome; } catch { /* never print a device token */ }
        await rpc("kutana_finish_push",{p_id:row.deliveryId,p_attempt:row.attempt,p_outcome:outcome});
      }));
    }
  })().catch(()=>console.warn("KUTANA APNs queue not drained")).finally(()=>{draining=false;});
  const edge=(globalThis as typeof globalThis & { EdgeRuntime?: { waitUntil: (p:Promise<unknown>)=>void } }).EdgeRuntime;
  edge?.waitUntil(task);
};
const app=gateway({apple,apiToken,fingerprint,rpc,wakePush});
Deno.serve((request)=>{
  // Optional scheduled retry; this is never callable using the iPhone's API key.
  if(new URL(request.url).pathname.endsWith("/drain")){
    const token=Deno.env.get("KUTANA_APNS_DRAIN_TOKEN");
    if(request.method!=="POST"||!token||request.headers.get("authorization")!=="Bearer "+token)
      return new Response(null,{status:404});
    wakePush();
    return new Response(null,{status:202});
  }
  return app(request);
});

