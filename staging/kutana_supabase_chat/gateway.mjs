import {isCloudKitUserToken} from "./cloudkit.mjs";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const creatorPattern = /^[A-Za-z0-9_.-]{1,200}$/;
const uuid = (value) => typeof value === "string" && uuidPattern.test(value);
const response = (status, data) => new Response(JSON.stringify(data), {status, headers: {
  "content-type": "application/json", "cache-control": "no-store",
}});
const receivedBody = async (request, limit) => {
  const reader = request.body?.getReader();
  if (!reader) throw new Error("Missing body");
  try {
    let count = 0;
    const decoder = new TextDecoder("utf-8", {fatal:true});
    let body = "";
    while (true) {
      const {value, done} = await reader.read();
      if (done) return JSON.parse(body + decoder.decode());
      count += value.byteLength;
      if (count > limit) { await reader.cancel(); throw new Error("Body limit"); }
      body += decoder.decode(value, {stream:true});
    }
  } finally { reader.releaseLock(); }
};
const isBody = (text) => typeof text === "string" && text.trim().length > 0 &&
  [...text.trim()].length <= 4000 && new TextEncoder().encode(text).length <= 16000;
const scalar = (record, key) => record?.fields?.[key]?.value;
const creator = (record) => {
  const user = record?.created?.userRecordName ?? record?.created?.user;
  return typeof user === "string" && creatorPattern.test(user) && user !== "_defaultOwner" ? user : null;
};
function checked(record, name, type) {
  return record && record.deleted !== true && !record.serverErrorCode && record.recordName === name &&
    record.recordType === type && (!record.zoneID || record.zoneID.zoneName === "_defaultZone");
}

/**
 * Auth and Apple data are injected so the trust boundary is testable.
 * authenticate() verifies an actual Supabase session. appleLookup() always
 * goes to the configured Apple container/zone, never to a caller-supplied URL.
 * callService() must not be callable from the app and must use a server key.
 */
export function createGateway({authenticate, appleLookup, fingerprint, callService, appleAPIToken, now = Date.now}) {
  return async function handle(request) {
    if (request.method !== "POST") return response(405,{error:"method_not_allowed"});
    const bearer = /^Bearer ([A-Za-z0-9._-]{1,8192})$/.exec(request.headers.get("authorization") ?? "")?.[1];
    if (!bearer) return response(401,{error:"bad_session"});
    try {
      const account = await authenticate(bearer);
      if (!uuid(account)) return response(401,{error:"bad_session"});
      let data;
      try { data = await receivedBody(request, 24576); } catch { return response(400,{error:"invalid_request"}); }
      if (!data || typeof data !== "object" || Array.isArray(data)) return response(400,{error:"invalid_request"});

      if (data.action === "challenge") {
        const challenge = await callService("kutana_chat_issue_proof",{p_user:account});
        if (!uuid(challenge)) return response(503,{error:"unavailable"});
        return response(200,{challenge, recordName:"kchat-"+challenge.toLowerCase(), appleAPIToken});
      }

      if (data.action === "bind") {
        if (!uuid(data.challenge) || !isCloudKitUserToken(data.webAuthToken)) return response(400,{error:"invalid_request"});
        const name = "kchat-"+data.challenge.toLowerCase();
        const proof = await appleLookup(name,["proofVersion"],data.webAuthToken);
        const owner = creator(proof);
        const createdAt = proof?.created?.timestamp;
        const age = typeof createdAt === "number" ? now() - createdAt : Number.NaN;
        if (!checked(proof,name,"ChatIdentityProof") || !owner || scalar(proof,"proofVersion") !== 1 ||
            !Number.isFinite(age) || age < -15000 || age > 195000) return response(403,{error:"proof_unavailable"});
        const ok = await callService("kutana_chat_bind_proof",{
          p_user:account,p_challenge:data.challenge,p_cloudkit_hash:await fingerprint(owner),
        });
        return ok === true ? response(200,{linked:true}) : response(403,{error:"proof_unavailable"});
      }

      if (data.action === "send_listing") {
        if (!uuid(data.listing) || !uuid(data.operation) || !isBody(data.message)) {
          return response(400,{error:"invalid_request"});
        }
        const name = data.listing.toLowerCase();
        const listing = await appleLookup(name,["state","expiresAt"]);
        const owner = creator(listing);
        const expiry = scalar(listing,"expiresAt");
        if (!checked(listing,name,"PublicListing") || !owner || scalar(listing,"state") !== "published" ||
            typeof expiry !== "number" || expiry <= now()) return response(404,{error:"contact_unavailable"});
        const receipt = await callService("kutana_chat_start_verified",{
          p_user:account,p_peer_hash:await fingerprint(owner),p_id:data.operation,p_body:data.message.trim(),
        });
        if (!Array.isArray(receipt) || receipt.length !== 1 ||
            receipt[0].sender_id !== account || receipt[0].message_id?.toLowerCase() !== data.operation.toLowerCase()) {
          return response(409,{error:"unconfirmed"});
        }
        return response(200,{message:receipt[0]});
      }

      return response(400,{error:"invalid_request"});
    } catch (error) {
      const code = error?.code;
      if (code === "42501") return response(404,{error:"contact_unavailable"});
      if (code === "23505") return response(409,{error:"unconfirmed"});
      if (code === "22023") return response(400,{error:"invalid_request"});
      return response(503,{error:"unavailable"});
    }
  };
}
