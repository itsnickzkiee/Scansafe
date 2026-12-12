/* Read-only inventory. Historical SQL fixtures are deliberately not rewritten.
   Textual inventory is a discovery aid, not a complete call-graph/security proof. */
const cp=require('node:child_process'),fs=require('node:fs'),path=require('node:path');
const root=path.resolve(__dirname,'../..');
const run=(...args)=>cp.execFileSync('git',args,{cwd:root,encoding:'utf8'});
const files=run('ls-files','frontend/src','supabase','database','tests/schema-parity-validation').trim().split(/\r?\n/).filter(Boolean);
const output={sourceRevision:run('rev-parse','HEAD').trim(),frontendLiteralReferences:[],frontendRpcCalls:[],schemaFunctions:[],historicalSqlFiles:[]};
const watched=/gbeaa|assign_scansafe_reviewed_manual|assign_group_to_space|scan_and_assign_evacuee|confirm_scansafe_readmission|confirm_scansafe_household_arrivals|record_scansafe_household_attendance|split_proposal|transfer_scansafe_household|release_scansafe_reviewed/i;
for(const file of files){
 if(!/\.(?:tsx?|sql)$/.test(file))continue;
 const source=fs.readFileSync(path.join(root,file),'utf8');
 if(file.startsWith('frontend/src/')){
  if(/gbeaa/i.test(source))output.frontendLiteralReferences.push(file);
  for(const m of source.matchAll(/\.rpc\(\s*['"]([^'"]+)['"]/g)){
   if(watched.test(m[1]))output.frontendRpcCalls.push({file,rpc:m[1]});
  }
 }else if(file.startsWith('tests/schema-parity-validation/06-functions-')){
  const starts=[...source.matchAll(/^CREATE OR REPLACE FUNCTION ([\w.]+)\(/gmi)];
  starts.forEach((m,i)=>{
   const body=source.slice(m.index,starts[i+1]?.index??source.length);
   const references=[...new Set([...body.matchAll(/\b(?:public|scansafe_private)\.([a-z_][a-z0-9_]*)\s*\(/gi)].map(x=>x[1]).filter(n=>watched.test(n)||/scansafe_ops_scan_base|scansafe_readmission_scan_base|scansafe_scan_and_assign_canonical|scansafe_ops_manual_base|confirm_member_arrivals|record_household_attendance|reviewed_manual_assignment/.test(n)))].filter(n=>n!==m[1].split('.').at(-1));
   const assignmentInsert=/insert\s+into\s+(?:public\.)?accommodation_assignments\b/i.test(body);
   const assignmentUpdate=/update\s+(?:public\.)?accommodation_assignments\b/i.test(body);
   if(references.length||assignmentInsert||assignmentUpdate||/gbeaa/i.test(body))output.schemaFunctions.push({file,function:m[1],references,assignmentInsert,assignmentUpdate,mentionsGBEAA:/gbeaa/i.test(body)});
  });
 }else if(/gbeaa/i.test(source))output.historicalSqlFiles.push(file);
}
console.log(JSON.stringify(output,null,2));