const topic="fr.yaroconsulting.kutana";
const kinds={message:["KUTANA_MESSAGE_V1","Nouveau message"],
  quick_application:["KUTANA_APPLICATION_V1","Nouvelle candidature"]};
const uuid=/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const token=/^(?:[a-f0-9]{2}){16,128}$/;
const encoder=new TextEncoder();
const encode=(value)=>btoa(String.fromCharCode(...value)).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");
export function apnsPayload(event,kind){
  if(typeof event!=="string"||!uuid.test(event)||!Object.hasOwn(kinds,kind))throw new Error("Invalid push event");
  const [category,body]=kinds[kind];
  return {aps:{alert:{title:"KUTANA",body},category,sound:"default"},kutana_event_id:event};
}
export function apnsProvider({teamId,keyId,privateKey,fetcher=fetch,now=()=>Date.now()}){
  if(!/^[A-Z0-9]{10}$/.test(teamId??"")||!/^[A-Z0-9]{10}$/.test(keyId??""))throw new Error("Invalid APNs IDs");
  if(typeof privateKey!=="string"||!privateKey.includes("-----BEGIN PRIVATE KEY-----"))throw new Error("Missing APNs signing key");
  const bytes=Uint8Array.from(atob(privateKey.replace(/-----[^-]+-----|\s/g,"")),c=>c.charCodeAt(0));
  const key=crypto.subtle.importKey("pkcs8",bytes,{name:"ECDSA",namedCurve:"P-256"},false,["sign"]);
  bytes.fill(0);
  let current=null;
  async function bearer(){
    const seconds=Math.floor(now()/1000);
    if(!current||seconds-current.created>=2400||seconds<current.created){
      const prefix=encode(encoder.encode(JSON.stringify({alg:"ES256",kid:keyId})))+"."+encode(encoder.encode(JSON.stringify({iss:teamId,iat:seconds})));
      current={created:seconds,task:(async()=>prefix+"."+encode(new Uint8Array(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},await key,encoder.encode(prefix)))))()};
    }
    return current.task;
  }
  return async ({deviceToken,eventId,kind,deliveryId})=>{
    if(typeof deviceToken!=="string"||!token.test(deviceToken)||!uuid.test(deliveryId??""))throw new Error("Invalid device registration");
    const payload=apnsPayload(eventId,kind);
    const r=await fetcher("https://api.push.apple.com/3/device/"+deviceToken,{method:"POST",redirect:"error",signal:AbortSignal.timeout(7000),
      headers:{authorization:"bearer "+await bearer(),"apns-topic":topic,"apns-push-type":"alert","apns-id":deliveryId,
        "apns-priority":"10","apns-expiration":String(Math.floor(now()/1000)+3600),"content-type":"application/json"},
      body:JSON.stringify(payload)});
    const reason=r.ok?"":(await r.json().catch(()=>({})))?.reason;
    return {status:r.status,outcome:r.ok?"accepted":
      (r.status===410||reason==="BadDeviceToken"||reason==="DeviceTokenNotForTopic")?"unregistered":
      (r.status===429||r.status>=500||r.status===403)?"retry":"discard"};
  };
}
