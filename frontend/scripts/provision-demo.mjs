// Run only locally against the intended demo project. Keep credentials in your terminal.
import { createClient } from '@supabase/supabase-js';
const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, DEMO_EMAIL, DEMO_PASSWORD, DEMO_ROLE='registrar' }=process.env;
const org='11111111-1111-4111-8111-111111111111';
if(process.env.DEMO_CONFIRM!=='ASTER_SYNTHETIC_ONLY') throw new Error('Set DEMO_CONFIRM=ASTER_SYNTHETIC_ONLY after verifying the target demo project.');
if(!SUPABASE_URL||!SUPABASE_SERVICE_ROLE_KEY||!DEMO_EMAIL||!DEMO_PASSWORD||DEMO_PASSWORD.length<14||!['registrar','admissions_officer','accounts_officer','finance_head','timetable_coordinator','head_of_department','teacher','guardian','applicant','student','system_administrator','campus_administrator','placement_officer'].includes(DEMO_ROLE)) throw new Error('Set SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, DEMO_EMAIL, DEMO_PASSWORD (14+ chars); DEMO_ROLE registrar, admissions_officer, accounts_officer, finance_head, timetable_coordinator head_of_department, teacher, guardian, applicant, student, system_administrator, campus_administrator or placement_officer.');
const client=createClient(SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
const {data:campus,error:campusError}=await client.from('organizations').select('id,name').eq('id',org).single();
if(campusError||campus?.name!=='Aster Demo University') throw new Error('Demo campus missing. Apply the synthetic seed in the correct project first.');
if(!DEMO_EMAIL.toLowerCase().endsWith('@example.invalid')) throw new Error('Use a synthetic @example.invalid address. No real email will be sent.');
const {data,error}=await client.auth.admin.createUser({email:DEMO_EMAIL,password:DEMO_PASSWORD,email_confirm:true,app_metadata:{active_organization_id:org}});
if(error||!data.user)throw new Error(error?.message??'User creation failed.');
const user=data.user.id;
const {error:profileError}=await client.from('user_profiles').upsert({id:user,full_name:'Demo '+DEMO_ROLE.replaceAll('_',' ')});
if(profileError)throw new Error('User created, but profile provisioning failed. Inspect the new user in Auth before retrying: '+profileError.message);
const {error:membershipError}=await client.from('organization_memberships').insert({organization_id:org,user_id:user,role:DEMO_ROLE,status:'active'});
if(membershipError)throw new Error('User created, but membership provisioning failed. Inspect the new user in Auth before retrying: '+membershipError.message);
console.log('Demo account provisioned. Sign in with your locally chosen credentials. No password was printed.');
