export type StatementRow={value_date:string;bank_reference:string;narration:string;direction:string;amount_paise:number};
export function parseMoney(v:string,signed=false):number{
  const x=v.trim();if(!(signed?/^-?\d+(\.\d{1,2})?$/:/^\d+(\.\d{1,2})?$/).test(x))throw new Error("Use rupee amounts with up to two decimal places.");
  const negative=x.startsWith("-"),[whole,fraction=""]=x.replace(/^-/,"").split(".");const result=Number(whole)*100+Number(fraction.padEnd(2,"0"));
  if(!Number.isSafeInteger(result))throw new Error("Amount is too large.");return negative?-result:result;
}
export function parseStatement(text:string):StatementRow[]{
  const rows:string[][]=[];let row:string[]=[],cell="",quoted=false,closed=false;
  for(let k=0;k<text.length;k++){const c=text[k];if(quoted){if(c==='"'){if(text[k+1]==='"'){cell+='"';k++;}else{quoted=false;closed=true;}}else cell+=c;continue;}
    if(c==='"'){if(cell||closed)throw new Error("Invalid CSV quoting.");quoted=true;}
    else if(c===","){row.push(cell);cell="";closed=false;}
    else if(c==="\n"||c==="\r"){if(c==="\r"&&text[k+1]==="\n")k++;row.push(cell);if(row.some(s=>s.trim()))rows.push(row);row=[];cell="";closed=false;}
    else{if(closed)throw new Error("Invalid characters after quoted CSV cell.");cell+=c;}
  }
  if(quoted)throw new Error("Unclosed CSV quote.");row.push(cell);if(row.some(s=>s.trim()))rows.push(row);
  const header=rows.shift()?.map(s=>s.replace(/^\uFEFF/,"").trim().toLowerCase());
  if(!header||header.join(",")!=="value_date,bank_reference,narration,direction,amount")throw new Error("CSV header must be value_date,bank_reference,narration,direction,amount.");
  if(!rows.length||rows.length>250)throw new Error("Use 1–250 data rows.");
  return rows.map((r,i)=>{if(r.length!==5)throw new Error("CSV column count error at row "+(i+2));const [date,ref,narration,dir,amount]=r;
    if(!/^\d{4}-\d{2}-\d{2}$/.test(date.trim())||!ref.trim()||ref.trim().length>100||narration.length>200||!["credit","debit"].includes(dir.trim().toLowerCase()))throw new Error("Invalid row "+(i+2));
    const paise=parseMoney(amount);if(paise<=0)throw new Error("Amount must be positive at row "+(i+2));
    return {value_date:date.trim(),bank_reference:ref.trim(),narration,direction:dir.trim().toLowerCase(),amount_paise:paise};
  });
}
