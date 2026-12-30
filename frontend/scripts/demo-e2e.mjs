// Run locally on the dedicated Aster synthetic demo project, never a production university.
import assert from "node:assert/strict";
import {randomBytes,randomUUID} from "node:crypto";
import {writeFileSync,existsSync} from "node:fs";
import {createClient} from "@supabase/supabase-js";
import {pathToFileURL} from "node:url";

const org="11111111-1111-4111-8111-111111111111",dept="22222222-2222-4222-8222-222222222222",programme="33333333-3333-4333-8333-333333333333",term="44444444-4444-4444-8444-444444444444",section="66666666-6666-4666-8666-666666666666",bank="77777777-7777-4777-8777-777777777777";
const roles=["applicant","admissions_officer","registrar","accounts_officer","timetable_coordinator","teacher","guardian"];
export function syntheticPdf(label,hiddenText=""){
 const safe=String(label).replace(/[^a-zA-Z0-9 -]/g," ").slice(0,90);
 const hidden=String(hiddenText).replace(/[^a-zA-Z0-9 -]/g," ").slice(0,90);
 const stream="BT /F1 18 Tf 48 740 Td (SYNTHETIC DEMO ONLY) Tj 0 -32 Td /F1 12 Tf ("+safe+") Tj 0 -24 Td (Not a genuine identity or academic document.) Tj"+(hidden?" 0 -24 Td 3 Tr ("+hidden+") Tj 0 Tr":"")+" ET";
 const objects=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>","<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>","<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>","<< /Length "+Buffer.byteLength(stream)+" >>\nstream\n"+stream+"\nendstream"];
 let pdf="%PDF-1.4\n",offsets=[0];for(let i=0;i<objects.length;i++){offsets.push(Buffer.byteLength(pdf));pdf+=(i+1)+" 0 obj\n"+objects[i]+"\nendobj\n";}
 const start=Buffer.byteLength(pdf);pdf+="xref\n0 "+offsets.length+"\n0000000000 65535 f \n"+offsets.slice(1).map(x=>String(x).padStart(10,"0")+" 00000 n \n").join("")+"trailer\n<< /Size "+offsets.length+" /Root 1 0 R >>\nstartxref\n"+start+"\n%%EOF\n";return Buffer.from(pdf);
}
export function checkPublicKey(key){
 if(typeof key!=="string"||!key)throw Error("Public anon/publishable key required.");
 if(key.startsWith("sb_publishable_"))return;
 const parts=key.split(".");if(parts.length!==3)throw Error("Use only a Supabase public anon/publishable key.");
 let payload;try{payload=JSON.parse(Buffer.from(parts[1],"base64url").toString());}catch{throw Error("Invalid public key format.");}
 if(payload.role!=="anon")throw Error("Refusing a non-anon JWT key for user clients.");
}
const requireResult=(r,label)=>{if(r.error)throw Error(label+": "+(r.error.message||r.error.code||("HTTP "+r.status)));return r.data;};
const rpc=async(c,name,args={})=>requireResult(await c.rpc(name,args),name);
function date(d){return d.toISOString().slice(0,10);}
const plusDays=(d,n)=>new Date(d.getTime()+n*86400000);
export function assertSeatRace(results){
 assert.equal(results.length,2);
 const winners=results.filter(r=>!r.error&&r.data?.status==="offered");
 const losers=results.filter(r=>r.error&&/no seat is free/i.test(r.error.message??""));
 assert.equal(winners.length,1,"Exactly one request must receive the last seat");
 assert.equal(losers.length,1,"Other request must be rejected specifically for capacity");
 return winners[0].data;
}
async function testLastSeat(registrar,officer,registrarId,run){
 const raceSection=randomUUID();
 requireResult(await registrar.from("sections").insert({id:raceSection,organization_id:org,programme_id:programme,academic_term_id:term,code:"RACE-"+run,name:"Synthetic last-seat race",capacity:1,status:"active",created_by:registrarId,updated_by:registrarId}),"Race section");
 const required=requireResult(await officer.from("programme_document_requirements").select("document_type").eq("organization_id",org).eq("programme_id",programme),"Race document requirements");
 assert(required.length>0);
 const apps=[];
 for(let i=0;i<2;i++){
  const app=await rpc(officer,"create_admission",{p_programme:programme,p_term:term,p_name:"Synthetic Race Applicant "+(i+1),p_email:"race-"+run+"-"+i+"@example.invalid",p_score:71.4});
  const submitted=await rpc(officer,"advance_admission",{p_application:app,p_expected_version:1,p_action:"submit"});assert.equal(submitted.status,"submitted");
  for(const d of required){
   const path=org+"/"+app+"/"+randomUUID()+".pdf";
   requireResult(await officer.storage.from("admission-documents").upload(path,syntheticPdf("Race "+d.document_type),{contentType:"application/pdf",upsert:false}),"Race synthetic PDF");
   const doc=await rpc(officer,"register_admission_document",{p_application:app,p_type:d.document_type,p_path:path});
   await rpc(officer,"decide_admission_document",{p_document:doc,p_verified:true,p_reason:null});
  }
  const verified=await rpc(officer,"advance_admission",{p_application:app,p_expected_version:submitted.version,p_action:"verify_documents"});assert.equal(verified.status,"documents_verified");
  apps.push({id:app,version:verified.version});
 }
 const replyBy=plusDays(new Date(),2).toISOString();
 const results=await Promise.all(apps.map(app=>registrar.rpc("issue_admission_offer",{p_application:app.id,p_expected_version:app.version,p_section:raceSection,p_reply_by:replyBy})));
 const winner=assertSeatRace(results);
 const holds=requireResult(await registrar.from("admission_seat_holds").select("application_id,status").eq("organization_id",org).eq("section_id",raceSection),"Race hold verification");
 assert.equal(holds.length,1);assert.equal(holds[0].application_id,winner.id);
 const plans=requireResult(await registrar.from("admission_fee_plans").select("application_id").eq("organization_id",org).in("application_id",apps.map(a=>a.id)),"Race fee plan verification");
 assert.equal(plans.length,1);assert.equal(plans[0].application_id,winner.id);
 console.log("PASS: two simultaneous API offer requests, one last seat, one capacity rejection, exactly one hold and fee plan.");
}
async function main(){
 const env=process.env;
 assert.equal(env.DEMO_CONFIRM,"RUN_PERSISTENT_SYNTHETIC_DEMO","Set DEMO_CONFIRM=RUN_PERSISTENT_SYNTHETIC_DEMO only after checking your demo project.");
 assert(env.SUPABASE_URL&&env.SUPABASE_SERVICE_ROLE_KEY,"Set private SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in the local terminal.");
 const publicKey=env.SUPABASE_ANON_KEY;checkPublicKey(publicKey);
 const url=new URL(env.SUPABASE_URL);assert(url.protocol==="https:"&&url.hostname.endsWith(".supabase.co"),"Use the dedicated hosted Supabase project URL.");
 assert.notEqual(publicKey,env.SUPABASE_SERVICE_ROLE_KEY,"Do not use the privileged key in user clients.");
 const settings={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
 const admin=createClient(url.origin,env.SUPABASE_SERVICE_ROLE_KEY,settings);
 const campus=requireResult(await admin.from("organizations").select("id,name").eq("id",org).single(),"Verify demo campus");
 assert.equal(campus.name,"Aster Demo University");
 const counts=await rpc(admin,"demo_preflight");
 for(const table of ["organization_memberships","admission_applications","student_enrollments","faculty_profiles","timetable_versions","timetable_slots","finance_payments","parent_notices"]){
  assert.equal(Number(counts[table]),0,"Refuse repeated or non-empty demo: "+table);
 }
 console.log("PASS: service-only demo preflight verified empty synthetic campus.");
 const run=randomBytes(5).toString("hex"),credentialsFile=".env.demo-accounts-"+run+".json";
 assert(!existsSync(credentialsFile),"Credentials file already exists.");
 const credentials=Object.fromEntries(roles.map(role=>[role,{email:role.replaceAll("_","-")+"-"+run+"@example.invalid",password:randomBytes(24).toString("base64url")+"!Aa1"}]));
 writeFileSync(credentialsFile,JSON.stringify(credentials,null,2)+"\n",{mode:0o600,flag:"wx"});
 console.log("Private credentials file created (ignored by Git): "+credentialsFile+" — do not share or commit it.");
 const clients={},ids={};let applicationId;
 try{
 for(const role of roles){
  const {user}=requireResult(await admin.auth.admin.createUser({...credentials[role],email_confirm:true,app_metadata:{active_organization_id:org}}),"Create "+role);assert(user?.id);
  ids[role]=user.id;requireResult(await admin.from("user_profiles").upsert({id:user.id,full_name:"Synthetic "+role.replaceAll("_"," ")}),"Create profile");
  requireResult(await admin.from("organization_memberships").insert({organization_id:org,user_id:user.id,role,status:"active"}),"Create membership");
  const c=createClient(url.origin,publicKey,settings);requireResult(await c.auth.signInWithPassword(credentials[role]),"Sign in "+role);
  const memberships=await rpc(c,"my_campus_memberships");assert(memberships.some(m=>m.organization_id===org&&m.role===role),"Actual session role mismatch");
  clients[role]=c;
 }
 console.log("PASS: seven actual Auth sign-ins and active memberships.");
 const applicant=clients.applicant,officer=clients.admissions_officer,registrar=clients.registrar,accounts=clients.accounts_officer,coordinator=clients.timetable_coordinator,guardian=clients.guardian;
 const dob=new Date();dob.setUTCFullYear(dob.getUTCFullYear()-17);
 applicationId=await rpc(applicant,"applicant_create",{p_programme:programme,p_term:term,p_name:"Synthetic Demo Student "+run,p_dob:date(dob),p_score:71.4});
 const portal=await rpc(applicant,"applicant_portal_data");const a=portal.applications.find(x=>x.id===applicationId);assert(a&&a.documents.length===4);
 let firstPath,firstBytes;
 for(const d of a.documents){
  const bytes=syntheticPdf(d.label),path=org+"/"+applicationId+"/"+randomUUID()+".pdf";
  requireResult(await applicant.storage.from("admission-documents").upload(path,bytes,{contentType:"application/pdf",upsert:false}),"Upload real synthetic PDF");
  await rpc(applicant,"applicant_register_document",{p_application:applicationId,p_type:d.type,p_path:path});
  if(!firstPath){firstPath=path;firstBytes=bytes;}
 }
 const signed=requireResult(await applicant.storage.from("admission-documents").createSignedUrl(firstPath,60),"Own signed URL");
 const response=await fetch(signed.signedUrl);assert(response.ok,"Own private object fetch failed");assert.deepEqual(Buffer.from(await response.arrayBuffer()),firstBytes);
 const denied=await accounts.storage.from("admission-documents").createSignedUrl(firstPath,60);assert(denied.error||!denied.data?.signedUrl,"Accounts role obtained signed evidence URL");
 const forbidden=await applicant.rpc("issue_admission_offer",{p_application:applicationId,p_expected_version:1,p_section:section,p_reply_by:plusDays(new Date(),2).toISOString()});assert(forbidden.error,"Applicant performed registrar approval");
 console.log("PASS: four real PDF uploads, byte-exact own download, Accounts evidence denial, applicant approval denial.");
 const docs=requireResult(await officer.from("admission_documents").select("id").eq("organization_id",org).eq("application_id",applicationId),"Read staff checklist");assert.equal(docs.length,4);
 for(const d of docs)await rpc(officer,"decide_admission_document",{p_document:d.id,p_verified:true,p_reason:null});
 const reviewed=await rpc(officer,"advance_admission",{p_application:applicationId,p_expected_version:1,p_action:"verify_documents"});assert.equal(reviewed.status,"documents_verified");
 const offer=await rpc(registrar,"issue_admission_offer",{p_application:applicationId,p_expected_version:reviewed.version,p_section:section,p_reply_by:plusDays(new Date(),2).toISOString()});assert.equal(offer.status,"offered");
 const accepted=await rpc(applicant,"applicant_decide_offer",{p_application:applicationId,p_version:offer.version,p_accept:true});assert.equal(accepted.status,"accepted");
 assert.equal((await rpc(applicant,"applicant_portal_data")).applications[0].enrollment,null);
 console.log("PASS: human verification, registrar offer, applicant acceptance, no premature enrollment.");
 const ledger=await rpc(accounts,"finance_ledger");const first=ledger.find(x=>x.application_id===applicationId&&x.installment_no===1);assert(first);assert.equal(Number(first.amount_paise),2860000);
 const imported=await rpc(accounts,"finance_import_statement",{p_account:bank,p_filename:"synthetic-"+run+".csv",p_opening:0,p_closing:Number(first.amount_paise),p_rows:[{value_date:date(new Date()),bank_reference:"DEMO-"+run,narration:"Synthetic demonstration credit only",direction:"credit",amount_paise:Number(first.amount_paise)}]});
 const p=requireResult(await accounts.from("finance_payments").select("id").eq("organization_id",org).eq("import_id",imported.import_id).single(),"Find synthetic credit");
 const allocated=await rpc(accounts,"finance_allocate",{p_payment:p.id,p_items:[{installment_id:first.installment_id,amount_paise:Number(first.amount_paise)}],p_reason:"Synthetic demonstration verified allocation"});assert.equal(allocated.enrollments,1);
 const rows=requireResult(await accounts.from("finance_allocations").select("id").eq("organization_id",org).eq("payment_id",p.id),"Allocation record");assert.equal(rows.length,1);
 const receipt=requireResult(await accounts.from("finance_receipts").select("id,receipt_number").eq("organization_id",org).eq("allocation_id",rows[0].id).single(),"Receipt");assert(receipt.receipt_number);
 const enrolled=(await rpc(applicant,"applicant_portal_data")).applications.find(x=>x.id===applicationId);assert.equal(enrolled.status,"enrolled");assert.equal(enrolled.enrollment.section,"Section B");
 console.log("PASS: 28,600 INR invented credit, reconciled receipt, enrollment visible to applicant. No real payment.");
 const en=requireResult(await registrar.from("student_enrollments").select("id").eq("organization_id",org).eq("application_id",applicationId).single(),"Enrollment record");
 const faculty=requireResult(await registrar.from("faculty_profiles").insert({organization_id:org,user_id:ids.teacher,department_id:dept,employee_code:"DEMO-"+run,designation:"Demonstration Lecturer",max_weekly_hours:18}).select("id").single(),"Faculty profile");
 const course=requireResult(await registrar.from("courses").select("id").eq("organization_id",org).eq("code","DEMO_DB").single(),"Course");
 const room=requireResult(await registrar.from("rooms").select("id").eq("organization_id",org).eq("code","DEMO-LH1").single(),"Room");
 requireResult(await coordinator.from("section_courses").insert({organization_id:org,section_id:section,course_id:course.id,faculty_profile_id:faculty.id,weekly_hours:2}),"Course assignment");
 await rpc(coordinator,"timetable_initialize_slots",{p_term:term});
 const snapshot=await rpc(coordinator,"timetable_snapshot",{p_term:term,p_capacity_mode:"enrolled"});assert.equal(snapshot.requirements.length,2);assert(snapshot.requirements.every(r=>r.size===1));
 const placements=snapshot.requirements.map((r,i)=>({requirementId:r.id,roomId:room.id,teacherId:faculty.id,slotIds:[snapshot.slots.find(s=>s.day===i+1&&s.start===540).id]}));
 const version=await rpc(coordinator,"timetable_create_draft",{p_term:term,p_label:"Synthetic Demo "+run,p_capacity_mode:"enrolled"});
 const saved=await rpc(coordinator,"timetable_save_draft",{p_version:version,p_revision:1,p_placements:placements});assert(saved.saved);
 const submitted=await rpc(coordinator,"timetable_submit",{p_version:version,p_revision:saved.revision});assert(submitted.submitted);
 const published=await rpc(registrar,"timetable_decide",{p_version:version,p_revision:submitted.revision,p_publish:true,p_reason:"Synthetic demo publication"});assert(published.published);
 const workload=await rpc(registrar,"timetable_workload",{p_term:term});assert(workload.some(x=>x.faculty_id===faculty.id&&Number(x.allocated_minutes)===120));
 console.log("PASS: live enrollment drives saved and published timetable; workload two hours.");
 const link=await rpc(officer,"parent_create_link",{p_enrollment:en.id,p_guardian:ids.guardian,p_until:date(plusDays(new Date(),30)),p_basis:"Synthetic institution-approved reference"});
 await rpc(registrar,"parent_verify_link",{p_link:link,p_verify:true});
 await rpc(guardian,"parent_set_consent",{p_link:link,p_granted:true});
 const preview=await rpc(officer,"parent_preview",{p_section:section});assert.equal(preview.eligible,1);
 const notice=await rpc(officer,"parent_queue",{p_section:section});const result=await rpc(officer,"parent_process",{p_notice:notice});
 if(result.deferred)console.log("DEFERRED: portal delivery respects quiet hours. Process from staff portal at "+result.not_before);
 else {assert.equal(result.delivered,1);assert.equal((await rpc(guardian,"parent_inbox")).notices.length,1);console.log("PASS: guardian consent and portal notice.");}
 if(env.DEMO_RACE_CONFIRM==="RUN_SYNTHETIC_LAST_SEAT_RACE")await testLastSeat(registrar,officer,ids.registrar,run);
 console.log("SUCCESS: persistent synthetic demo prepared. Open the frontend and use the locally saved account credentials; no real email or payment was sent.");
 }catch(e){console.error("STOPPED: "+errorSafe(e)+" — partial synthetic data may exist. Do not rerun automatically. Review the demo project and private account file.");process.exitCode=1;}
 finally{for(const c of Object.values(clients))await c.auth.signOut().catch(()=>{});}
}
function errorSafe(e){return String(e?.message??e).replace(/https?:\/\/\S+/g,"[URL removed]").replace(/[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}/g,"[token removed]").replace(/sb_secret_[A-Za-z0-9_-]+/g,"[secret removed]");}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href)main().catch(e=>{console.error(errorSafe(e));process.exitCode=1;});
