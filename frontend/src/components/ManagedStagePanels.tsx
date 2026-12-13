import {confirmAction} from '../services/actionDialog';
import {useState,useRef} from 'react';
import {Card,Table} from './UI';
import {managedStageEnabled,reunifyManaged,releaseManaged} from '../services/managedStageActions';
import {lookupManagedBarcode,recordManagedAttendance,readManagedReport,readMyManagedReservation,type ManagedPacket,type ManagedMember} from '../services/managedReservationStage';
import {readReservationSnapshot,type ReservationSpace} from '../services/reservations';
type Action='arrival'|'departure'|'reentry';
const msg=(e:unknown)=>e instanceof Error?e.message:'Action not confirmed.';
const display=(m:ManagedMember)=>m.full_name||'Verified member '+m.person_id.slice(-8);
const eligible=(m:ManagedMember,a:Action)=>a==='departure'?m.present:!m.present&&m.arrived_before===(a==='reentry');
const banner=<p className="notice">Local staging only. Use fictional records. Not connected to production; no operational authorization or external notifications.</p>;
export function ManagedStageScanner(){
 const [code,C]=useState(''),[review,R]=useState<ManagedPacket|null>(null),[selection,S]=useState<string[]>([]),[action,A]=useState<Action>('arrival'),[reason,N]=useState(''),[spaces,Spaces]=useState<ReservationSpace[]>([]),[target,T]=useState(''),[confirm,K]=useState(false),[busy,B]=useState(false),[error,E]=useState(''),[status,M]=useState('');const lock=useRef(false);
 function reset(){R(null);S([]);Spaces([]);T('');K(false);N('');M('')}
 async function perform(fn:()=>Promise<void>){if(lock.current||!managedStageEnabled())return;lock.current=true;B(true);E('');M('');try{await fn()}catch(e){reset();E(msg(e))}finally{lock.current=false;B(false)}}
 async function load(){reset();R(await lookupManagedBarcode(code))}
 const destination=spaces.find(s=>String(s.space_id)===target);
 if(!managedStageEnabled())return null;
 return <Card title="Managed household lifecycle — staging">{banner}<label>Representative barcode<input value={code} disabled={busy} onChange={e=>{C(e.target.value);reset();E('')}}/></label><button disabled={busy||!code.trim()} onClick={()=>void perform(load)}>Review managed household</button>
 {review&&<><p>Household #{review.group_id} · {review.status} · {review.reserved_slots} reserved · revision {review.revision}</p><label>Attendance action<select value={action} disabled={busy} onChange={e=>{A(e.target.value as Action);S([]);K(false)}}><option value="arrival">Initial arrival</option><option value="departure">Departure</option><option value="reentry">Re-entry</option></select></label>
 {review.members.map(m=><label className="check" key={m.person_id}><input type="checkbox" disabled={busy||!eligible(m,action)} checked={selection.includes(m.person_id)} onChange={e=>{S(old=>e.target.checked?[...old,m.person_id]:old.filter(x=>x!==m.person_id));K(false)}}/>{display(m)} — {m.space_name} ({m.present?'Present':m.arrived_before?'Departed':'Not yet arrived'})</label>)}
 <label>Reason (required for departure, reunion and release)<textarea disabled={busy} maxLength={500} value={reason} onChange={e=>{N(e.target.value);K(false)}}/></label>
 <label className="check"><input type="checkbox" disabled={busy} checked={confirm} onChange={e=>K(e.target.checked)}/>I reviewed the selected action and actual member status.</label>
 <button disabled={busy||!confirm||!selection.length||(action==='departure'&&!reason.trim())} onClick={()=>void perform(async()=>{R(await recordManagedAttendance(code,review,selection,action,reason));S([]);K(false);N('');Spaces([]);T('');M('Selected attendance confirmed.')})}>Confirm selected attendance</button>
 {review.status==='split'&&<><button disabled={busy} onClick={()=>void perform(async()=>{const d=await readReservationSnapshot();if(!d.consistent||d.operation_id!==review.operation_id)throw Error('Reservation ledger requires reconciliation.');Spaces(d.spaces.filter(s=>s.status!=='inactive'&&s.capacity-s.current_occupancy+review.members.filter(m=>m.space_id===s.space_id).length>=review.reserved_slots));T('');K(false)})}>Review reunion capacity</button>{spaces.length>0&&<label>Candidate destination<select value={target} disabled={busy} onChange={e=>{T(e.target.value);K(false)}}><option value="">Select reviewed destination</option>{spaces.map(s=><option key={s.space_id} value={s.space_id}>{s.space_name} ({s.current_occupancy}/{s.capacity} reserved)</option>)}</select></label>}<p className="muted">Capacity alone does not establish eligibility. Staff must review accessibility, shelter and household agreement; server rechecks suitability.</p><button disabled={busy||!destination||!confirm||!reason.trim()} onClick={()=>void perform(async()=>{if(!destination||!(await confirmAction('Confirm reviewed reunion in the local fixture?')))return;await reunifyManaged(review,destination,reason,confirm);reset();M('Reunion confirmed. Scan again to review current placement.')})}>Confirm reviewed reunion</button></>}
 <button className="danger" disabled={busy||review.members.some(m=>m.present)||!confirm||!reason.trim()} onClick={()=>void perform(async()=>{if(!(await confirmAction('Release the entire fictional household?')))return;await releaseManaged(review,reason);reset();M('Final release confirmed.')})}>Confirm final release</button></>}
 {error&&<p role="alert">{error}</p>}{status&&<p role="status">{status}</p>}</Card>
}
export function ManagedStageReport(){
 const [rows,R]=useState<Awaited<ReturnType<typeof readManagedReport>>|null>(null),[busy,B]=useState(false),[error,E]=useState('');const lock=useRef(false);
 if(!managedStageEnabled())return null;
 async function refresh(){if(lock.current||!managedStageEnabled())return;lock.current=true;B(true);R(null);E('');try{R(await readManagedReport())}catch(e){E(msg(e))}finally{lock.current=false;B(false)}}
 return <Card title="Managed reservation report — staging" action={<button disabled={busy} onClick={()=>void refresh()}>Load snapshot</button>}>{banner}<p>Managed confirmed presence excludes ordinary household attendance; this is not a total physical headcount.</p>{error?<p role="alert">{error}</p>:rows?<Table headers={['Space ID','All reserved slots','Managed present']} rows={rows.map(r=>[r.space_id,r.reserved_slots,r.managed_confirmed_present])}/>:<p>Load current staged data.</p>}</Card>
}
export function ManagedStageOwner(){
 const [review,R]=useState<ManagedPacket|null>(null),[loaded,L]=useState(false),[busy,B]=useState(false),[error,E]=useState('');const lock=useRef(false);
 if(!managedStageEnabled())return null;
 async function refresh(){if(lock.current||!managedStageEnabled())return;lock.current=true;B(true);R(null);E('');L(false);try{R(await readMyManagedReservation());L(true)}catch(e){E(msg(e))}finally{lock.current=false;B(false)}}
 return <Card title="My household placements — staging" action={<button disabled={busy} onClick={()=>void refresh()}>Load placements</button>}>{banner}{error?<p role="alert">{error}</p>:review?<><p>{review.status} · {review.reserved_slots} reserved slots. Reservation does not prove physical presence.</p><Table headers={['Verified member','Assigned space','Attendance']} rows={review.members.map(m=>[display(m),m.space_name,m.present?'Present':m.arrived_before?'Departed':'Not yet arrived'])}/></>:<p>{loaded?'No current managed reservation.':'Load your linked household.'}</p>}</Card>
}
