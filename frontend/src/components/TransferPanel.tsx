import {confirmAction} from '../services/actionDialog';
﻿import {useState,useRef} from 'react';
import {readTransfer,transferGroup,type TransferPreview} from '../services/transfer';
import type {RecordRow} from '../services/registrations';
export function TransferPanel({row,onChanged}:{row:RecordRow;onChanged:()=>void}){
 const [preview,P]=useState<TransferPreview|null>(null),[dest,D]=useState(''),[checked,C]=useState(false),[busy,B]=useState(false),[error,E]=useState(''),[reason,R]=useState('');const lock=useRef(false);
 const group=row.group_id;
 if(!group||row.approval_status!=='approved'||row.current_status==='released'||!(row.assigned_space_code||row.assigned_space_name))return null;
 async function load(){if(!group||lock.current)return;lock.current=true;B(true);E('');P(null);D('');C(false);R('');try{P(await readTransfer(group))}catch(e){E(e instanceof Error?e.message:'Transfer options unavailable.')}finally{B(false);lock.current=false}}
 async function submit(){if(!group||!preview||!dest||!checked||!reason.trim()||lock.current||!(await confirmAction('Transfer this entire group to the selected space? This changes the active assignment.')))return;lock.current=true;B(true);E('');try{await transferGroup(group,preview.assignmentId,Number(dest),reason);onChanged()}catch(e){E(e instanceof Error?e.message:'Transfer unconfirmed.');P(null)}finally{B(false);lock.current=false}}
 return <section className="mt-4"><h3>Transfer group</h3><button disabled={busy} onClick={()=>void load()}>Review transfer options</button>{preview&&<><p>Current: {preview.source.space_name} / {preview.size} reserved slots</p>{preview.requiresAccessibility&&<p>Only verified accessible destinations are offered.</p>}<label>Destination<select disabled={busy} value={dest} onChange={e=>{D(e.target.value);C(false)}}><option value="">Select space</option>{preview.destinations.map(s=><option key={s.space_id} value={s.space_id}>{s.space_name} ({s.capacity-s.current_occupancy} remaining)</option>)}</select></label>{!preview.destinations.length&&<p>No eligible destination available.</p>}<label>Transfer reason<textarea value={reason} required maxLength={500} disabled={busy} onChange={e=>{R(e.target.value);C(false)}}/></label><p className="muted">Move the full household reservation within this shelter. Existing arrival and departure records are preserved.</p><label className="check"><input type="checkbox" checked={checked} disabled={busy} onChange={e=>C(e.target.checked)}/>I confirmed this space meets the group's needs.</label><button disabled={busy||!dest||!checked||!reason.trim()} onClick={()=>void submit()}>Confirm transfer</button></>}{error&&<p role="alert">{error}</p>}</section>
}


