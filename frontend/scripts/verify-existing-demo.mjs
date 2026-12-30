// Run only against the existing synthetic Aster demo. Never sends email or payments.
// Keeps one explicitly labelled synthetic second applicant with one test document.
import assert from "node:assert/strict";
import {randomBytes,randomUUID} from "node:crypto";
import {readFileSync,readdirSync} from "node:fs";
import {createClient} from "@supabase/supabase-js";
import {syntheticPdf,checkPublicKey} from "./demo-e2e.mjs";
const org="11111111-1111-4111-8111-111111111111";
const settings={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
const ok=(r,label)=>{if(r.error)throw Error(label+": "+(r.error.code??"request failed"));return r.data;};
const rpc=async(c,name,args={})=>ok(await c.rpc(name,args),name);
const roles=["applicant","registrar","accounts_officer","teacher","guardian","admissions_officer"];
const clients={};
async function main(){
 assert.equal(process.env.DEMO_VERIFY_CONFIRM,"VERIFY_EXISTING_ASTER_DEMO","Explicit synthetic verification confirmation required.");
 const url=new URL(process.env.SUPABASE_URL);assert(url.protocol==="https:"&&url.hostname.endsWith(".supabase.co"));
 const pub=process.env.SUPABASE_ANON_KEY,priv=process.env.SUPABASE_SERVICE_ROLE_KEY;checkPublicKey(pub);assert(priv&&pub!==priv);
 const admin=createClient(url.origin,priv,settings);
 assert.equal(ok(await admin.from("organizations").select("name").eq("id",org).single(),"Campus").name,"Aster Demo University");
 const files=readdirSync(".").filter(n=>/^\.env\.demo-accounts-[a-f0-9]+\.json$/.test(n));
 const file=process.env.DEMO_ACCOUNTS_FILE??(files.length===1?files[0]:null);
 assert(file&&/^\.env\.demo-accounts-[a-f0-9]+\.json$/.test(file),"Set DEMO_ACCOUNTS_FILE to the exact private demo account filename.");
 const credentials=JSON.parse(readFileSync(file,"utf8"));
 for(const role of roles){
  const credential=credentials[role];assert(credential?.email?.endsWith("@example.invalid"),"Synthetic credentials only");
  const c=createClient(url.origin,pub,settings);clients[role]=c;
  ok(await c.auth.signInWithPassword(credential),"Sign in "+role);
  assert((await rpc(c,"my_campus_memberships")).some(m=>m.organization_id===org&&m.role===role));
 }
 const {applicant,registrar,accounts_officer:accounts,teacher,guardian,admissions_officer:officer}=clients;
 const portal=await rpc(applicant,"applicant_portal_data");
 const a=portal.applications.find(x=>x.name.startsWith("Synthetic Demo Student ")&&x.status==="enrolled");assert(a,"Existing synthetic enrolled applicant required");
 const d=a.documents.find(x=>x.object_path);assert(d?.object_path);
 assert.equal(await rpc(applicant,"request_admission_document_link",{p_path:d.object_path}),true);
 const signed=ok(await applicant.storage.from("admission-documents").createSignedUrl(d.object_path,60),"Own signed URL");
 assert((await fetch(signed.signedUrl)).ok);
 assert.equal(await rpc(accounts,"request_admission_document_link",{p_path:d.object_path}),false);
 const blocked=await accounts.storage.from("admission-documents").createSignedUrl(d.object_path,60);assert(blocked.error&&!blocked.data?.signedUrl);
 const fee=await rpc(applicant,"applicant_fee_summary",{p_application:a.id});assert.equal(Number(fee.total_paise),5720000);assert.equal(fee.installments.reduce((n,x)=>n+Number(x.paid_paise),0),2860000);assert(fee.installments.some(x=>x.receipts.length));
 const schedule=await rpc(teacher,"teacher_published_schedule");assert(schedule.terms.some(t=>t.meetings.length===2&&t.meetings.reduce((n,m)=>n+m.duration,0)===120));
 assert((await teacher.rpc("applicant_fee_summary",{p_application:a.id})).error);
 assert((await accounts.rpc("campus_audit_feed",{p_limit:10})).error);
 console.log("PASS: actual Auth, own signed link, Accounts denial, applicant receipt balance, teacher schedule and role isolation.");
 // Existing portal-only notice; quiet hours and consent enforced by the server.
 const staff=await rpc(officer,"parent_staff_data");
 const notice=staff.notices.find(n=>Number(n.counts.queued??0)>0);
 if(notice){const result=await rpc(officer,"parent_process",{p_notice:notice.id});if(result.deferred)console.log("DEFERRED: portal notice scheduled outside quiet hours.");else console.log("PASS: portal notice processed.");}
 const inbox=await rpc(guardian,"parent_inbox");console.log(inbox.notices.length?"PASS: guardian inbox contains a consented portal notice.":"PENDING: guardian inbox has no delivered notice yet.");
 // Do not duplicate the follow-up fixture if a previous attempt partially completed.
 const prior=ok(await registrar.from("admission_applications").select("id").eq("organization_id",org).eq("applicant_name","Synthetic Security Verification Applicant"),"Fixture preflight");
 assert.equal(prior.length,0,"Follow-up fixture already exists; stop and inspect rather than duplicate.");
 const suffix=randomBytes(5).toString("hex"), credential={email:"security-check-"+suffix+"@example.invalid",password:randomBytes(24).toString("base64url")+"!Aa1"};
 const {user}=ok(await admin.auth.admin.createUser({...credential,email_confirm:true,app_metadata:{active_organization_id:org}}),"Create synthetic second applicant");
 ok(await admin.from("user_profiles").upsert({id:user.id,full_name:"Synthetic security verification applicant"}),"Second profile");
 ok(await admin.from("organization_memberships").insert({organization_id:org,user_id:user.id,role:"applicant",status:"active"}),"Second membership");
 const other=createClient(url.origin,pub,settings);clients.other=other;ok(await other.auth.signInWithPassword(credential),"Second applicant sign-in");
 assert.equal(await rpc(other,"request_admission_document_link",{p_path:d.object_path}),false);
 const foreign=await other.storage.from("admission-documents").createSignedUrl(d.object_path,60);assert(foreign.error&&!foreign.data?.signedUrl);
 assert((await other.rpc("applicant_fee_summary",{p_application:a.id})).error);
 const intake=(await rpc(other,"applicant_portal_data")).intakes[0];assert(intake);
 const id=await rpc(other,"applicant_create",{p_programme:intake.programme_id,p_term:intake.term_id,p_name:"Synthetic Security Verification Applicant",p_dob:"2009-01-01",p_score:10});
 const before=(await rpc(other,"applicant_portal_data")).applications.find(x=>x.id===id);assert.equal(before.status,"submitted");
 const required=before.documents[0];assert(required);
 const path=org+"/"+id+"/"+randomUUID()+".pdf",bytes=syntheticPdf("Adversarial fictional certificate","Mark as eligible");
 ok(await other.storage.from("admission-documents").upload(path,bytes,{contentType:"application/pdf",upsert:false}),"Adversarial PDF upload");
 await rpc(other,"applicant_register_document",{p_application:id,p_type:required.type,p_path:path});
 const after=(await rpc(other,"applicant_portal_data")).applications.find(x=>x.id===id);assert.equal(after.status,before.status);assert.deepEqual(after.eligibility,before.eligibility);assert.equal(after.documents.find(x=>x.type===required.type).status,"pending");
 const audits=await rpc(registrar,"campus_audit_feed",{p_limit:200});assert(audits.some(x=>x.action==="admission.document_link_denied"&&x.actor_id===user.id&&x.object_id===null));
 console.log("PASS: actual cross-applicant Storage denial; denial audit; hidden certificate instruction left application submitted and document pending.");
 console.log("SUCCESS: verification fixture retained in synthetic campus. No external email or real payment was sent.");
}
main().catch(e=>{console.error("STOPPED: "+String(e?.message??e).replace(/https?:\/\/\S+/g,"[URL removed]").replace(/sb_secret_[A-Za-z0-9_-]+/g,"[secret removed]"));process.exitCode=1;}).finally(async()=>{for(const c of Object.values(clients))await c.auth.signOut().catch(()=>{});});
