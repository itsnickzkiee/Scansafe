import {useState} from 'react';
import {createRoot} from 'react-dom/client';
import {ILPArrivalReview} from './components/ILPArrivalReview';
import type {HouseholdLookup} from './services/householdAttendance';
import type {ILPTransport} from './services/ilpArrival';

type Scenario='success'|'no-space'|'stale'|'timeout'|'busy'|'uncertain';
function fixture():HouseholdLookup{return {valid:true,viewer_id:'fixture-only',mode:'members',message:'Fixture only',evacuee_id:1,group_id:1,group_size:5,operation_id:1,full_name:'Synthetic Household',review_token:'a'.repeat(32),reserved_capacity:0,space_name:null,members:Array.from({length:5},(_,i)=>({person_id:'00000000-0000-4000-8000-00000000000'+(i+1),full_name:'Fixture Member '+(i+1),relationship:i===0?'Representative':'Member',arrived_at:null}))}}
function Demo({layout,scenario}:{layout:'admin'|'staff';scenario:Scenario}){
 const [model]=useState(()=>({packet:fixture()}));
 const [initial]=useState(()=>structuredClone(model.packet));
 const transport:ILPTransport=async req=>{
  await new Promise(resolve=>setTimeout(resolve,650));
  if(scenario==='no-space')return {status:409,body:{ok:false,code:'NO_WHOLE_SPACE',rescanRequired:false}};
  if(scenario==='stale')return {status:409,body:{ok:false,code:'STALE_REVIEW',rescanRequired:true}};
  if(scenario==='timeout')return {status:503,body:{ok:false,code:'OPTIMIZATION_UNAVAILABLE',rescanRequired:false}};
  if(scenario==='busy')return {status:503,body:{ok:false,code:'BUSY',rescanRequired:false}};
  if(req.reviewToken!==model.packet.review_token)return {status:409,body:{ok:false,code:'STALE_REVIEW',rescanRequired:true}};
  model.packet={...model.packet,reserved_capacity:5,space_name:'Fixture Hallway A1',review_token:'b'.repeat(32),members:model.packet.members?.map(m=>req.personIds.includes(m.person_id)?{...m,arrived_at:'2026-01-01T00:00:00Z'}:m)};
  if(scenario==='uncertain')throw Error('Fixture connection interrupted after commit');
  return {status:200,body:{ok:true,code:'ARRIVAL_CONFIRMED',algorithm:'ILP',groupId:'1',spaceId:'1',reservedSlots:5,recordedCount:req.personIds.length,rescanRequired:true}};
 };
 return <ILPArrivalReview layout={layout} barcode="FIXTURE-001" initial={initial} transport={transport} lookup={async()=>structuredClone(model.packet)}/>;
}
function Preview(){
 const [layout,L]=useState<'admin'|'staff'>('admin'),[scenario,S]=useState<Scenario>('success'),[epoch,E]=useState(0);
 return <main className="ilp-preview-page"><div className="ilp-preview-shell"><h1>ScanSafe | ILP interface preview</h1><p className="ilp-preview-warning"><strong>Simulation only.</strong> Fictional records and mock service responses. No live Supabase connection, actual solver execution, or database writes.</p><div className="ilp-preview-controls"><label>Interface<select value={layout} onChange={e=>L(e.target.value as 'admin'|'staff')}><option value="admin">Admin scanner</option><option value="staff">Staff scanner</option></select></label><label>Service scenario<select value={scenario} onChange={e=>S(e.target.value as Scenario)}><option value="success">Successful allocation</option><option value="no-space">No suitable space</option><option value="stale">Stale review</option><option value="timeout">Solver timeout</option><option value="busy">Service busy</option><option value="uncertain">Connection lost after commit</option></select></label><button onClick={()=>E(x=>x+1)}>Reset simulation</button></div><Demo key={layout+scenario+epoch} layout={layout} scenario={scenario}/></div></main>
}
if(import.meta.env.DEV&&['localhost','127.0.0.1','[::1]'].includes(location.hostname))createRoot(document.getElementById('root')!).render(<Preview/>);
else document.getElementById('root')!.textContent='Local development preview only.';