const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),ts=require('typescript'),vm=require('node:vm');
const src=fs.readFileSync(path.join(__dirname,'../src/services/dashboard.ts'),'utf8');
const code=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const row={space_id:1,space_code:'A1',space_name:'Hallway A1',capacity:10,current_occupancy:2,is_primary:true,status:'active'};
const snapshot={stats:{pending_registrations:1,approved_evacuees:2,total_evacuees:3,total_capacity:10,current_occupancy:2,available_spaces:1,occupancy_percent:20},evacuees:[{evacuee_id:1,full_name:'Fixture Pending',approval_status:'pending'},{evacuee_id:2,full_name:'Fixture Approved',approval_status:'approved'}],spaces:[row],activity:[{event_type:'registration_submitted',title:'Registration submitted',description:'Fixture activity',created_at:'2026-12-05T00:00:00Z'}]};
function fixture(response){const calls=[],module={exports:{}};vm.runInNewContext(code,{module,exports:module.exports,require:()=>({backend:()=>({rpc:async name=>{calls.push(name);return response},from:()=>{throw Error('Direct table read forbidden')}})})});return {...module.exports,calls}}
test('dashboard uses deployed snapshot contract and pending records',async()=>{const f=fixture({data:snapshot,error:null});const d=await f.readDashboardSnapshot();assert.equal(d.occupied,2);assert.equal(d.pendingRows.length,1);assert.equal(d.activity.length,1);assert.deepEqual(f.calls,['scansafe_admin_dashboard_snapshot'])});
test('missing counts are not treated as zeros',()=>{const f=fixture({});assert.throws(()=>f.parseDashboard({...snapshot,stats:{...snapshot.stats,total_capacity:null}}),/Incomplete/)});
test('RPC denial is reported without table fallback',async()=>{const f=fixture({error:{code:'42501'}});await assert.rejects(f.readDashboardSnapshot(),/42501/);assert.equal(f.calls.length,1)});

