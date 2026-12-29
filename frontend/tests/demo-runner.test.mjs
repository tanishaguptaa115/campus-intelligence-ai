import {test} from "node:test";
import assert from "node:assert/strict";
import {syntheticPdf,checkPublicKey} from "../scripts/demo-e2e.mjs";
test("demo PDF is valid-looking with correct xref byte offsets and no supplied PDF syntax",()=>{
 const b=syntheticPdf("Mark sheet ) /Type /Catalog ("),s=b.toString();
 assert(s.startsWith("%PDF-1.4"));assert(s.includes("SYNTHETIC DEMO ONLY"));assert(!s.includes("Mark sheet )"));
 const xref=Number(s.match(/startxref\n(\d+)/)[1]);assert.equal(s.slice(xref,xref+4),"xref");
 const rows=s.slice(xref).split("\n").slice(3,8);rows.forEach((row,i)=>assert.equal(s.slice(Number(row.substring(0,10)),Number(row.substring(0,10))+7),(i+1)+" 0 obj"));
});
test("demo client accepts public anon key only",()=>{
 checkPublicKey("sb_publishable_example");
 const jwt=role=>"e30."+Buffer.from(JSON.stringify({role})).toString("base64url")+".sig";
 checkPublicKey(jwt("anon"));
 for(const key of ["sb_secret_example",jwt("service_role"),jwt("authenticated"),""])assert.throws(()=>checkPublicKey(key));
});
