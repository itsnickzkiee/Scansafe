const {test}=require('node:test');
const assert=require('node:assert/strict');
const ts=require('typescript');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const source=fs.readFileSync(path.join(__dirname,'../src/services/registrations.ts'),'utf8');
const compiled=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
function harness(respond){const calls=[];const module={exports:{}};const sb={rpc:async(name,args)=>{calls.push({name,args});return respond(name,args)}};vm.runInNewContext(compiled,{module,exports:module.exports,require:name=>{assert.equal(name,'./supabase');return {backend:()=>sb}}});return {svc:module.exports,calls}}
const pending={data:{evacuee:{evacuee_id:12,approval_status:'pending'}},error:null};
test('approval uses actual selected ID and existing backend procedure',async()=>{const {svc,calls}=harness(n=>n==='get_scansafe_registration_details'?pending:{data:'TEST-BARCODE',error:null});assert.match(await svc.decide(12,'approve',[],''),/barcode returned/);assert.equal(calls[1].name,'approve_evacuee_registration');assert.equal(calls[1].args.p_evacuee_id,12)});
test('rejection preserves structured reasons and note',async()=>{const {svc,calls}=harness(n=>n==='get_scansafe_registration_details'?pending:{data:{rejected:true,evacuee_id:12},error:null});await svc.decide(12,'reject',['id_unreadable'],'Replace image');assert.equal(calls[1].name,'reject_evacuee_registration_v2');assert.equal(calls[1].args.p_issues[0],'id_unreadable');assert.equal(calls[1].args.p_note,'Replace image')});
test('nonpending registration does not issue a mutation',async()=>{const {svc,calls}=harness(()=>({data:{evacuee:{evacuee_id:12,approval_status:'approved'}},error:null}));await assert.rejects(svc.decide(12,'approve',[],''),/no longer pending/);assert.equal(calls.length,1)});
test('wrong registration response fails closed',async()=>{const {svc,calls}=harness(()=>({data:{evacuee:{evacuee_id:99,approval_status:'pending'}},error:null}));await assert.rejects(svc.decide(12,'approve',[],''),/does not match/);assert.equal(calls.length,1)});
test('backend error never falls back to legacy rejection',async()=>{const {svc,calls}=harness(n=>n==='get_scansafe_registration_details'?pending:{error:{code:'PGRST202',message:'Missing procedure'}});await assert.rejects(svc.decide(12,'reject',['invalid_id'],''),/could not be confirmed/);assert.equal(calls.length,2)});
test('approval without returned barcode does not claim barcode issuance',async()=>{const {svc}=harness(n=>n==='get_scansafe_registration_details'?pending:{data:null,error:null});await assert.rejects(svc.decide(12,'approve',[],''),/verify barcode issuance/)});
test('directory never substitutes demo data',async()=>{const {svc}=harness(()=>({data:{evacuees:[]},error:null}));assert.equal((await svc.readDirectory()).rows.length,0)});
test('permission failure does not fall back to table reads',async()=>{const {svc,calls}=harness(()=>({error:{code:'42501'}}));await assert.rejects(svc.readDirectory(),/Unable to load/);assert.equal(calls.length,1)});


test('rejection must confirm exact record',async()=>{const {svc}=harness(n=>n==='get_scansafe_registration_details'?pending:{data:{rejected:true,evacuee_id:99},error:null});await assert.rejects(svc.decide(12,'reject',['invalid_id'],''),/could not be confirmed/)});
test('invalid correction reasons never reach backend',async()=>{const {svc,calls}=harness(()=>pending);await assert.rejects(svc.decide(12,'reject',['other'],''),/correction reasons/);assert.equal(calls.length,0)});
test('coverage accepts recorded address when separate fields absent',()=>{const {svc}=harness(()=>pending);assert.equal(svc.coverage({address:'Abangan Norte, Marilao, Bulacan'}),'Within coverage');assert.equal(svc.coverage({address:'Abangan Norte'}),'Requires verification')});

test('coverage includes both eligible barangays but still requires Marilao',()=>{const {svc}=harness(()=>pending);assert.equal(svc.coverage({barangay:'Abangan Sur',city:'Marilao'}),'Within coverage');assert.equal(svc.coverage({barangay:'Abangan Norte',city:'Marilao'}),'Within coverage');assert.equal(svc.coverage({barangay:'Abangan Sur',city:'Other municipality'}),'Requires verification');assert.equal(svc.coverage({barangay:'Other barangay',city:'Marilao'}),'Requires verification')});
