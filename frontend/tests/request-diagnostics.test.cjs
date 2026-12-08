const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path'),ts=require('typescript'),vm=require('node:vm');
function load(name,dependencies={},globals={}){
 const source=fs.readFileSync(path.join(__dirname,'../src/services/'+name+'.ts'),'utf8');
 const code=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
 const module={exports:{}};
 vm.runInNewContext(code,{module,exports:module.exports,require:()=>dependencies,...globals});
 return module.exports;
}
test('diagnostics retains only operation name, status and error code',async()=>{
 const s=load('requestDiagnostics',{}, {URL,fetch:async()=>new Response(JSON.stringify({code:'PGRST202',message:'fixture detail not retained'}),{status:404})});
 await s.trackedFetch('https://example.test/rest/v1/rpc/get_scansafe_operations');
 const rows=s.recentRequests();
 assert.equal(rows.length,1);assert.equal(rows[0].operation,'RPC get_scansafe_operations');assert.equal(rows[0].code,'PGRST202');assert.equal(rows[0].status,404);
 assert.equal(JSON.stringify(rows).includes('fixture detail'),false);
 assert.equal(JSON.stringify(rows).includes('example.test'),false);
 s.clearRequests();assert.equal(s.recentRequests().length,0);
});
test('successful responses and network failures are distinguished',async()=>{
 let fail=false;
 const s=load('requestDiagnostics',{}, {URL,fetch:async()=>{if(fail)throw Error('fixture');return new Response('{}',{status:200})}});
 await s.trackedFetch('https://example.test/rest/v1/accommodation_spaces');
 fail=true;await assert.rejects(s.trackedFetch('https://example.test/rest/v1/accommodation_spaces'));
 assert.equal(s.recentRequests()[0].code,'NETWORK');assert.equal(s.recentRequests()[1].outcome,'ok');
});
test('non-database endpoints are omitted',async()=>{
 const s=load('requestDiagnostics',{}, {URL,fetch:async()=>new Response('{}',{status:200})});
 await s.trackedFetch('https://example.test/auth/v1/token');await s.trackedFetch('https://example.test/storage/v1/object');
 assert.equal(s.recentRequests().length,0);
});

