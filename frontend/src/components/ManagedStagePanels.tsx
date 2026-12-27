import {confirmAction} from '../services/actionDialog';
import {useState,useRef,useEffect} from 'react';
import './splitHousehold.css';
import {Card,Table} from './UI';
import {managedStageEnabled,reunifyManaged,releaseManaged} from '../services/managedStageActions';
import {lookupManagedBarcode,recordManagedAttendance,readManagedReport,readMyManagedReservation,type ManagedPacket,type ManagedMember} from '../services/managedReservationStage';
import {readReservationSnapshot,type ReservationSpace} from '../services/reservations';
type Action='arrival'|'departure'|'reentry';
const msg=(e:unknown)=>e instanceof Error?e.message:'Action not confirmed.';
const display=(m:ManagedMember)=>m.full_name||'Verified member '+m.person_id.slice(-8);
const eligible=(m:ManagedMember,a:Action)=>a==='departure'?m.present:!m.present&&m.arrived_before===(a==='reentry');
const actionText:Record<Action,string>={arrival:'Check in',departure:'Check out',reentry:'Re-entry'};
const statusText=(m:ManagedMember)=>m.present?'Checked in':m.arrived_before?'Checked out':'Not yet arrived';
/* With a barcode from a scanner the panel loads by itself and stays hidden unless the household is split.
   Without one it offers a manual barcode box. */
export function ManagedStageScanner({scanned}:{scanned?:string}){
 const [code,C]=useState(scanned??''),[review,R]=useState<ManagedPacket|null>(null),[selection,S]=useState<string[]>([]),[action,A]=useState<Action>('arrival'),[reason,N]=useState(''),[spaces,Spaces]=useState<ReservationSpace[]>([]),[target,T]=useState(''),[busy,B]=useState(false),[error,E]=useState(''),[status,M]=useState('');const lock=useRef(false);
 function reset(){R(null);S([]);Spaces([]);T('');N('');M('');A('arrival')}
 async function perform(fn:()=>Promise<void>){if(lock.current||!managedStageEnabled())return;lock.current=true;B(true);E('');M('');try{await fn()}catch(e){reset();E(msg(e))}finally{lock.current=false;B(false)}}
 useEffect(()=>{
  if(!scanned||!managedStageEnabled())return;
  let active=true;reset();C(scanned);E('');
  lookupManagedBarcode(scanned).then(d=>{if(active)R(d)}).catch(()=>{/* not a split household */});
  return()=>{active=false};
 },[scanned]);
 if(!managedStageEnabled()||(scanned&&!review&&!error&&!status))return null;
 const destination=spaces.find(s=>String(s.space_id)===target);
 const pick=(a:Action)=>{A(a);S([]);N('')};
 const anyPresent=!!review?.members.some(m=>m.present);
 return <Card title="Split household">
  {!scanned&&<div className="split-find"><label>Representative barcode<input value={code} disabled={busy} onChange={e=>{C(e.target.value);reset();E('')}}/></label><button type="button" disabled={busy||!code.trim()} onClick={()=>void perform(async()=>{reset();R(await lookupManagedBarcode(code))})}>Find household</button></div>}
  {review&&<div className="split-house">
   <p className="split-summary">{review.status==='split'?'Members are placed in different areas':'Household reunited in one area'} · {review.reserved_slots} slots reserved</p>
   <div className="split-actions" role="group" aria-label="Attendance action">{(['arrival','departure','reentry'] as const).map(a=><button key={a} type="button" aria-pressed={action===a} disabled={busy||!review.members.some(m=>eligible(m,a))} onClick={()=>pick(a)}>{actionText[a]}</button>)}</div>
   {review.members.map(m=><label className="split-member" key={m.person_id}><input type="checkbox" disabled={busy||!eligible(m,action)} checked={selection.includes(m.person_id)} onChange={e=>S(old=>e.target.checked?[...old,m.person_id]:old.filter(x=>x!==m.person_id))}/><span><strong>{display(m)}</strong><small>{m.space_name}</small></span><small className={m.present?'is-present':''}>{statusText(m)}</small></label>)}
   <label className="split-reason">Reason (needed for check out, reunion and release)<textarea disabled={busy} maxLength={500} value={reason} onChange={e=>N(e.target.value)}/></label>
   <button type="button" className="primary" disabled={busy||!selection.length||(action==='departure'&&!reason.trim())} onClick={()=>void perform(async()=>{if(!(await confirmAction('Confirm '+actionText[action].toLowerCase()+' of '+selection.length+' selected member(s)?',{title:actionText[action]+' members?',confirmLabel:actionText[action]})))return;const next=await recordManagedAttendance(code,review,selection,action,reason);R(next);S([]);N('');Spaces([]);T('');M(next.recorded_count+' member record(s) confirmed.')})}>{actionText[action]} selected ({selection.length})</button>
   <details className="split-manage"><summary>Reunite or release this household</summary>
    {review.status==='split'&&<><button type="button" disabled={busy} onClick={()=>void perform(async()=>{const d=await readReservationSnapshot();if(!d.consistent||d.operation_id!==review.operation_id)throw Error('Reservation records need reconciliation first.');const fit=d.spaces.filter(s=>s.status!=='inactive'&&s.capacity-s.current_occupancy+review.members.filter(m=>m.space_id===s.space_id).length>=review.reserved_slots);Spaces(fit);T('');if(!fit.length)M('No single space has room for the whole household yet.')})}>Find one space for everyone</button>
     {spaces.length>0&&<><label>Move everyone to<select value={target} disabled={busy} onChange={e=>T(e.target.value)}><option value="">Select a space</option>{spaces.map(s=><option key={s.space_id} value={s.space_id}>{s.space_name} ({s.current_occupancy}/{s.capacity} reserved)</option>)}</select></label><p className="muted">Check accessibility and the household's agreement. The server checks suitability again.</p><button type="button" disabled={busy||!destination||!reason.trim()} onClick={()=>void perform(async()=>{if(!destination||!(await confirmAction('Move the whole household to '+destination.space_name+'?',{title:'Reunite household?',confirmLabel:'Reunite'})))return;await reunifyManaged(review,destination,reason,true);reset();M('Household reunited. Scan again to see the new area.')})}>Reunite household</button></>}</>}
    <p className="muted">Release ends the reservation. Check out every present member first.</p>
    <button type="button" className="danger" disabled={busy||anyPresent||!reason.trim()} onClick={()=>void perform(async()=>{if(!(await confirmAction('Release the entire household and free all reserved slots?',{title:'Release household?',confirmLabel:'Release',tone:'danger'})))return;await releaseManaged(review,reason);reset();M('Household released.')})}>Release household</button>
   </details>
  </div>}
  {error&&<p role="alert">{error}</p>}{status&&<p role="status">{status}</p>}</Card>
}
export function ManagedStageReport(){
 const [rows,R]=useState<Awaited<ReturnType<typeof readManagedReport>>|null>(null),[busy,B]=useState(false),[error,E]=useState('');const lock=useRef(false);
 if(!managedStageEnabled())return null;
 async function refresh(){if(lock.current||!managedStageEnabled())return;lock.current=true;B(true);R(null);E('');try{R(await readManagedReport())}catch(e){E(msg(e))}finally{lock.current=false;B(false)}}
 return <Card title="Split household report" action={<button disabled={busy} onClick={()=>void refresh()}>Load snapshot</button>}><p>Presence here counts split households only; it is not a total headcount.</p>{error?<p role="alert">{error}</p>:rows?<Table headers={['Space ID','All reserved slots','Split members present']} rows={rows.map(r=>[r.space_id,r.reserved_slots,r.managed_confirmed_present])}/>:<p>Load the current records.</p>}</Card>
}
export function ManagedStageOwner(){
 const [review,R]=useState<ManagedPacket|null>(null),[loaded,L]=useState(false),[busy,B]=useState(false),[error,E]=useState('');const lock=useRef(false);
 if(!managedStageEnabled())return null;
 async function refresh(){if(lock.current||!managedStageEnabled())return;lock.current=true;B(true);R(null);E('');L(false);try{R(await readMyManagedReservation());L(true)}catch(e){E(msg(e))}finally{lock.current=false;B(false)}}
 return <Card title="My household placements" action={<button disabled={busy} onClick={()=>void refresh()}>Load placements</button>}>{error?<p role="alert">{error}</p>:review?<><p>{review.status} · {review.reserved_slots} reserved slots. Reservation does not prove physical presence.</p><Table headers={['Verified member','Assigned space','Attendance']} rows={review.members.map(m=>[display(m),m.space_name,m.present?'Present':m.arrived_before?'Departed':'Not yet arrived'])}/></>:<p>{loaded?'Your household is not split across areas.':'Load your linked household.'}</p>}</Card>
}
