import assert from "node:assert/strict";
import {test} from "node:test";
import {readFileSync} from "node:fs";
import ts from "typescript";
const src=readFileSync(new URL("../src/lib/timetable.ts",import.meta.url),"utf8");
const {outputText}=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2022}});
const {check,preflight,solve,repair}=await import("data:text/javascript;base64,"+Buffer.from(outputText).toString("base64"));
const slots=[{id:"t10",day:2,start:600,end:660},{id:"t11",day:2,start:660,end:720},{id:"t14",day:2,start:840,end:900},{id:"t15",day:2,start:900,end:960},{id:"w10",day:3,start:600,end:660},{id:"w11",day:3,start:660,end:720}];
const scenario={slots,rooms:[{id:"lab",type:"lab",capacity:30},{id:"lecture",type:"classroom",capacity:40}],teachers:[{id:"kulkarni",qualifiedCourseIds:["db","theory"],maxMinutes:600,unavailableSlotIds:[]},{id:"rao",qualifiedCourseIds:["db"],maxMinutes:120,unavailableSlotIds:["t10","t11","t14","t15"]}],requirements:[{id:"A",sectionId:"A",size:28,courseId:"theory",roomType:"classroom",minutes:120},{id:"B",sectionId:"B",size:34,courseId:"db",roomType:"lab",minutes:120}]};
const original=[{requirementId:"A",roomId:"lecture",teacherId:"kulkarni",slotIds:["t10","t11"],locked:true},{requirementId:"B",roomId:"lab",teacherId:"kulkarni",slotIds:["t10","t11"]}];
test("PRD 34 in 30 and teacher clash detected",()=>{assert.deepEqual(check(scenario,original).map(c=>c.code).sort(),["ROOM_CAPACITY","TEACHER_CLASH"]);});
test("repair two balanced groups; locked lecture unchanged",()=>{const {snapshot,result,changedMeetings}=repair(scenario,original,["B"]);assert.equal(result.complete,true);assert.deepEqual(snapshot.requirements.filter(r=>r.sectionId==="B").map(r=>r.size),[17,17]);assert.equal(changedMeetings,2);assert.equal(check(snapshot,result.placements).length,0);assert.deepEqual(result.placements.find(p=>p.requirementId==="A").slotIds,["t10","t11"]);});
test("34 lab hours vs 30 hours preflight",()=>{const s={slots:Array.from({length:30},(_,i)=>({id:String(i),day:Math.floor(i/6)+1,start:540+i%6*60,end:600+i%6*60})),rooms:[{id:"lab",type:"lab",capacity:30}],teachers:[{id:"t",qualifiedCourseIds:["db"],maxMinutes:2400,unavailableSlotIds:[]}],requirements:Array.from({length:17},(_,i)=>({id:String(i),sectionId:String(i),size:17,courseId:"db",roomType:"lab",minutes:120}))};const issues=preflight(s);assert.ok(issues.some(c=>c.code==="ROOM_HOURS"&&c.message.includes("34 hours")&&c.message.includes("30 available")));assert.equal(solve(s).steps,0);});
test("locked conflict cannot be moved automatically",()=>{assert.equal(repair(scenario,original,["A"]).result.reason,"Locked meeting");});
test("teacher availability and section clash checked independently",()=>{const s={...scenario,requirements:[...scenario.requirements,{id:"B2",sectionId:"B",size:10,courseId:"db",roomType:"lab",minutes:120}]};const p=[...original,{requirementId:"B2",roomId:"lab",teacherId:"rao",slotIds:["t10","t11"]}];const c=check(s,p);assert.ok(c.some(x=>x.code==="TEACHER_UNAVAILABLE"));assert.ok(c.some(x=>x.code==="SECTION_CLASH"));});

