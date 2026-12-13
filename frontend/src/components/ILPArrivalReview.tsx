import {confirmAction} from '../services/actionDialog';
import {useRef,useState} from 'react';
import {AlertCircle,CheckCircle2,MapPin,ScanBarcode,ShieldCheck,Users,RefreshCw} from 'lucide-react';
import type {HouseholdLookup} from '../services/householdAttendance';
import {makeILPRequest,submitILPArrival,type ILPTransport,type ILPOutcome} from '../services/ilpArrival';
import './ilpArrivalReview.css';

type Props={barcode:string;initial:HouseholdLookup;transport:ILPTransport;lookup:(barcode:string)=>Promise<HouseholdLookup>;layout:'admin'|'staff'};
export function ILPArrivalReview({barcode,initial,transport,lookup,layout}:Props){
 const [packet,P]=useState(initial),[selected,S]=useState<string[]>([]),[busy,B]=useState(false),[outcome,O]=useState<ILPOutcome|null>(null);
 const lock=useRef(false);
 const present=packet.members?.filter(m=>m.arrived_at&&!m.departed_at).length??0;
 const reserved=packet.reserved_capacity??0;
 let eligible=false;
 try{makeILPRequest(barcode,packet,selected);eligible=true}catch{/* invalid selection cannot submit */}
 async function confirm(){
  if(lock.current||outcome||!eligible||!(await confirmAction('Confirm only the '+selected.length+' physically present member(s)? The full household size will be reserved if a suitable space is found.')))return;
  lock.current=true;B(true);
  try{const result=await submitILPArrival(barcode,packet,selected,transport,lookup);O(result);S([]);if(result.kind==='confirmed')P(result.packet)}
  finally{lock.current=false;B(false)}
 }
 async function refresh(){
  if(lock.current)return;lock.current=true;B(true);S([]);
  try{const fresh=await lookup(barcode);if(fresh.viewer_id!==initial.viewer_id||fresh.group_id!==initial.group_id||fresh.operation_id!==initial.operation_id||fresh.evacuee_id!==initial.evacuee_id||!fresh.valid||fresh.mode!=='members')throw Error();P(fresh);O(null)}
  catch{O({kind:'refresh',message:'Unable to refresh verified household. No new submission allowed.'})}
  finally{lock.current=false;B(false)}
 }
 return <section className={'ilp-review ilp-'+layout} aria-label={layout==='admin'?'Admin ILP arrival review':'Staff scanner ILP arrival review'}>
  <header className="ilp-head"><div className="ilp-head-icon"><ScanBarcode size={24}/></div><div><small>{layout==='admin'?'ADMIN SCANNER':'STAFF SCANNER'}</small><h2>ILP accommodation review</h2></div><span className="ilp-tag">Local preview</span></header>
  <div className="ilp-grid"><div className="ilp-panel"><div className="ilp-title"><Users size={20}/><div><h3>{packet.full_name}</h3><p>Verified fixture household</p></div></div>
   <div className="ilp-counts"><div><small>Registered</small><strong>{packet.group_size}</strong></div><div><small>Selected</small><strong>{selected.length}</strong></div><div><small>Present</small><strong>{present}</strong></div></div>
   <p>Select only members physically present. Selection alone does not record attendance.</p>
   <div className="ilp-members">{packet.members?.map(m=><label key={m.person_id}><input type="checkbox" checked={selected.includes(m.person_id)||!!m.arrived_at&&!m.departed_at} disabled={busy||!!outcome||reserved!==0||!!m.arrived_at} onChange={e=>S(old=>e.target.checked?[...old,m.person_id]:old.filter(id=>id!==m.person_id))}/><span><strong>{m.full_name}</strong><small>{m.relationship}</small></span><small>{m.departed_at?'Departed':m.arrived_at?'Present':selected.includes(m.person_id)?'Selected':'Not arrived'}</small></label>)}</div>
  </div><div className="ilp-panel ilp-result"><div className="ilp-title"><MapPin size={20}/><div><h3>{reserved?packet.space_name:'Accommodation pending'}</h3><p>{reserved?'Existing verified reservation':'No space assigned yet'}</p></div></div>
   <div className="ilp-counts"><div><small>Full household demand</small><strong>{packet.group_size}</strong></div><div><small>Reserved</small><strong>{reserved}</strong></div><div><small>Awaiting arrival</small><strong>{packet.members?.filter(m=>!m.arrived_at).length??0}</strong></div></div>
   <div className="ilp-note"><ShieldCheck size={20}/><p>ILP evaluates capacity and accessibility after staff confirmation. A verified result reserves the full household while recording only selected arrivals.</p></div>
   {busy&&<p role="status" className="ilp-status">Processing reviewed request / refreshing verified record...</p>}
   {outcome&&<div role={outcome.kind==='confirmed'?'status':'alert'} className={'ilp-status '+outcome.kind}>{outcome.kind==='confirmed'?<CheckCircle2 size={20}/>:<AlertCircle size={20}/>}<span>{outcome.message}</span></div>}
   {reserved>0&&<p>Later arrivals use the existing reservation workflow, not a new ILP allocation.</p>}
   <button className="ilp-primary" disabled={!eligible||busy||!!outcome} onClick={()=>void confirm()}>{busy?'Processing...':'Confirm '+selected.length+' arrival(s) & allocate'}</button>
   <button className="ilp-secondary" disabled={busy} onClick={()=>void refresh()}><RefreshCw size={16}/> Refresh household</button>
   <p className="ilp-fine">No automatic retry or legacy algorithm fallback in this preview.</p>
  </div></div>
 </section>
}