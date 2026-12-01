const utf8 = new TextEncoder();
const toBase64 = (bytes) => btoa(String.fromCharCode(...bytes));
const fromBase64 = (value) => Uint8Array.from(atob(value), c=>c.charCodeAt(0));
function derInt(bytes) {
  let index=0;
  while (index < bytes.length-1 && bytes[index] === 0) index++;
  const data = [...bytes.slice(index)];
  if (data[0] & 128) data.unshift(0);
  return [2, data.length, ...data];
}
export function derECDSA(raw) {
  if (raw.length !== 64) throw new Error("Unexpected P-256 signature");
  const pair=[...derInt(raw.slice(0,32)),...derInt(raw.slice(32))];
  return Uint8Array.of(48,pair.length,...pair);
}
export function createAppleLookup({container, environment, keyID, privateKey, fetcher=fetch, now=Date.now}) {
  if (container !== "iCloud.fr.yaroconsulting.kutana" || !["development","production"].includes(environment)
     || !/^[A-Za-z0-9._-]{3,100}$/.test(keyID)) throw new Error("Invalid CloudKit configuration");
  const path = "/database/1/"+container+"/"+environment+"/public/records/lookup";
  const pkcs8 = fromBase64(privateKey.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s+/g,""));
  const key = crypto.subtle.importKey("pkcs8",pkcs8,{name:"ECDSA",namedCurve:"P-256"},false,["sign"]);
  return async function lookup(recordName, desiredKeys) {
    if (!/^(?:kchat-)?[0-9a-f-]{36}$/.test(recordName) ||
      !Array.isArray(desiredKeys) || desiredKeys.some(k=>!["proofVersion","state","expiresAt"].includes(k))) {
      throw new Error("Invalid lookup");
    }
    const body=JSON.stringify({records:[{recordName}],desiredKeys});
    const date=new Date(now()).toISOString().replace(/\.\d{3}Z$/,"Z");
    const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",utf8.encode(body)));
    const signed=new Uint8Array(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},await key,
      utf8.encode(date+":"+toBase64(digest)+":"+path)));
    const result=await fetcher("https://api.apple-cloudkit.com"+path,{method:"POST",
      body,redirect:"error",signal:AbortSignal.timeout(6000),
      headers:{"content-type":"text/plain","X-Apple-CloudKit-Request-KeyID":keyID,
        "X-Apple-CloudKit-Request-ISO8601Date":date,"X-Apple-CloudKit-Request-SignatureV1":toBase64(derECDSA(signed))}});
    if (!result.ok) throw new Error("Apple lookup unavailable");
    const json=await result.json();
    return Array.isArray(json.records)&&json.records.length===1 ? json.records[0] : null;
  };
}
export function createIdentityFingerprint(secret, environment) {
  const bytes=fromBase64(secret);
  if (bytes.length < 32 || !["development","production"].includes(environment)) throw new Error("Invalid fingerprint configuration");
  const key=crypto.subtle.importKey("raw",bytes,{name:"HMAC",hash:"SHA-256"},false,["sign"]);
  return async (recordName)=>Array.from(new Uint8Array(await crypto.subtle.sign("HMAC",await key,
    utf8.encode("kutana/chat/owner/v1/"+environment+":"+recordName))),b=>b.toString(16).padStart(2,"0")).join("");
}
