const uuid = value => typeof value === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
const own = (value, key) => Object.hasOwn(value, key);
const fields = new Set(["action","id","kind","reference","reason","details"]);
const reasons = new Set(["misleading","abuse","prohibited","other"]);
const utf8 = new TextEncoder();

// A report is an authenticated private write; it never alters public visibility.
export async function moderationReport(input,digest,{apple,fingerprint,rpc,response}) {
  if (!digest) return response(401,{error:"bad_session"});
  if (Object.keys(input).some(key=>!fields.has(key)) || !uuid(input.id) ||
      !["appProblem","job","listing","conversation"].includes(input.kind) ||
      typeof input.details!=="string") return response(400,{error:"invalid_request"});
  const details=input.details.trim();
  const appProblem=input.kind==="appProblem";
  if ([...details].length>2000 || utf8.encode(details).length>12000 || details.includes("\0") ||
      (appProblem ? (own(input,"reference") || !details || !["technical","other"].includes(input.reason))
                  : (!uuid(input.reference) || !reasons.has(input.reason))))
    return response(400,{error:"invalid_request"});
  let targetOwner=null;
  if (input.kind==="listing" || input.kind==="job") {
    if (await rpc("kutana_chat_auto_access",{p_digest:digest,p_action:"validate"})!==true)
      return response(401,{error:"bad_session"});
    const target=await apple.publication(input.reference,input.kind);
    // SQL may acknowledge an exact retry even after a target has been removed.
    // A brand new public-content report requires verified CloudKit metadata.
    if (target) targetOwner=await fingerprint(target.owner);
  }
  const id=input.id.toLowerCase();
  const result=await rpc("kutana_moderation_submit",{
    p_digest:digest,p_id:id,p_kind:input.kind,
    p_reference:input.reference?.toLowerCase()??null,p_target_owner:targetOwner,
    p_reason:input.reason,p_details:details
  });
  if (result?.id!==id) return response(503,{error:"unavailable"});
  return response(200,{id});
}
