const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),ts=require('typescript'),vm=require('node:vm');
const code=ts.transpileModule(fs.readFileSync(path.join(__dirname,'../src/services/groupStay.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
function fixture(response){const calls=[],module={exports:{}};vm.runInNewContext(code,{module,exports:module.exports,require:()=>({backend:()=>({rpc:async(name,args)=>{calls.push({name,args});return response}})})});return {...module.exports,calls}}
test('staff group stay uses deployed read endpoint',async()=>{const f=fixture({data:{group_id:12,stay_status:'released',readmission_ready:false,cooldown_remaining_seconds:3600},error:null});assert.equal((await f.readGroupStay(12)).stay_status,'released');assert.equal(f.calls[0].name,'get_scansafe_staff_group_stay');assert.equal(f.calls[0].args.p_group_id,12)});
test('wrong group fails closed',async()=>{const f=fixture({data:{group_id:99}});await assert.rejects(f.readGroupStay(12),/does not match/)});
test('permission denial is displayed',async()=>{const f=fixture({error:{code:'42501'}});await assert.rejects(f.readGroupStay(12),/42501/)});

