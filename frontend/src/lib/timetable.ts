/** Deterministic weekly timetable solver. Times are minutes from midnight.
 * No network/DB dependencies; the caller provides an authorized snapshot. */
export type Slot={id:string;day:number;start:number;end:number};
export type Room={id:string;label?:string;type:string;capacity:number};
export type Teacher={id:string;label?:string;qualifiedCourseIds:string[];maxMinutes:number;unavailableSlotIds:string[]};
export type Requirement={id:string;sectionId:string;groupId?:string|null;partitionId?:string|null;sectionLabel?:string;courseLabel?:string;size:number;courseId:string;roomType:string;minutes:number};
export type Placement={requirementId:string;roomId:string;teacherId:string;slotIds:string[];locked?:boolean};
export type Snapshot={slots:Slot[];rooms:Room[];teachers:Teacher[];requirements:Requirement[];published?:Placement[]};
export type Conflict={code:string;requirementIds:string[];message:string};
export type Result={placements:Placement[];unplaced:string[];conflicts:Conflict[];penalty:number;steps:number;complete:boolean;reason:string};
export type Options={maxSteps?:number;maxMillis?:number;fixed?:Placement[]};
const same=(a:Placement,b:Placement)=>a.roomId===b.roomId&&a.teacherId===b.teacherId&&a.slotIds.join(",")===b.slotIds.join(",");
const overlap=(a:Slot,b:Slot)=>a.day===b.day&&a.start<b.end&&b.start<a.end;
const time=(p:Placement,s:Snapshot)=>p.slotIds.map(id=>s.slots.find(x=>x.id===id)).filter((x):x is Slot=>!!x);
const clash=(a:Placement,b:Placement,s:Snapshot)=>time(a,s).some(x=>time(b,s).some(y=>overlap(x,y)));
const groupClash=(a:Requirement,b:Requirement)=>a.sectionId===b.sectionId&&(!a.groupId||!b.groupId||a.partitionId!==b.partitionId||a.groupId===b.groupId);
const problem=(code:string,requirementIds:string[],message:string):Conflict=>({code,requirementIds,message});
function unique<T extends {id:string}>(values:T[]){return new Set(values.map(v=>v.id)).size===values.length;}
export function preflight(s:Snapshot):Conflict[]{
 const issues:Conflict[]=[];
 if(!unique(s.slots)||!unique(s.rooms)||!unique(s.teachers)||!unique(s.requirements))issues.push(problem("DUPLICATE_ID",[],"Snapshot IDs must be unique."));
 if(s.slots.some(x=>!Number.isInteger(x.day)||x.day<1||x.day>7||!Number.isInteger(x.start)||!Number.isInteger(x.end)||x.start<0||x.end>1440||x.start>=x.end)||s.slots.some((a,i)=>s.slots.slice(i+1).some(b=>overlap(a,b))))issues.push(problem("INVALID_SLOTS",[],"Slots must be non-overlapping valid weekly intervals."));
 if(s.rooms.some(r=>!Number.isInteger(r.capacity)||r.capacity<1)||s.teachers.some(t=>!Number.isFinite(t.maxMinutes)||t.maxMinutes<=0)||s.requirements.some(r=>!Number.isInteger(r.size)||r.size<1||!Number.isInteger(r.minutes)||r.minutes<1))issues.push(problem("INVALID_INPUT",[],"Room sizes, teacher limits and meeting durations must be positive."));
 for(const r of s.requirements){
  if(!s.rooms.some(x=>x.type===r.roomType&&x.capacity>=r.size))issues.push(problem("NO_FITTING_ROOM",[r.id],"No "+r.roomType+" fits "+r.size+" students."));
  if(!s.teachers.some(t=>t.qualifiedCourseIds.includes(r.courseId)&&t.maxMinutes>=r.minutes))issues.push(problem("NO_QUALIFIED_TEACHER",[r.id],"No qualified teacher has the required workload limit."));
 }
 for(const type of new Set(s.requirements.map(r=>r.roomType))){
  const required=s.requirements.filter(r=>r.roomType===type),demand=required.reduce((n,r)=>n+r.minutes,0);
  const supply=s.rooms.filter(r=>r.type===type).length*s.slots.reduce((n,x)=>n+x.end-x.start,0);
  if(demand>supply)issues.push(problem("ROOM_HOURS",required.map(r=>r.id),type+" needs "+demand/60+" hours; only "+supply/60+" available."));
 }
 return issues;
}
/** Independent hard-rule checker; it never trusts a solver result. */
export function check(s:Snapshot,ps:Placement[],requireAll=true):Conflict[]{
 const issues:Conflict[]=[],seen=new Set<string>(),load=new Map<string,number>();
 for(const p of ps){
  const r=s.requirements.find(x=>x.id===p.requirementId),room=s.rooms.find(x=>x.id===p.roomId),teacher=s.teachers.find(x=>x.id===p.teacherId),slots=time(p,s).sort((a,b)=>a.start-b.start);
  if(seen.has(p.requirementId))issues.push(problem("DUPLICATE_MEETING",[p.requirementId],"Requirement placed more than once."));seen.add(p.requirementId);
  if(!r||!room||!teacher){issues.push(problem("UNKNOWN_RESOURCE",[p.requirementId],"Meeting, room or teacher is missing."));continue;}
  if(slots.length!==p.slotIds.length||new Set(p.slotIds).size!==p.slotIds.length||!slots.length||slots.some((x,i)=>i>0&&(x.day!==slots[0].day||slots[i-1].end!==x.start))||slots.reduce((n,x)=>n+x.end-x.start,0)!==r.minutes)issues.push(problem("INVALID_DURATION",[r.id],"Meeting must occupy contiguous slots of exactly its required duration."));
  if(room.capacity<r.size)issues.push(problem("ROOM_CAPACITY",[r.id],r.size+" students in "+room.capacity+" seats."));
  if(room.type!==r.roomType)issues.push(problem("ROOM_TYPE",[r.id],"Required room type: "+r.roomType));
  if(!teacher.qualifiedCourseIds.includes(r.courseId))issues.push(problem("TEACHER_QUALIFICATION",[r.id],"Teacher is not qualified for this course."));
  if(p.slotIds.some(id=>teacher.unavailableSlotIds.includes(id)))issues.push(problem("TEACHER_UNAVAILABLE",[r.id],"Teacher is unavailable during a selected slot."));
  load.set(teacher.id,(load.get(teacher.id)??0)+r.minutes);
 }
 for(const [id,minutes] of load){const t=s.teachers.find(x=>x.id===id)!;if(minutes>t.maxMinutes)issues.push(problem("TEACHER_WORKLOAD",ps.filter(p=>p.teacherId===id).map(p=>p.requirementId),"Teacher load "+minutes/60+"h exceeds "+t.maxMinutes/60+"h."));}
 for(let i=0;i<ps.length;i++)for(let j=i+1;j<ps.length;j++){
  const a=ps[i],b=ps[j];if(!clash(a,b,s))continue;
  const ar=s.requirements.find(r=>r.id===a.requirementId),br=s.requirements.find(r=>r.id===b.requirementId),ids=[a.requirementId,b.requirementId];
  if(a.roomId===b.roomId)issues.push(problem("ROOM_CLASH",ids,"Room is double-booked."));
  if(a.teacherId===b.teacherId)issues.push(problem("TEACHER_CLASH",ids,"Teacher is double-booked."));
  if(ar&&br&&groupClash(ar,br))issues.push(problem("SECTION_CLASH",ids,"Student groups overlap."));
 }
 if(requireAll)for(const r of s.requirements)if(!seen.has(r.id))issues.push(problem("UNPLACED",[r.id],"Required meeting has no placement."));
 return issues;
}
function bundles(s:Snapshot,minutes:number):string[][]{
 const sorted=[...s.slots].sort((a,b)=>a.day-b.day||a.start-b.start),out:string[][]=[];
 for(let i=0;i<sorted.length;i++){let sum=0,ids:string[]=[];for(let j=i;j<sorted.length;j++){
  if(j>i&&(sorted[j].day!==sorted[i].day||sorted[j-1].end!==sorted[j].start))break;
  sum+=sorted[j].end-sorted[j].start;ids.push(sorted[j].id);if(sum===minutes){out.push(ids);break;}if(sum>minutes)break;
 }}
 return out;
}
export function penalty(s:Snapshot,ps:Placement[]):number{
 let score=0;for(const p of ps){const old=s.published?.find(x=>x.requirementId===p.requirementId);if(s.published&&(!old||!same(old,p)))score+=5;}
 for(const teacher of s.teachers)for(let day=1;day<=7;day++){
  const slots=ps.filter(p=>p.teacherId===teacher.id).flatMap(p=>time(p,s)).filter(t=>t.day===day).sort((a,b)=>a.start-b.start);
  let run=0,end=-1;for(const slot of slots){if(slot.start!==end){if(run>180)score+=3;run=0;}run+=slot.end-slot.start;end=slot.end;}if(run>180)score+=3;
 }
 // Count gaps in each section's day (split siblings are treated as a single section here).
 for(const section of new Set(s.requirements.map(r=>r.sectionId)))for(let day=1;day<=7;day++){
  const slots=ps.filter(p=>s.requirements.find(r=>r.id===p.requirementId)?.sectionId===section).flatMap(p=>time(p,s)).filter(t=>t.day===day).sort((a,b)=>a.start-b.start);
  let end=-1;for(const t of slots){if(end>=0&&t.start>end)score+=2;end=Math.max(end,t.end);}
 }
 return score;
}
export function solve(s:Snapshot,options:Options={}):Result{
 const limit=Math.max(1,Math.min(options.maxSteps??10000,100000)),deadline=Date.now()+Math.max(1,Math.min(options.maxMillis??2500,60000));
 const fixed=(options.fixed??[]).map(x=>({...x,locked:true})),input=preflight(s),fixedConflicts=check(s,fixed,false);
 const fail=(reason:string,conflicts:Conflict[]):Result=>({placements:fixed,unplaced:s.requirements.filter(r=>!fixed.some(p=>p.requirementId===r.id)).map(r=>r.id),conflicts,penalty:penalty(s,fixed),steps:0,complete:false,reason});
 if(input.length)return fail("Input infeasible",input);if(fixedConflicts.length)return fail("Locked conflicts must be resolved by the coordinator",fixedConflicts);
 const choices=new Map<string,Placement[]>();
 for(const r of s.requirements){if(fixed.some(p=>p.requirementId===r.id))continue;const out:Placement[]=[];
  for(const room of s.rooms.filter(x=>x.type===r.roomType&&x.capacity>=r.size))for(const teacher of s.teachers.filter(t=>t.qualifiedCourseIds.includes(r.courseId)&&t.maxMinutes>=r.minutes))for(const slotIds of bundles(s,r.minutes)){
   if(Date.now()>deadline||out.length>=50000)return fail("Candidate generation limit exceeded",[problem("SEARCH_LIMIT",[r.id],"Reduce the snapshot or increase the search budget.")]);
   const p={requirementId:r.id,roomId:room.id,teacherId:teacher.id,slotIds};
   if(!slotIds.some(id=>teacher.unavailableSlotIds.includes(id))&&check(s,[...fixed,p],false).length===0)out.push(p);
  }choices.set(r.id,out);
 }
 const order=s.requirements.filter(r=>choices.has(r.id)).sort((a,b)=>choices.get(a.id)!.length-choices.get(b.id)!.length||b.size-a.size||a.id.localeCompare(b.id));
 let steps=0,best:Placement[]=[...fixed],bestPenalty=penalty(s,best),stopped=false;
 const visit=(index:number,current:Placement[])=>{
  if(steps>=limit||Date.now()>deadline){stopped=true;return;}
  if(current.length>best.length||(current.length===best.length&&penalty(s,current)<bestPenalty)){best=[...current];bestPenalty=penalty(s,best);}
  if(index>=order.length)return;
  const candidates=choices.get(order[index].id)!.filter(p=>check(s,[...current,p],false).length===0).sort((a,b)=>penalty(s,[...current,a])-penalty(s,[...current,b]));
  for(const p of candidates){steps++;visit(index+1,[...current,p]);if(best.length===s.requirements.length||stopped)return;}
  // Keep searching other requirements to produce the best partial draft if infeasible.
  steps++;visit(index+1,current);
 };
 visit(0,fixed);
 const conflicts=check(s,best),unplaced=conflicts.filter(c=>c.code==="UNPLACED").flatMap(c=>c.requirementIds);
 return {placements:best,unplaced,conflicts,penalty:penalty(s,best),steps,complete:conflicts.length===0,reason:conflicts.length===0?"All hard rules satisfied":stopped?"Search limit reached; partial draft returned":"No complete schedule found"};
}
/** Repair selected meetings only. Oversized selected lab groups are balanced; others remain fixed. */
export function repair(s:Snapshot,existing:Placement[],selectedIds:string[],options:Options={}):{snapshot:Snapshot;result:Result;changedMeetings:number}{
 const selected=new Set(selectedIds),requirements:Requirement[]=[];
 if(existing.some(p=>p.locked&&selected.has(p.requirementId)))return {snapshot:s,result:{placements:existing,unplaced:[],conflicts:[problem("LOCKED_MEETING",selectedIds,"Locked meetings cannot be repaired automatically.")],penalty:penalty(s,existing),steps:0,complete:false,reason:"Locked meeting"},changedMeetings:0};
 for(const r of s.requirements){
  const capacity=Math.max(0,...s.rooms.filter(x=>x.type===r.roomType).map(x=>x.capacity));
  if(selected.has(r.id)&&r.roomType==="lab"&&capacity>0&&r.size>capacity){
   const count=Math.ceil(r.size/capacity);for(let i=0;i<count;i++)requirements.push({...r,id:r.id+"-split-"+(i+1),groupId:r.id+"-group-"+(i+1),size:Math.floor(r.size/count)+(i<r.size%count?1:0)});
  }else requirements.push(r);
 }
 const snapshot={...s,requirements,published:existing};
 const result=solve(snapshot,{...options,fixed:existing.filter(p=>!selected.has(p.requirementId))});
 const changedMeetings=result.placements.filter(p=>!existing.some(old=>old.requirementId===p.requirementId&&same(old,p))).length;
 return {snapshot,result,changedMeetings};
}

