import {createGateway} from "./gateway.mjs";
import {createAppleLookup,createIdentityFingerprint} from "./cloudkit.mjs";

const required=(key:string):string=>{
  const value=Deno.env.get(key);
  if(!value) throw new Error("Missing required chat configuration");
  return value;
};
const base = "https://xwhjzftrzikgqweowtus.supabase.co";
const endpoint = new URL(required("SUPABASE_URL"));
if (endpoint.origin !== base) throw new Error("Wrong project");
const publicKey=required("SUPABASE_ANON_KEY");
const serviceKey=required("SUPABASE_SERVICE_ROLE_KEY");
const env=required("KUTANA_CLOUDKIT_ENVIRONMENT");
const routedRPCs=new Set(["kutana_chat_issue_proof","kutana_chat_bind_proof","kutana_chat_start_verified"]);
const appleAPIToken=required("KUTANA_CLOUDKIT_API_TOKEN");
const appleLookup=createAppleLookup({container:"iCloud.fr.yaroconsulting.kutana",environment:env,
  apiToken:appleAPIToken});
const fingerprint=createIdentityFingerprint(required("KUTANA_CHAT_FINGERPRINT_SECRET"),env);
const authenticate=async(token:string)=>{
  const reply=await fetch(base+"/auth/v1/user",{headers:{apikey:publicKey,authorization:"Bearer "+token},
    signal:AbortSignal.timeout(5000),redirect:"error"});
  return reply.ok ? (await reply.json()).id : null;
};
const callService=async(name:string,args:Record<string,unknown>)=>{
  if(!routedRPCs.has(name)) throw new Error("Unknown RPC");
  const reply=await fetch(base+"/rest/v1/rpc/"+name,{method:"POST",body:JSON.stringify(args),
    signal:AbortSignal.timeout(6000),redirect:"error",headers:{apikey:serviceKey,
      authorization:"Bearer "+serviceKey,"content-type":"application/json"}});
  const data=await reply.json();
  if(!reply.ok) throw {code:typeof data.code==="string" ? data.code : ""};
  return data;
};
Deno.serve(createGateway({authenticate,appleLookup,fingerprint,callService,appleAPIToken}));
