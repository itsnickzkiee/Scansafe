const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),ts=require('typescript'),vm=require('node:vm');
const src=fs.readFileSync(path.join(__dirname,'../src/services/mapSpaces.ts'),'utf8');
const code=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const row={space_id:1,shelter_id:1,space_code:'A1',space_name:'Hallway A1',is_primary:true,status:'active',capacity:6,current_occupancy:2};
function fixture(replies){
 const calls=[],module={exports:{}};
 const sb={rpc:async name=>{calls.push(name);return replies.shift()},from:()=>{throw Error('Direct table access must not be used')}};
 vm.runInNewContext(code,{module,exports:module.exports,require:()=>({backend:()=>sb})});
 return {read:module.exports.readMapSpaces,calls};
}
test('staff map uses deployed snapshot spaces, not unrelated records',async()=>{const f=fixture([{data:{spaces:[row],evacuees:[{name:'fixture'}]},error:null}]);assert.equal((await f.read())[0].current_occupancy,2);assert.deepEqual(f.calls,['scansafe_admin_dashboard_snapshot'])});
test('missing staff snapshot can use existing shared availability',async()=>{const f=fixture([{error:{code:'PGRST202'}},{data:[row],error:null}]);assert.equal((await f.read())[0].capacity,6);assert.deepEqual(f.calls,['scansafe_admin_dashboard_snapshot','get_scansafe_map_availability'])});
test('permission failure is not bypassed',async()=>{const f=fixture([{error:{code:'42501'}}]);await assert.rejects(f.read(),/42501/);assert.equal(f.calls.length,1)});
test('missing endpoints are reported without querying denied tables',async()=>{const f=fixture([{error:{code:'PGRST202'}},{error:{code:'42883'}}]);await assert.rejects(f.read(),/PGRST202.*42883/)});
test('malformed counts are never substituted with zero',async()=>{const f=fixture([{data:{spaces:[{...row,capacity:null}]},error:null}]);await assert.rejects(f.read(),/Incomplete map availability/)});
test('missing spaces property is rejected',async()=>{const f=fixture([{data:{evacuees:[]},error:null}]);await assert.rejects(f.read(),/Incomplete map availability/)});

