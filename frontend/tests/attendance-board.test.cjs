const {test}=require('node:test'),assert=require('node:assert/strict'),ts=require('typescript'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const m={exports:{}};
vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,'../src/services/attendanceBoard.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,{module:m,exports:m.exports,require:()=>({})});
const {buildAttendanceBoard}=m.exports;
const ev=(visit_id,person_id,kind,event_at,group_id=1)=>({visit_id,person_id,kind,event_at,group_id,operation_id:1,representative:'Rep '+group_id,member_name:person_id,relationship:'x'});
const stay=(group_id,extra={})=>({stay_id:group_id,operation_id:1,group_id,space_code:'A1',space_name:null,departure_time:null,...extra});
test('present excludes checked-out members and released households, keeps re-entry and history',()=>{
 const events=[ev(1,'a','arrival','2026-01-01T01:00:00Z'),ev(1,'a','departure','2026-01-01T02:00:00Z'),ev(2,'a','arrival','2026-01-01T03:00:00Z'),ev(3,'b','arrival','2026-01-01T01:00:00Z'),ev(3,'b','departure','2026-01-01T02:00:00Z'),ev(4,'c','arrival','2026-01-01T01:00:00Z',2)];
 const r=buildAttendanceBoard(events,[stay(1),stay(2,{departure_time:'2026-01-01T04:00:00Z'})]);
 assert.equal(r.households.length,1);
 assert.equal(JSON.stringify(r.households[0].members.map(x=>x.person_id)),'["a"]');
 assert.equal(r.households[0].space,'A1');
 assert.equal(r.events.length,6);
 assert.equal(r.events[0].visit_id,2);
});
test('missing accommodation is reported as null',()=>{assert.equal(buildAttendanceBoard([ev(1,'a','arrival','2026-01-01T01:00:00Z')],[]).households[0].space,null)});
