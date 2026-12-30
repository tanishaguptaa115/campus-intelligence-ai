// Temporary service-role-only smoke harness. Deploy only on the fictional Aster demo project; delete after use.
// No keys, JWTs, passwords, signed URLs, or identity details are returned.
const org="11111111-1111-4111-8111-111111111111",programme="33333333-3333-4333-8333-333333333333",term="44444444-4444-4444-8444-444444444444";
const project="https://pcmxuotwwnowgmolpxlf.supabase.co";
const slug="p0-auth-storage-check";
const result=(x:unknown,status=200)=>new Response(JSON.stringify(x),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}});
const id=()=>crypto.randomUUID();
const encode=(s:string)=>new TextEncoder().encode(s);
function pdf(){const stream="BT /F1 18 Tf 48 740 Td (SYNTHETIC TEST ONLY) Tj ET";const objects=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>","<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>","<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>","<< /Length "+stream.length+" >>\nstream\n"+stream+"\nendstream"];let p="%PDF-1.4\n";const offsets=[];for(let i=0;i<objects.length;i++){offsets.push(p.length);p+=(i+1)+" 0 obj\n"+objects[i]+"\nendobj\n";}const start=p.length;p+="xref\n0 6\n0000000000 65535 f \n"+offsets.map(x=>String(x).padStart(10,"0")+" 00000 n \n").join("")+"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n"+start+"\n%%EOF\n";return encode(p);}
Deno.serve(async req=>{
 const service=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),anon=Deno.env.get("SUPABASE_ANON_KEY"),base=Deno.env.get("SUPABASE_URL");
 if(!service||!anon||!base)return result({error:"Test environment unavailable"},503);
 if(req.method!=="POST"||req.headers.get("Authorization")!=="Bearer "+service)return result({error:"Forbidden"},403);
 if(base.replace(/\/$/,"")!==project)return result({error:"Unexpected project URL"},409);
 let body;try{body=await req.json();}catch{return result({error:"Invalid request"},400);}
 if(body?.confirm!=="ASTER_TEMPORARY_AUTH_STORAGE_TEST")return result({error:"Confirmation required"},400);
 const users:{id:string;role:string;token?:string}[]=[];const checks:string[]=[];const cleanup:string[]=[];let app:string|null=null;let path:string|null=null;let doc:string|null=null;let stage="preflight";let failed=false;let failedStatus=0;
 const request=async(route:string,method:string,body?:unknown,token=service!,isBinary=false)=>{
 const headers:Record<string,string>={apikey:token===service?service!:anon!,Authorization:"Bearer "+token};
 if(body!==undefined)headers["Content-Type"]=isBinary?"application/pdf":"application/json";
 return fetch(base+route,{method,headers,body:body===undefined?undefined:isBinary?body as Uint8Array:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
 };
 const checked=async(r:Response)=>{if(!r.ok){failedStatus=r.status;throw Error("HTTP failure");}const t=await r.text();return t?JSON.parse(t):null;};
 const need=(v:unknown)=>{if(!v)throw Error("Assertion failed");};
 const rest="/rest/v1/";
 const remove=async(route:string,body?:unknown)=>{try{const res=await request(route,"DELETE",body);if(!res.ok)cleanup.push(route.split("?")[0]+":"+res.status);}catch{cleanup.push(route.split("?")[0]+":network");}};
 try{
  const campus=await checked(await request(rest+"organizations?id=eq."+org+"&select=name","GET"));need(campus.length===1&&campus[0].name==="Aster Demo University");
  const occupied=await checked(await request(rest+"organization_memberships?organization_id=eq."+org+"&select=user_id&limit=1","GET"));need(occupied.length===0);
  const requirements=await checked(await request(rest+"programme_document_requirements?organization_id=eq."+org+"&programme_id=eq."+programme+"&select=document_type&limit=1","GET"));need(requirements.length===1);
  stage="auth sign-in";
  for(const role of ["applicant","applicant","accounts_officer","admissions_officer"]){
   const email="p0-smoke-"+id()+"@example.invalid",password=id()+id()+"!Aa1";
   const created=await checked(await request("/auth/v1/admin/users","POST",{email,password,email_confirm:true,app_metadata:{active_organization_id:org}}));
   const uid=created.id??created.user?.id;need(uid);const u={id:uid,role,token:undefined as string|undefined};users.push(u);
   await checked(await request(rest+"user_profiles","POST",{id:uid,full_name:"Synthetic P0 smoke user"}));
   await checked(await request(rest+"organization_memberships","POST",{organization_id:org,user_id:uid,role,status:"active"}));
   const logged=await checked(await request("/auth/v1/token?grant_type=password","POST",{email,password},anon));
   need(logged.access_token);u.token=logged.access_token;
   const memberships=await checked(await request(rest+"rpc/my_campus_memberships","POST",{},u.token));need(memberships.some((m:any)=>m.organization_id===org&&m.role===role));
  }
  checks.push("Four real Auth sign-ins and role memberships");
  stage="synthetic application metadata";app=id();const a=users[0];
  await checked(await request(rest+"admission_applications","POST",{id:app,organization_id:org,programme_id:programme,academic_term_id:term,applicant_name:"Synthetic P0 smoke student",contact_email:"test@example.invalid",eligibility_percent:71.4,status:"submitted",created_by:a.id,updated_by:a.id,applicant_user_id:a.id,date_of_birth:"2009-01-01"}));
  const portal=await checked(await request(rest+"rpc/applicant_portal_data","POST",{},a.token));need(portal.applications.some((x:any)=>x.id===app));
  const other=await checked(await request(rest+"rpc/applicant_portal_data","POST",{},users[1].token));need(!other.applications.some((x:any)=>x.id===app));checks.push("Applicant portal own-record isolation");
  stage="real Storage upload";path=org+"/"+app+"/"+id()+".pdf";const bytes=pdf();
  await checked(await request("/storage/v1/object/admission-documents/"+path,"POST",bytes,a.token,true));
  // Fixture metadata inserted directly to permit exact cleanup; actual registration RPC is separately SQL-tested.
  doc=id();await checked(await request(rest+"admission_documents","POST",{id:doc,organization_id:org,application_id:app,document_type:requirements[0].document_type,object_path:path,uploaded_by:a.id}));
  stage="real signed file download";
  const sign=async(token:string)=>request("/storage/v1/object/sign/admission-documents/"+path,"POST",{expiresIn:60},token);
  const signed=await checked(await sign(a.token!));const relative=signed.signedURL??signed.signedUrl;need(typeof relative==="string"&&relative.startsWith("/object/sign/"));
  const download=await fetch(base+"/storage/v1"+relative,{signal:AbortSignal.timeout(10000)});need(download.ok);const actual=new Uint8Array(await download.arrayBuffer());need(actual.length===bytes.length&&actual.every((v,i)=>v===bytes[i]));checks.push("Private PDF upload and byte-exact owner download");
  stage="cross-role denial";
  for(const u of [users[1],users[2]]){const denial=await sign(u.token!);need(!denial.ok);}
  await checked(await sign(users[3].token!));checks.push("Unrelated applicant and Accounts denied; Admissions officer allowed");
 }catch{failed=true;}
 finally{
  if(path)await remove("/storage/v1/object/admission-documents",{prefixes:[path]});
  if(doc)await remove(rest+"admission_documents?id=eq."+doc);
  if(app)await remove(rest+"admission_applications?id=eq."+app);
  for(const u of users.reverse()){
    await remove(rest+"organization_memberships?organization_id=eq."+org+"&user_id=eq."+u.id);
    await remove(rest+"user_profiles?id=eq."+u.id);
    await remove("/auth/v1/admin/users/"+u.id);
  }
 }
 return result({pass:!failed&&cleanup.length===0,checks,failed_stage:failed?stage:null,http_status:failed?failedStatus:null,cleanup_errors:cleanup,fixture_users:users.length,cleanup_attempted:true},failed||cleanup.length?409:200);
});
