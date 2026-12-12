const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path'),ts=require('typescript'),vm=require('node:vm');
const code=ts.transpileModule(fs.readFileSync(path.join(__dirname,'../src/services/managedReservationStage.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const person=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0'),uid='staff-fixture';
const review={viewer_id:uid,reservation_id:1,group_id:7,operation_id:2,revision:3,status:'split',reserved_slots:2,barcode_id:9,evacuee_id:8,members:[{person_id:person(1),space_id:1,space_name:'A',present:false,arrived_before:false},{person_id:person(2),space_id:2,space_name:'B',present:false,arrived_before:false}]};
function fixture(response,actors=[uid,uid]){const calls=[],module={exports:{}};let i=0;vm.runInNewContext(code,{module,exports:module.exports,require:()=>({backend:()=>({auth:{getSession:async()=>({data:{session:{user:{id:actors[Math.min(i++,actors.length-1)]}}},error:null})},rpc:async(n,a)=>{calls.push([n,a]);return response}})})});return {...module.exports,calls};}
test('staged lookup requires representative barcode and two distinct rooms',async()=>{const f=fixture({data:review});assert.equal((await f.lookupManagedBarcode(' TEST ')).reserved_slots,2);assert.equal(f.calls[0][0],'stage_lookup_managed_barcode');assert.equal(f.calls[0][1].p_barcode,'TEST');await assert.rejects(fixture({data:{...review,barcode_id:null}}).lookupManagedBarcode('TEST'),/barcode could not/);});
test('attendance sends exact reviewed revision and records selected member only',async()=>{const result={...review,revision:4,confirmed:true,action:'arrival',recorded_count:1,members:[{...review.members[0],present:true,arrived_before:true},review.members[1]]};const f=fixture({data:result});assert.equal((await f.recordManagedAttendance('TEST',review,[person(1)],'arrival')).members[1].present,false);assert.equal(f.calls[0][1].p_revision,3);assert.equal(f.calls[0][0],'stage_record_managed_attendance');});
test('stale request has no fallback and wrong receipt rejected',async()=>{const f=fixture({error:{code:'40001'}});await assert.rejects(f.recordManagedAttendance('TEST',review,[person(1)],'arrival'),/Scan again/);assert.equal(f.calls.length,1);await assert.rejects(fixture({data:{...review,confirmed:true,recorded_count:1,action:'arrival'}}).recordManagedAttendance('TEST',review,[person(1)],'arrival'),/not confirmed/);});
test('owner portal denies wrong viewer and accepts null for no managed reservation',async()=>{await assert.rejects(fixture({data:{viewer_id:'different',reservation:review}}).readMyManagedReservation(),/Portal response/);assert.equal(await fixture({data:{viewer_id:uid,reservation:null}}).readMyManagedReservation(),null);});
test('managed report never treats managed present as more than reserved',async()=>{const f=fixture({data:{viewer_id:uid,spaces:[{space_id:1,reserved_slots:2,managed_confirmed_present:1}]}});assert.equal((await f.readManagedReport())[0].managed_confirmed_present,1);await assert.rejects(fixture({data:{viewer_id:uid,spaces:[{space_id:1,reserved_slots:1,managed_confirmed_present:2}]}}).readManagedReport(),/not confirmed/);});
test('account switch and unauthorized response fail closed',async()=>{await assert.rejects(fixture({data:review},[uid,'changed']).lookupManagedBarcode('TEST'),/Account changed/);await assert.rejects(fixture({error:{code:'42501'}}).lookupManagedBarcode('TEST'),/unavailable/);});

test('managed attendance rejects wrong visit phase before sending any write',async()=>{
 const f=fixture({data:review});
 await assert.rejects(f.recordManagedAttendance('TEST',review,[person(1)],'reentry'),/eligible members/);
 const departed={...review,members:[{...review.members[0],arrived_before:true},review.members[1]]};
 await assert.rejects(f.recordManagedAttendance('TEST',departed,[person(1)],'arrival'),/eligible members/);
 assert.equal(f.calls.length,0);
});
test('managed receipt rejects changed unselected member, placement or reservation mode',async()=>{
 const good={...review,revision:4,confirmed:true,action:'arrival',recorded_count:1,members:[{...review.members[0],present:true,arrived_before:true},review.members[1]]};
 for(const bad of [{...good,members:[good.members[0],{...good.members[1],present:true,arrived_before:true}]},{...good,members:[{...good.members[0],space_id:3},good.members[1]]},{...good,status:'reunified',members:good.members.map(m=>({...m,space_id:1}))}]){
  const f=fixture({data:bad});await assert.rejects(f.recordManagedAttendance('TEST',review,[person(1)],'arrival'),/not confirmed/);assert.equal(f.calls.length,1);
 }
});