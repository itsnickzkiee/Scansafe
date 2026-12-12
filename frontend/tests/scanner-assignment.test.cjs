const {test}=require('node:test');
const assert=require('node:assert/strict');
const ts=require('typescript'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
function load(name,backend,spaces=async()=>[],globals={}){
 const compiled=ts.transpileModule(fs.readFileSync(path.join(__dirname,'../src/services/'+name+'.ts'),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
 const module={exports:{}};
 vm.runInNewContext(compiled,{...globals,module,exports:module.exports,require:n=>{assert.equal(n,'./supabase');return {backend:()=>backend,readSpaces:spaces}}});
 return module.exports;
}
function scanMock(reply){const calls=[];return {calls,s:load('scanner',{rpc:async(n,a)=>{calls.push([n,a]);return reply(n,a)}})}}
test('scanner sends trimmed CODE128 value to existing lifecycle RPC once',async()=>{const {s,calls}=scanMock(()=>({data:{valid:true,scan_state:'checked_in'},error:null}));assert.equal(s.scanTitle(await s.scanCode('  TEST-12 ')),'Checked in');assert.equal(calls.length,1);assert.equal(calls[0][0],'scan_and_assign_evacuee');assert.equal(calls[0][1].p_barcode_value,'TEST-12')});
test('empty scan never calls server',async()=>{const {s,calls}=scanMock(()=>{throw Error('unexpected')});await assert.rejects(s.scanCode(' '),/Enter or scan/);assert.equal(calls.length,0)});
test('verification without explicit check-in does not claim arrival',()=>{const {s}=scanMock(()=>{});assert.match(s.scanTitle({valid:true,assignment_state:'assigned'}),/review assignment/);assert.equal(s.scanTitle({valid:true,scan_state:'already_checked_in'}),'Already checked in')});
test('invalid barcode remains invalid',async()=>{const {s}=scanMock(()=>({data:{valid:false,result:'invalid'},error:null}));assert.equal(s.scanTitle(await s.scanCode('x')),'Barcode not verified')});
test('no fallback mutation on RPC failure',async()=>{const {s,calls}=scanMock(()=>({error:{message:'Missing RPC'}}));await assert.rejects(s.scanCode('TEST'),/could not be confirmed/);assert.equal(calls.length,1)});
test('cooldown cannot trigger readmission',async()=>{const {s,calls}=scanMock(()=>{});await assert.rejects(s.readmission('TEST',{valid:true,scan_state:'recently_released'}),/eligibility/);assert.equal(calls.length,0)});
test('eligible readmission uses existing confirmation RPC',async()=>{const {s,calls}=scanMock(()=>({data:{valid:true,scan_state:'checked_in',readmission_confirmed:true},error:null}));await s.readmission('TEST',{valid:true,scan_state:'ready_for_readmission'});assert.equal(calls[0][0],'confirm_scansafe_readmission')});
test('history uses server records',async()=>{const {s,calls}=scanMock(()=>({data:[],error:null}));assert.equal((await s.readScanHistory()).length,0);assert.equal(calls[0][1].p_limit,10)});
function assignmentMock({eligible=true,rec=true,requires=false,active=[],spaces=[{space_id:1,space_code:'A1',capacity:8,current_occupancy:1,status:'available',is_primary:true}],assignedResult={assigned:true,group_id:7,assignment_id:4}}={}){
 const calls=[];const rows=[{group_id:7,full_name:'Fixture',group_size:2,approval_status:'approved',current_status:'registered',barcodes:[{status:eligible?'active':'revoked'}]}];
 const sb={from:table=>{const q={select:()=>q,order:()=>q,range:()=>q,eq:()=>q,limit:()=>q,then:(resolve)=>Promise.resolve({data:table==='evacuees'?rows:active,error:null}).then(resolve)};return q},rpc:async(n,a)=>{if(n==='get_scansafe_allocation_eligible_groups')return {data:eligible&&!active.length?rows:[],error:null};calls.push([n,a]);if(n==='gbeaa_recommend_space')return {data:{recommended:rec,group_id:7,group_size:2,requires_accessibility:requires,space_id:1,space_code:'A1',reason:'Fixture'},error:null};if(n==='release_scansafe_group')return {data:{released:true,group_id:7},error:null};return {data:assignedResult,error:null}}};
 return {calls,s:load('assignment',sb,async()=>spaces),review:{space:spaces[0],recommendation:{recommended:rec,group_id:7,group_size:2,space_id:1,space_code:'A1',requires_accessibility:requires},reason:'Fixture reviewed override',confirmed:true}}
}
test('GBEAA allocation stays server-side',async()=>{const {s,calls}=assignmentMock();await s.assign(7,'auto');assert.equal(calls[0][0],'gbeaa_recommend_space');assert.equal(calls[1][0],'assign_group_gbeaa')});
test('revoked barcode prevents allocation',async()=>{const {s,calls}=assignmentMock({eligible:false});await assert.rejects(s.assign(7,'auto'),/no longer eligible/);assert.equal(calls.length,0)});
test('insufficient capacity blocks manual mutation',async()=>{const {s,calls,review}=assignmentMock({spaces:[{space_id:1,space_code:'A1',capacity:1,current_occupancy:1,status:'available',is_primary:true}]});await assert.rejects(s.assign(7,'manual',review),/lacks capacity/);assert.equal(calls.length,1)});
test('accessibility override is blocked',async()=>{const {s,calls,review}=assignmentMock({requires:true,spaces:[{space_id:2,space_code:'A2',capacity:9,current_occupancy:0,status:'available',is_primary:true}]});await assert.rejects(s.assign(7,'manual',review),/accessibility/);assert.equal(calls.length,1)});
test('manual assignment invokes reviewed RPC with exact destination, recommendation, capacity and reason',async()=>{const {s,calls,review}=assignmentMock({assignedResult:{assigned:true,group_id:7,assignment_id:4,space_id:1,recommended_space_id:1,override_flag:true}});await s.assign(7,'manual',review);assert.equal(calls[1][0],'assign_scansafe_reviewed_manual');assert.equal(calls[1][1].p_space,1);assert.equal(calls[1][1].p_expected_recommendation,1);assert.equal(calls[1][1].p_expected_capacity,8);assert.equal(calls[1][1].p_expected_reserved,1);assert.equal(calls[1][1].p_reason,'Fixture reviewed override')});
test('wrong assignment response fails closed',async()=>{const {s}=assignmentMock({assignedResult:{assigned:true,group_id:8,assignment_id:4}});await assert.rejects(s.assign(7,'auto'),/not completed/)});


test('unconfirmed readmission fails closed',async()=>{const {s}=scanMock(()=>({data:{valid:true,scan_state:'verified'},error:null}));await assert.rejects(s.readmission('TEST',{valid:true,scan_state:'ready_for_readmission'}),/could not be confirmed/)});
test('readmission response cannot confirm wrong group',async()=>{const {s}=scanMock(()=>({data:{valid:true,group_id:9,readmission_confirmed:true},error:null}));await assert.rejects(s.readmission('TEST',{valid:true,group_id:7,scan_state:'ready_for_readmission'}),/could not be confirmed/)});
test('scanner visual states distinguish verification and actual arrival',()=>{const {s}=scanMock(()=>{});assert.equal(s.scanTone({valid:true,scan_state:'verified'}),'neutral');assert.equal(s.scanTone({valid:true,scan_state:'already_checked_in'}),'warning');assert.equal(s.scanTone({valid:true,scan_state:'checked_in'}),'success');assert.equal(s.scanTone({valid:false}),'error')});

test('manual override requires explicit confirmation and nonempty reason',async()=>{const {s,calls,review}=assignmentMock();await assert.rejects(s.assign(7,'manual',{...review,confirmed:false}),/review and reason/);await assert.rejects(s.assign(7,'manual',{...review,reason:' '}),/review and reason/);assert.equal(calls.filter(c=>c[0]==='assign_scansafe_reviewed_manual').length,0)});
test('stale reviewed recommendation cannot mutate',async()=>{const {s,calls,review}=assignmentMock();await assert.rejects(s.assign(7,'manual',{...review,recommendation:{...review.recommendation,space_id:99}}),/Recommendation changed/);assert.equal(calls.length,1)});
test('manual response must explicitly confirm override flag and exact destination',async()=>{const {s,review}=assignmentMock({assignedResult:{assigned:true,group_id:7,assignment_id:4,space_id:1,recommended_space_id:1,override_flag:false}});await assert.rejects(s.assign(7,'manual',review),/not completed/)});
test('eligible directory excludes already assigned and revoked barcode groups',async()=>{assert.equal((await assignmentMock({active:[{group_id:7}]}).s.eligibleGroups()).length,0);assert.equal((await assignmentMock({eligible:false}).s.eligibleGroups()).length,0);assert.equal((await assignmentMock().s.eligibleGroups()).length,1)});

/* Phase 10D.2: client-side failure paths; no live database writes. */
test('fragmented capacity without a whole-household recommendation never invokes assignment',async()=>{
 const spaces=[{space_id:1,space_code:'A1',capacity:3,current_occupancy:2,status:'available',is_primary:true},{space_id:2,space_code:'A2',capacity:4,current_occupancy:3,status:'available',is_primary:true}];
 for(const mode of ['auto','manual']){
  const {s,calls,review}=assignmentMock({rec:false,spaces});
  await assert.rejects(s.assign(7,mode,review),/Fixture/);
  assert.deepEqual(calls.map(c=>c[0]),['gbeaa_recommend_space']);
 }
});
test('stale server reservation rejection stops assignment without retry or fallback',async()=>{
 const calls=[];
 const sb={rpc:async(n,a)=>{calls.push(n);if(n==='get_scansafe_allocation_eligible_groups')return {data:[{group_id:7,group_size:2,full_name:'Fixture',approval_status:'approved',current_status:'registered'}],error:null};if(n==='gbeaa_recommend_space')return {data:{recommended:true,group_id:7,group_size:2,space_id:1,requires_accessibility:false},error:null};return {data:null,error:{code:'40001',message:'Destination changed; review again'}}}};
 const s=load('assignment',sb);
 const review={space:{space_id:1,capacity:8,current_occupancy:1,status:'available',is_primary:true},recommendation:{recommended:true,group_id:7,group_size:2,space_id:1,requires_accessibility:false},reason:'Fixture',confirmed:true};
 await assert.rejects(s.assign(7,'manual',review),/Refresh occupancy.*Destination changed/);
 assert.deepEqual(calls,['get_scansafe_allocation_eligible_groups','gbeaa_recommend_space','assign_scansafe_reviewed_manual']);
});
test('reviewed manual receipt with incorrect destination or recommendation is rejected',async()=>{
 for(const result of [{space_id:2,recommended_space_id:1},{space_id:1,recommended_space_id:2}]){
  const {s,calls,review}=assignmentMock({assignedResult:{assigned:true,group_id:7,assignment_id:4,override_flag:true,...result}});
  await assert.rejects(s.assign(7,'manual',review),/not completed/);
  assert.equal(calls.filter(c=>c[0]==='assign_scansafe_reviewed_manual').length,1);
 }
});
test('duplicate eligible household rows fail closed before recommendation or mutation',async()=>{
 const calls=[],row={group_id:7,group_size:2,full_name:'Fixture',approval_status:'approved',current_status:'registered'};
 const s=load('assignment',{rpc:async(n)=>{calls.push(n);return {data:[row,row],error:null}}});
 await assert.rejects(s.assign(7,'auto'),/Unable to confirm eligible groups/);
 assert.deepEqual(calls,['get_scansafe_allocation_eligible_groups']);
});

const releasePacket={viewer_id:'staff-fixture',group_id:7,assignment_id:4,operation_id:2,space_id:1,space_code:'A1',space_name:'Room A',reserved_slots:2};
function releaseMock({packet=releasePacket,result={...releasePacket,released:true},error=null,uid='staff-fixture'}={}){
 const calls=[];const sb={auth:{getSession:async()=>({data:{session:{user:{id:uid}}},error:null})},rpc:async(n,a)=>{calls.push([n,a]);return n==='get_scansafe_release_review'?{data:packet,error:null}:{data:result,error}}};return {s:load('assignment',sb),calls};
}
test('release review requires a current assignment and nonempty reason',async()=>{const {s,calls}=releaseMock({packet:null});await assert.rejects(s.readReleaseReview(7),/active assignment/);await assert.rejects(s.releaseGroup(releasePacket,' '),/reason/);assert.equal(calls.length,1)});
test('release carries exact reviewed assignment and operation IDs',async()=>{const {s,calls}=releaseMock();const review=await s.readReleaseReview(7);await s.releaseGroup(review,' Confirmed departure ');assert.equal(calls.length,2);assert.equal(calls[1][0],'release_scansafe_reviewed');assert.equal(calls[1][1].p_expected_assignment,4);assert.equal(calls[1][1].p_expected_operation,2);assert.equal(calls[1][1].p_reason,'Confirmed departure')});
test('stale release review rejects without fallback or automatic refresh',async()=>{const {s,calls}=releaseMock({error:{code:'40001'}});await assert.rejects(s.releaseGroup(releasePacket,'Departure'),/Assignment changed/);assert.equal(calls.length,1);assert.equal(calls[0][0],'release_scansafe_reviewed')});
test('release response must match reviewed assignment and operation',async()=>{for(const wrong of [{assignment_id:99},{operation_id:99},{viewer_id:'other'}]){const {s}=releaseMock({result:{...releasePacket,released:true,...wrong}});await assert.rejects(s.releaseGroup(releasePacket,'Departure'),/could not be confirmed/)}});
test('changed account cannot submit another staff member review',async()=>{const {s,calls}=releaseMock({uid:'different'});await assert.rejects(s.releaseGroup(releasePacket,'Departure'),/Account changed/);assert.equal(calls.length,0)});

test('production recommendations require the explicit ILP advisory contract',async()=>{
 const calls=[];
 const s=load('assignment',{rpc:async(n)=>{calls.push(n);return {data:{algorithm:'ILP',recommendation_method:'exact_single_household_objective',solver_version:'14C.2',reservations_changed:false,recommended:true,group_id:7,group_size:2,requires_accessibility:false,space_id:1},error:null}}});
 assert.equal((await s.recommend(7,'production')).algorithm,'ILP');
 assert.deepEqual(calls,['ilp_recommend_space']);
});
test('production refuses legacy recommendation and automatic legacy writer',async()=>{
 const calls=[];
 const s=load('assignment',{rpc:async(n)=>{calls.push(n);return {data:{algorithm:'GBEAA',recommended:true,group_id:7,group_size:2,requires_accessibility:false,space_id:1},error:null}}});
 await assert.rejects(s.recommend(7,'production'),/ILP recommendation could not be confirmed/);
 await assert.rejects(s.assign(7,'auto',undefined,'production'),/reviewed ILP reservation required/);
 assert.deepEqual(calls,['ilp_recommend_space']);
});
test('production reviewed manual assignment uses exact ILP recommendation and existing guarded override',async()=>{
 const calls=[];
 const rec={algorithm:'ILP',recommendation_method:'exact_single_household_objective',solver_version:'14C.2',reservations_changed:false,recommended:true,group_id:7,group_size:2,requires_accessibility:false,space_id:1};
 const s=load('assignment',{rpc:async(n)=>{calls.push(n);if(n==='get_scansafe_allocation_eligible_groups')return {data:[{group_id:7,group_size:2,full_name:'Fixture',approval_status:'approved',current_status:'registered'}],error:null};if(n==='ilp_recommend_space')return {data:rec,error:null};return {data:{assigned:true,group_id:7,assignment_id:4,space_id:1,recommended_space_id:1,override_flag:true},error:null}}});
 await s.assign(7,'manual',{space:{space_id:1,capacity:8,current_occupancy:1,status:'available',is_primary:true},recommendation:rec,reason:'Fixture review',confirmed:true},'production');
 assert.deepEqual(calls,['get_scansafe_allocation_eligible_groups','ilp_recommend_space','assign_scansafe_reviewed_manual']);
});
function reservationMock({wrongReceipt={},changed=false}={}){
 const calls=[],requests=[];
 const rec={algorithm:'ILP',recommendation_method:'exact_single_household_objective',solver_version:'14C.2',reservations_changed:false,recommended:true,group_id:7,group_size:2,operation_id:2,requires_accessibility:false,space_id:1};
 const receipt={ok:true,code:'RESERVATION_CONFIRMED',algorithm:'ILP',purpose:'reservation_only',assigned:true,group_id:7,operation_id:2,space_id:1,reserved_capacity:2,recorded_count:0,assignment_id:4,...wrongReceipt};
 const globals={location:{origin:'https://scansafe-evacuation-system.vercel.app'},AbortController,setTimeout,clearTimeout,fetch:async(url,opts)=>{requests.push([url,JSON.parse(opts.body)]);return {status:200,url,redirected:false,headers:{get:()=> 'application/json'},text:async()=>JSON.stringify(receipt)}}};
 const sb={auth:{getSession:async()=>({data:{session:{user:{id:'fixture'},access_token:'fixture.token'}},error:null})},rpc:async(n,a)=>{calls.push(n);if(n==='get_scansafe_allocation_eligible_groups')return {data:[{group_id:7,group_size:2,full_name:'Fixture',approval_status:'approved',current_status:'registered'}],error:null};if(n==='ilp_recommend_space')return {data:{...rec,space_id:changed?2:1},error:null};if(n==='get_scansafe_release_review')return {data:{viewer_id:'fixture',group_id:7,operation_id:2,space_id:1,space_name:'Room',space_code:'A1',reserved_slots:2,assignment_id:4},error:null};throw Error('unexpected legacy writer')}};
 return {s:load('assignment',sb,async()=>[],globals),rec,calls,requests};
}
test('production automatic reservation posts only reviewed IDs, confirms zero attendance and refreshes',async()=>{
 const {s,rec,calls,requests}=reservationMock();const d=await s.assign(7,'auto',undefined,'production',rec);assert.equal(d.recorded_count,0);
 assert.deepEqual(requests,[['https://scansafe-evacuation-system.vercel.app/v1/ilp/reservation',{groupId:7,operationId:2,spaceId:1,groupSize:2}]]);
 assert.deepEqual(calls,['get_scansafe_allocation_eligible_groups','ilp_recommend_space','get_scansafe_release_review']);
});
test('changed recommendation refuses reservation request',async()=>{
 const {s,rec,requests}=reservationMock({changed:true});await assert.rejects(s.assign(7,'auto',undefined,'production',rec),/Recommendation changed/);assert.equal(requests.length,0);
});
test('reservation receipt with attendance or wrong destination rejected without fallback',async()=>{
 for(const wrongReceipt of [{recorded_count:1},{space_id:9},{operation_id:3}]){
  const {s,rec,requests,calls}=reservationMock({wrongReceipt});await assert.rejects(s.assign(7,'auto',undefined,'production',rec),/No automatic fallback/);assert.equal(requests.length,1);assert.deepEqual(calls,['get_scansafe_allocation_eligible_groups','ilp_recommend_space']);
 }
});