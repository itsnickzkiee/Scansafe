const {test}=require('node:test'),assert=require('node:assert/strict'),ts=require('typescript'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const uid='00000000-0000-4000-8000-000000000001',other='00000000-0000-4000-8000-000000000002',stamp='2026-12-05T14:00:00Z';
const row={request_id:7,owner_id:'fixture-owner',version:2,status:'pending',priority:'normal',recipient_scope:'household',recipient_person_id:null,recipient_name:null,recipient_relationship:null,staff_priority:null,priority_reviews:[],fulfillment_tracking:true,assigned_staff_id:null,assigned_staff_name:null,staff_assigned_at:null,staff_assignment_events:[],fulfillment_events:[],items:[{item_id:11,item_name:'Fixture water',category:'water',quantity:3,unit:'bottle',fulfilled_quantity:0},{item_id:12,item_name:'Fixture food',category:'food',quantity:1,unit:'pack',fulfilled_quantity:0}]};
const assigned={...row,version:3,assigned_staff_id:uid,assigned_staff_name:'Fixture Admin',staff_assigned_at:stamp,staff_assignment_events:[{event_id:1,previous_staff_id:null,previous_staff_name:null,staff_id:uid,staff_name:'Fixture Admin',actor_name:'Fixture Admin',reason:'Fixture assignment',created_at:stamp,request_version:3}]};
const ready={...assigned,status:'ready_for_pickup',version:5};
const event={fulfillment_id:1,item_id:11,quantity:3,method:'pickup',actor_name:'Fixture Admin',note:'Fixture handover',created_at:stamp,request_version:6};
const partial={...ready,version:6,items:[{...ready.items[0],fulfilled_quantity:3},ready.items[1]],fulfillment_events:[event]};
const complete={...partial,version:7,status:'provided',items:[partial.items[0],{...partial.items[1],fulfilled_quantity:1}],fulfillment_events:[event,{...event,fulfillment_id:2,item_id:12,quantity:1,request_version:7}]};
const directory={viewer_id:uid,can_assign:true,personnel:[{id:uid,name:'Fixture Admin',role:'admin'},{id:other,name:'Fixture Staff',role:'staff'}]};
function harness(reply=assigned,options=directory){const calls=[];const sb={auth:{getSession:async()=>({data:{session:{user:{id:options.viewer_id}}},error:null})},rpc:async(n,a)=>{calls.push([n,a]);return {data:n==='get_scansafe_need_staff_options'?options:reply,error:null}}};const m={exports:{}};vm.runInNewContext(ts.transpileModule(fs.readFileSync(path.join(__dirname,'../src/services/operations.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,{module:m,exports:m.exports,require:()=>({backend:()=>sb})});return {s:m.exports,calls}}
test('admin assignment sends version and selected staff identifier',async()=>{const {s,calls}=harness();const d=await s.assignNeedStaff(row,uid,'Fixture assignment');assert.equal(d.assigned_staff_id,uid);assert.equal(calls[1][0],'assign_scansafe_need_staff');assert.equal(calls[1][1].p_expected_version,2)});
test('nonadmin cannot assign; unassigned request cannot process',async()=>{const {s,calls}=harness(assigned,{...directory,can_assign:false});await assert.rejects(s.assignNeedStaff(row,uid,'Fixture assignment'),/Administrator/);assert.equal(calls.length,1);assert.equal(s.canProcessNeed(row,directory),false);assert.equal(s.canProcessNeed(assigned,{...directory,viewer_id:other,can_assign:false}),false);assert.equal(s.canProcessNeed(assigned,{...directory,can_assign:false}),true)});
test('one fully handed-over item is partial until all items fulfilled',async()=>{const {s,calls}=harness(partial);const d=await s.recordNeedFulfillment(ready,11,3,'Fixture handover',true);assert.equal(d.status,'ready_for_pickup');assert.equal(s.remainingNeed(d.items[1]),1);assert.equal(calls[0][1].p_expected_version,5);assert.equal(calls[0][1].p_confirmed,true)});
test('last remaining handover completes request',async()=>{const {s}=harness(complete);const d=await s.recordNeedFulfillment(partial,12,1,'Fixture handover',true);assert.equal(d.status,'provided');assert.equal(d.fulfillment_events.length,2)});
test('invalid quantities, confirmation and direct completion blocked',async()=>{const {s,calls}=harness();await assert.rejects(s.recordNeedFulfillment(ready,11,4,'Fixture',true));await assert.rejects(s.recordNeedFulfillment(ready,11,1,'Fixture',false));await assert.rejects(s.recordNeedFulfillment(ready,999,1,'Fixture',true));await assert.rejects(s.updateNeed(ready,'provided','Done'));assert.equal(calls.length,0)});
test('history consistency detects invented totals and premature completion',()=>{const {s}=harness();assert.equal(s.validNeedTracking(partial),true);assert.equal(s.validNeedTracking(complete),true);assert.equal(s.validNeedTracking({...partial,status:'provided'}),false);assert.equal(s.validNeedTracking({...partial,fulfillment_events:[]}),false);assert.equal(s.validNeedTracking({...row,fulfillment_tracking:false,items:row.items.map(i=>({...i,fulfilled_quantity:null}))}),true)});


test('Delivered requires canonical completion and all verified fulfillment events to be delivery',()=>{
 const {s}=harness();
 const delivery={...complete,fulfillment_events:complete.fulfillment_events.map(f=>({...f,method:'delivery'}))};
 assert.equal(s.needDisplayStatus(delivery),'delivered');
 assert.equal(s.needDisplayLabel(delivery),'Delivered');
 assert.equal(s.needHistoryLabel(delivery,'provided'),'Delivered');
 assert.equal(s.needDisplayStatus(complete),'provided');
 assert.equal(s.needDisplayStatus({...delivery,status:'for_delivery'}),'for_delivery');
 assert.equal(s.needDisplayStatus({...delivery,items:partial.items}),'provided');
 assert.equal(s.needDisplayStatus({...delivery,fulfillment_events:[] }),'provided');
 assert.equal(s.needDisplayStatus({...delivery,fulfillment_events:[delivery.fulfillment_events[0],complete.fulfillment_events[1]]}),'provided');
 assert.equal(s.needDisplayStatus({...delivery,fulfillment_tracking:false}),'provided');
});
