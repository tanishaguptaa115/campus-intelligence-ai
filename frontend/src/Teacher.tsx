import {useEffect,useState} from "react";
import type {SupabaseClient} from "@supabase/supabase-js";
import {CalendarDays,Clock3,RefreshCw} from "lucide-react";
type Meeting={id:string;course:string;section:string;room:string;group:string|null;students:number;duration:number;day:number;start:number;end:number};
type Term={term:string;term_id:string;starts_on:string;ends_on:string;version:string;published_at:string;meetings:Meeting[]};
type Schedule={profile:{employee_code:string;designation:string;max_weekly_hours:number}|null;terms:Term[]};
const days=["","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"];
const clock=(n:number)=>String(Math.floor(n/60)).padStart(2,"0")+":"+String(n%60).padStart(2,"0");
export function Teacher({client}:{client:SupabaseClient}){
 const [data,setData]=useState<Schedule|null>(null),[term,setTerm]=useState(""),[busy,setBusy]=useState(true),[error,setError]=useState(""),[refresh,setRefresh]=useState(0);
 useEffect(()=>{let alive=true;setBusy(true);setError("");client.rpc("teacher_published_schedule").then(({data,error})=>{if(!alive)return;if(error){setError(error.message);setData(null);}else{const d=data as Schedule;setData(d);setTerm(old=>d.terms.some(t=>t.term_id===old)?old:d.terms.find(t=>t.meetings.length)?.term_id??d.terms[0]?.term_id??"");}setBusy(false);});return()=>{alive=false;};},[client,refresh]);
 const selected=data?.terms.find(t=>t.term_id===term);const hours=(selected?.meetings.reduce((n,m)=>n+m.duration,0)??0)/60;
 return <div className="stack"><div className="overview-hero"><div><h2>My teaching schedule</h2><p>Only your assigned meetings in the latest published timetable for each academic term.</p></div><button className="secondary" disabled={busy} onClick={()=>setRefresh(x=>x+1)}><RefreshCw size={16}/> Refresh</button></div>
 {busy&&<p role="status">Loading published schedule…</p>}{error&&<div className="alert" role="alert">{error}</div>}
 {data&&!data.profile&&<section className="panel"><h3>No active faculty profile</h3><p>Contact the academic office to complete your staff setup.</p></section>}
 {data?.profile&&<><section className="panel"><h3>{data.profile.designation}</h3><p>{data.profile.employee_code}</p>{data.terms.length>0&&<label>Academic term<select value={term} onChange={e=>setTerm(e.target.value)}>{data.terms.map(t=><option value={t.term_id} key={t.term_id}>{t.term}</option>)}</select></label>}</section>
 <div className="metrics"><article className="metric"><div className="metric-top">Published meetings <CalendarDays size={18}/></div><strong>{selected?.meetings.length??0}</strong></article><article className="metric"><div className="metric-top">Weekly hours <Clock3 size={18}/></div><strong>{hours} / {data.profile.max_weekly_hours}</strong></article></div>
 <section className="panel"><h2>Published classes</h2>{selected&&<p>{selected.version} · {selected.term}</p>}{selected?.meetings.length?<div className="table-wrap"><table><thead><tr><th>Day</th><th>Time</th><th>Course</th><th>Section</th><th>Room</th><th>Students</th></tr></thead><tbody>{selected.meetings.map(m=><tr key={m.id}><td>{days[m.day]??m.day}</td><td>{clock(m.start)} – {clock(m.end)}</td><td>{m.course}</td><td>{m.section}{m.group?" · "+m.group:""}</td><td>{m.room}</td><td>{m.students}</td></tr>)}</tbody></table></div>:<p>No published classes assigned for this term.</p>}</section></>}
 </div>;
}
