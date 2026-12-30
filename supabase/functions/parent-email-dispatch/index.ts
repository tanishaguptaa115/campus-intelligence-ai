const headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const json=(x:unknown,status=200)=>new Response(JSON.stringify(x),{status,headers:{...headers,"Content-Type":"application/json","Cache-Control":"no-store"}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export async function handler(req:Request,env:(key:string)=>string|undefined,request:typeof fetch=fetch):Promise<Response>{
 if(req.method==="OPTIONS")return new Response(null,{headers});
 if(req.method!=="POST")return json({error:"Method not allowed"},405);
 const bearer=req.headers.get("Authorization");if(!bearer?.startsWith("Bearer "))return json({error:"Authentication required"},401);
 let body:any;try{body=await req.json();}catch{return json({error:"Invalid request"},400);}
 if(body?.confirm!==true||typeof body.notice_id!=="string"||!uuid.test(body.notice_id))return json({error:"Explicit notice confirmation required"},400);
 const base=env("SUPABASE_URL"),anon=env("SUPABASE_ANON_KEY"),service=env("SUPABASE_SERVICE_ROLE_KEY");
 if(!base||!anon||!service)return json({error:"Service unavailable"},503);
 const rpc=(name:string,data:unknown,key:string,auth:string)=>request(base+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,Authorization:auth,"Content-Type":"application/json"},body:JSON.stringify(data),signal:AbortSignal.timeout(8000)});
 let org:string,actor:string;
 try{
  const auth=await request(base+"/auth/v1/user",{headers:{apikey:anon,Authorization:bearer},signal:AbortSignal.timeout(8000)});
  if(!auth.ok)return json({error:"Access denied"},403);
  const user=await auth.json();org=user.app_metadata?.active_organization_id;actor=user.id;
  if(!uuid.test(org??"")||!uuid.test(actor??""))return json({error:"Active membership required"},403);
  const permission=await rpc("parent_email_counts",{},anon,bearer);if(!permission.ok)return json({error:"Access denied"},403);
 }catch{return json({error:"Authorization unavailable"},503);}
 const key=env("RESEND_API_KEY"),from=env("CAMPUS_EMAIL_FROM"),allowed=env("CAMPUS_EMAIL_ALLOWED_TO")?.trim();
 if(env("CAMPUS_EMAIL_ENABLED")!=="true"||!key||!from||!allowed)return json({status:"disabled",message:"Test email provider not configured; nothing sent."});
 const serviceAuth="Bearer "+service;
 let claim:any;try{const res=await rpc("parent_email_claim",{p_org:org,p_notice:body.notice_id,p_actor:actor,p_allowed_email:allowed},service,serviceAuth);if(!res.ok)return json({error:"Claim denied or unavailable"},403);claim=await res.json();}catch{return json({error:"Claim state uncertain; inspect outbox before retrying"},503);}
 if(claim.status!=="claimed")return json({status:claim.status});
 let state="uncertain",ref:string|null=null;
 if(typeof claim.email!=="string"||claim.email.toLowerCase()!==allowed.toLowerCase()||!uuid.test(claim.id)||!uuid.test(claim.attempt))return json({error:"Invalid claim; inspect outbox before retrying"},503);
 try{
 const res=await request("https://api.resend.com/emails",{method:"POST",headers:{Authorization:"Bearer "+key,"Content-Type":"application/json","Idempotency-Key":"campus-email-"+claim.id},body:JSON.stringify({from,to:[claim.email],subject:"Campus Intelligence — timetable notice (test)",text:"A timetable update is available. Please sign in to the campus portal for details. This is a controlled Campus Intelligence demonstration."}),signal:AbortSignal.timeout(12000)});
 if(res.ok){const p=await res.json();if(typeof p.id==="string"&&p.id.length<=200&&p.id.length>0){state="provider_accepted";ref=p.id;}}
 else if(res.status>=400&&res.status<500&&res.status!==408&&res.status!==409&&res.status!==429)state="failed";
 }catch{/* unknown network result; never automatically resend */}
 try{const done=await rpc("parent_email_finish",{p_id:claim.id,p_attempt:claim.attempt,p_state:state,p_provider_ref:ref},service,serviceAuth);if(!done.ok||await done.json()!==true)return json({status:"uncertain",message:"Result recording failed; do not retry blindly."},503);}
 catch{return json({status:"uncertain",message:"Result recording failed; do not retry blindly."},503);}
 return json({status:state});
}
declare const Deno:{serve:(h:(r:Request)=>Promise<Response>)=>void;env:{get:(n:string)=>string|undefined}};
if(typeof Deno!=="undefined")Deno.serve(r=>handler(r,n=>Deno.env.get(n)));
