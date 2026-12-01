const utf8 = new TextEncoder();
const fromBase64 = (value) => Uint8Array.from(atob(value), c=>c.charCodeAt(0));
const uuid = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
export const isCloudKitUserToken = (value) => typeof value === "string" &&
  value.length <= 4096 && /^[!-~]+$/.test(value);
export function createAppleLookup({container, environment, apiToken, fetcher=fetch}) {
  if (container !== "iCloud.fr.yaroconsulting.kutana" || !["development","production"].includes(environment)
     || !isCloudKitUserToken(apiToken)) throw new Error("Invalid CloudKit configuration");
  const path = "/database/1/"+container+"/"+environment+"/public/records/lookup";
  return async function lookup(recordName, desiredKeys, userToken) {
    const isProof = new RegExp("^kchat-"+uuid+"$").test(recordName) &&
      JSON.stringify(desiredKeys) === '["proofVersion"]' && isCloudKitUserToken(userToken);
    const isListing = new RegExp("^"+uuid+"$").test(recordName) &&
      JSON.stringify(desiredKeys) === '["state","expiresAt"]' && userToken === undefined;
    if (!isProof && !isListing) throw new Error("Invalid lookup");
    const url=new URL("https://api.apple-cloudkit.com"+path);
    url.searchParams.set("ckAPIToken",apiToken);
    if(isProof) url.searchParams.set("ckWebAuthToken",userToken);
    let result;
    try {
      result=await fetcher(url,{method:"POST",
        body:JSON.stringify({records:[{recordName}],desiredKeys}),redirect:"error",signal:AbortSignal.timeout(6000),
        headers:{"content-type":"text/plain","cache-control":"no-store","origin":"https://xwhjzftrzikgqweowtus.supabase.co"}});
    } catch { throw new Error("Apple lookup unavailable"); }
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
