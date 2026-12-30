import { useState } from "react";
import type { FormEvent } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import { KnowledgeAdmin } from "./KnowledgeAdmin";
import { BookOpen, Search, ShieldCheck } from "lucide-react";

type Passage={policy_title:string;version_no:number;section_label:string;valid_from:string;owner_office:string;excerpt:string;is_demo:boolean;source_label:string|null;coverage:number};
type Answer={mode:"retrieval"|"model_selected"|"not_found";reason?:string;passages:Passage[];source_ids:number[]};
export function Knowledge({client,role}:{client:SupabaseClient;role:string}){
 const [question,setQuestion]=useState("");const [answer,setAnswer]=useState<Answer|null>(null);const [busy,setBusy]=useState(false);const [error,setError]=useState("");const [useModel,setUseModel]=useState(false);
 async function search(e:FormEvent){e.preventDefault();if(busy||question.trim().length<3)return;setBusy(true);setError("");setAnswer(null);
 try{
  if(useModel){const {data,error}=await client.functions.invoke("knowledge-answer",{body:{question:question.trim(),use_model:true}});if(!error&&data?.passages&&Array.isArray(data.source_ids)){setAnswer(data as Answer);return;}}
  const {data,error}=await client.rpc("knowledge_retrieve",{p_question:question.trim()});if(error)throw error;
  const passages=(data??[]) as Passage[];setAnswer({mode:passages.length?"retrieval":"not_found",passages,source_ids:passages.map((_,i)=>i+1),reason:useModel?"External model unavailable; using local retrieval":undefined});
 }catch(e){setError(e&&typeof e==="object"&&"message" in e?String(e.message):"Search unavailable.");}finally{setBusy(false);}}
 return <><section className="panel"><div className="section-head"><div><span className="eyebrow">Campus Knowledge</span><h2><BookOpen size={22}/> Ask institutional policies</h2><p>Find approved policy excerpts and dated source citations. No automatic eligibility or refund decisions.</p></div><span className="secure-tag"><ShieldCheck size={16}/> Role-filtered</span></div>
 <form className="stack" onSubmit={search}><label>Question<input value={question} onChange={e=>setQuestion(e.target.value)} minLength={3} maxLength={500} required placeholder="Can I get my tuition back?"/></label><label><input type="checkbox" checked={useModel} onChange={e=>setUseModel(e.target.checked)}/> Optional AI evidence selection (synthetic demo policies only)</label>{useModel&&<p className="hint">With an enabled external model, the question and synthetic excerpts are sent to OpenAI. Do not enter names, IDs, phone numbers or private information.</p>}<div className="actions"><button className="primary" disabled={busy||question.trim().length<3}><Search size={16}/> {busy?"Searching…":"Search approved policies"}</button>{["Can I get my tuition back?","library deposit"].map(x=><button type="button" className="secondary" key={x} onClick={()=>setQuestion(x)} disabled={busy}>{x}</button>)}</div></form>
 {error&&<div className="alert" role="alert">{error}</div>}
 {answer?.mode==="not_found"&&<div className="detail-card" role="status"><h3>No adequate approved policy found</h3><p>Try more specific keywords or contact the appropriate campus office. This is not an institutional decision.</p></div>}
 {answer&&answer.mode!=="not_found"&&<section className="detail-card"><h3>{answer.mode==="model_selected"?"AI-selected source answer":"Source-grounded answer"}</h3>{answer.reason&&<p className="hint">{answer.reason}</p>}{answer.source_ids.map(id=>{const p=answer.passages[id-1];return p?<p key={id}>{p.excerpt} <a href={"#policy-source-"+id}>[{id}]</a></p>:null;})}</section>}
 {answer?.mode==="not_found"&&answer.passages.length>0&&<p className="hint">Related excerpts are shown below; they were not selected as an answer.</p>}
 {answer?.passages.map((r,i)=><article className="detail-card" key={i} id={"policy-source-"+(i+1)}><h3>[{i+1}] {r.policy_title} · Section {r.section_label}</h3><p className="hint">Version {r.version_no} · Valid from {r.valid_from}{r.is_demo?" · Synthetic demo policy":""}</p>{r.source_label&&<p>Source: {r.source_label}</p>}<details><summary>View exact excerpt</summary><blockquote>{r.excerpt}</blockquote></details><p>Contact: {r.owner_office} · Term coverage: {Math.round(r.coverage*100)}%</p></article>)}
 <p className="hint">Fictional demonstration policies, not Bennett University rules. Retrieval uses lexical matching and controlled synonyms, not embeddings. AI selection is optional; it never writes new policy claims.</p></section>{["registrar","campus_administrator"].includes(role)&&<KnowledgeAdmin client={client}/>}</>;
}
