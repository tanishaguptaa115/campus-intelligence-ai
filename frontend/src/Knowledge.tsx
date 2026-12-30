import { useState } from "react";
import type { FormEvent } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import { KnowledgeAdmin } from "./KnowledgeAdmin";
import { BookOpen, Search, ShieldCheck } from "lucide-react";

type Passage={policy_title:string;version_no:number;section_label:string;valid_from:string;owner_office:string;excerpt:string;is_demo:boolean};
export function Knowledge({client,role}:{client:SupabaseClient;role:string}){
 const [question,setQuestion]=useState("");const [results,setResults]=useState<Passage[]>([]);const [busy,setBusy]=useState(false);const [searched,setSearched]=useState(false);const [error,setError]=useState("");
 async function search(e:FormEvent){e.preventDefault();if(busy||question.trim().length<3)return;setBusy(true);setError("");setResults([]);setSearched(false);
 try{const {data,error}=await client.rpc("knowledge_search",{p_question:question.trim()});if(error)throw error;setResults((data??[]) as Passage[]);setSearched(true);}
 catch(e){setError(e&&typeof e==="object"&&"message" in e?String(e.message):"Search unavailable.");}finally{setBusy(false);}}
 return <><section className="panel"><div className="section-head"><div><span className="eyebrow">Campus Knowledge · retrieval preview</span><h2><BookOpen size={22}/> Find institutional policies</h2><p>Search currently approved sources available to your role. Exact source excerpts only; no generated decisions.</p></div><span className="secure-tag"><ShieldCheck size={16}/> Role-filtered</span></div>
 <form className="stack" onSubmit={search}><label>Ask a policy question or enter keywords<input value={question} onChange={e=>setQuestion(e.target.value)} minLength={3} maxLength={500} required placeholder="e.g. tuition refund"/></label><div className="actions"><button className="primary" disabled={busy||question.trim().length<3}><Search size={16}/> {busy?"Searching…":"Search approved policies"}</button>{["tuition refund","library deposit"].map(x=><button type="button" className="secondary" key={x} onClick={()=>setQuestion(x)} disabled={busy}>{x}</button>)}</div></form>
 {error&&<div className="alert" role="alert">{error}</div>}
 {searched&&!results.length&&<div className="detail-card" role="status"><h3>No matching approved policy found</h3><p>Try shorter keywords or contact the appropriate campus office. This is not an institutional decision.</p></div>}
 {results.map((r,i)=><article className="detail-card" key={i}><h3>{r.policy_title} · Section {r.section_label}</h3><p className="hint">Version {r.version_no} · Valid from {r.valid_from}{r.is_demo?" · Synthetic demo policy":""}</p><blockquote>{r.excerpt}</blockquote><p>Contact: {r.owner_office}</p></article>)}
 <p className="hint">Demonstration content is fictional and does not represent Bennett University policy. Keyword retrieval only; semantic search and model generation are not connected.</p></section>{["registrar","campus_administrator"].includes(role)&&<KnowledgeAdmin client={client}/>}</>;
}
