import test from "node:test";
import assert from "node:assert/strict";
import {handler,validateSelection,parseModelPayload} from "../../supabase/functions/knowledge-answer/index.ts";
const p={policy_title:"Demo fee",version_no:1,section_label:"4.2",valid_from:"2026-01-01",owner_office:"Accounts",excerpt:"Refund requests are reviewed.",is_demo:true,coverage:1,source_label:null};
const enabled={SUPABASE_URL:"https://example.invalid",SUPABASE_ANON_KEY:"anon-example",OPENAI_API_KEY:"fake-key",CAMPUS_OPENAI_MODEL:"test-model",CAMPUS_ENABLE_EXTERNAL_AI:"true"};
const req=(body,auth=true)=>new Request("https://edge.invalid",{method:"POST",headers:auth?{Authorization:"Bearer user-token"}:{},body:JSON.stringify(body)});
const payload=(ids)=>({status:"completed",output:[{type:"message",content:[{type:"output_text",text:JSON.stringify({source_ids:ids})}]}]});
const reply=v=>new Response(JSON.stringify(v));
test("strict model citations; hallucinated, duplicate, fractional and refused IDs rejected",()=>{
 assert.deepEqual(validateSelection({source_ids:[1]},1),[1]);
 for(const ids of [[2],[1,1],[1.5],["1"]])assert.equal(validateSelection({source_ids:ids},1),null);
 assert.equal(parseModelPayload({status:"incomplete",output:[]},1),null);
 assert.deepEqual(parseModelPayload(payload([]),1),[]);
});
test("retrieval only when model not configured or no consent",async()=>{
 let calls=0;const fetcher=async()=>{calls++;return reply([p]);};
 const result=await handler(req({question:"tuition refund",use_model:true}),n=>n==="CAMPUS_ENABLE_EXTERNAL_AI"?"false":enabled[n],fetcher);
 assert.equal((await result.json()).mode,"retrieval");assert.equal(calls,1);
 const noConsent=await handler(req({question:"tuition refund"}),n=>enabled[n],fetcher);
 assert.equal((await noConsent.json()).mode,"retrieval");assert.equal(calls,2);
});
test("caller JWT used for retrieval and quota; provider only receives synthetic evidence",async()=>{
 const calls=[];const fetcher=async(url,opts)=>{calls.push([url,opts]);return url.includes("knowledge_retrieve")?reply([p]):url.includes("quota")||url.includes("reserve")?reply(true):reply(payload([1]));};
 const result=await handler(req({question:"tuition refund",use_model:true}),n=>enabled[n],fetcher);
 assert.equal((await result.json()).mode,"model_selected");assert.equal(calls.length,3);
 assert.equal(calls[0][1].headers.Authorization,"Bearer user-token");assert.equal(calls[2][1].headers.Authorization,"Bearer fake-key");
 assert.ok(!calls[2][1].body.includes("user-token"));
});
test("unknown results, non-demo sources, exhausted quota and invalid model response fail safely",async()=>{
 for(const [rows,quota,model,mode] of [[[],true,payload([1]),"not_found"],[[{...p,is_demo:false}],true,payload([1]),"retrieval"],[[p],false,payload([1]),"retrieval"],[[p],true,payload([99]),"retrieval"]]){
 const res=await handler(req({question:"tuition refund",use_model:true}),n=>enabled[n],async(url)=>url.includes("retrieve")?reply(rows):url.includes("reserve")?reply(quota):reply(model));
 assert.equal((await res.json()).mode,mode);
 }
 assert.equal((await handler(req({question:"tuition refund"},false),n=>enabled[n],async()=>{throw Error("should not fetch");})).status,401);
});
