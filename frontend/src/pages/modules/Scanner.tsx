import {confirmAction} from '../../services/actionDialog';

import './admin-refine.css';
import './scanner-monitor.css';
import {maskPending} from '../../services/pendingScans';
import {readQueue,bindQueue,appendQueue,finishQueue,discardQueue,type Queue,type QueueRow} from '../../services/pendingScanStorage';
import {readReservationSnapshot} from '../../services/reservations';
import {useOnlineHint} from '../../components/ConnectionNotice';
import {useRef,useState,useEffect} from 'react';
import {Link} from 'react-router-dom';
import {ScanBarcode,AlertCircle,Clock,ShieldCheck,RefreshCw,UserRound,MapPin,ArrowRight} from 'lucide-react';
import {loadPreferences,prepareScanSound} from '../../services/preferences';
import {Badge,Card,Table} from '../../components/UI';
import {MobileScannerPairing} from '../../components/MobileScannerPairing';
import {AttendanceBoardPanel} from '../../components/AttendanceBoardPanel';
import {readScanHistory} from '../../services/scanner';
import {useMapRead} from '../../hooks/useMapRead';
import {lookupHousehold,readmitVerifiedHousehold,type HouseholdLookup} from '../../services/householdAttendance';
import {scannerILPMode,recordScannerAttendance} from '../../services/ilpScanner';
import {usesILPReview,scannerCanRecord} from '../../services/ilpScannerRouting';
const networkAvailable=():boolean=>navigator.onLine!==false;
const date=(v?:string|null)=>v&&Number.isFinite(Date.parse(v))?new Date(v).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'}):'Not recorded';
function Fields({items}:{items:[string,unknown][]}){return <dl className="details">{items.map(([k,v])=><div className="contents" key={k}><dt>{k}</dt><dd>{v==null||v===''?'Not recorded':String(v)}</dd></div>)}</dl>}
export default function Scanner({owner}:{owner:string}){
 const [submitted,U]=useState(''),[error,E]=useState(''),[busy,B]=useState(false);
 const [packet,P]=useState<HouseholdLookup|null>(null),[selected,Sel]=useState<string[]>([]),[arrivalMessage,AM]=useState(''),[attendanceAction,AA]=useState<'arrival'|'departure'|'reentry'>('arrival'),[reason,Reason]=useState('');
 const lock=useRef(false),mounted=useRef(true);
 const reviewKey='scansafe-admin-review:'+owner;
 const history=useMapRead(readScanHistory,5000,true,'operations',true);
 const online=useOnlineHint(),[pending,SetPending]=useState<QueueRow[]>([]),[queueMsg,SetQueueMsg]=useState(''),[scopeMsg,SetScopeMsg]=useState('Checking active operation...'),[conflict,SetConflict]=useState(false);
 const pendingRef=useRef<QueueRow[]>([]),networkEpoch=useRef(0),scopeConflict=useRef(false),contextReady=useRef(false);
 function showQueue(q:Queue|null){pendingRef.current=q?.rows??[];SetPending(pendingRef.current)}
 function clearReview(){P(null);Sel([]);AM('');AA('arrival');Reason('')}
 async function refreshScope(epoch=networkEpoch.current){
  if(!networkAvailable())return null;
  try{
   const d=await readReservationSnapshot();
   if(!mounted.current||epoch!==networkEpoch.current||!networkAvailable())return null;
   if(d.viewer_id!==owner||!d.consistent||d.operation_id===null||d.active_operation_count!==1){scopeConflict.current=true;SetConflict(true);SetScopeMsg('No reconciled active operation. Pending capture disabled.');return null}
   const x=bindQueue(window.sessionStorage,owner,d.operation_id);showQueue(x.queue);scopeConflict.current=x.conflict;contextReady.current=!x.conflict;SetConflict(x.conflict);
   SetScopeMsg(x.conflict?'Operation changed. Discard old captures and recapture only if physically appropriate.':'Operation #'+d.operation_id+' confirmed for this session.');
   return x.conflict?null:d.operation_id;
  }catch{if(mounted.current&&epoch===networkEpoch.current){contextReady.current=false;SetScopeMsg('Server context unavailable. No queued verification until reconnected.')}return null}
 }
 useEffect(()=>{
  let alive=true;
  try{showQueue(readQueue(window.sessionStorage,owner));SetScopeMsg('Pending captures restored for this tab; reconnect to review.')}catch{SetScopeMsg('Session storage unavailable. Offline capture disabled.')}
  if(networkAvailable())void refreshScope();
  const invalidate=()=>{networkEpoch.current++;clearReview();E('Connection changed. Verify the barcode again before another transaction.');if(networkAvailable())void refreshScope();else SetScopeMsg('Offline: only unverified captures in the last confirmed operation are allowed.')};
  const timer=window.setInterval(()=>{if(!alive)return;try{showQueue(readQueue(window.sessionStorage,owner))}catch{contextReady.current=false;SetScopeMsg('Session storage unavailable.')}},30000);
  window.addEventListener('offline',invalidate);window.addEventListener('online',invalidate);
  return()=>{alive=false;networkEpoch.current++;window.clearInterval(timer);window.removeEventListener('offline',invalidate);window.removeEventListener('online',invalidate)}
 },[owner]);

 useEffect(()=>{mounted.current=true;return()=>{mounted.current=false}},[]);
 const [externalUpdated,SetExternalUpdated]=useState(false);
 const [captureSource,SetCaptureSource]=useState<'mobile'|'manual'|'restored'|null>(null);
 useEffect(()=>{
  if(!online||!submitted||!packet?.valid||packet.mode!=='members'||busy)return;
  let active=true,running=false;
  const tick=async()=>{if(!active||running||lock.current)return;running=true;try{
   const d=await lookupHousehold(submitted);
   if(!active||lock.current||d.viewer_id!==owner)return;
   const changed=d.review_token!==packet.review_token||d.reserved_capacity!==packet.reserved_capacity||d.space_name!==packet.space_name||JSON.stringify(d.members)!==JSON.stringify(packet.members)||d.mode!==packet.mode;
   if(changed){P(d);Sel([]);AA('arrival');Reason('');SetExternalUpdated(true);AM('Household updated from the shared database.');history.refresh()}
  }catch{/* retain last review; server validates every write */}finally{running=false}};
  const t=window.setInterval(()=>void tick(),5000);
  return()=>{active=false;window.clearInterval(t)}
 },[online,submitted,packet,busy,owner,history.refresh]);
 const presentCount=packet?.members?.filter(m=>!!m.arrived_at&&!m.departed_at).length??0;
 const awaitingCount=packet?.members?.filter(m=>!m.arrived_at).length??0;
 const departedCount=packet?.members?.filter(m=>!!m.departed_at).length??0;
 const eligibleCounts={arrival:awaitingCount,departure:presentCount,reentry:departedCount};
 const assigned=packet?.mode==='members'&&(packet.reserved_capacity??0)>0;
 const reviewStatus=assigned?'Accommodation assigned':'Awaiting staff confirmation';
 const ilpReview=usesILPReview(scannerILPMode,packet);
 const canRecord=online&&scannerCanRecord(scannerILPMode,packet,attendanceAction);
 async function scan(raw:string,source:'mobile'|'manual'|'restored'){
  const value=raw.trim();if(!value||lock.current)return;
 if(!networkAvailable()){clearReview();try{if(scopeConflict.current)throw Error('Operation changed. Review and discard old captures first.');const x=appendQueue(window.sessionStorage,owner,value);showQueue(x.queue);SetQueueMsg(x.duplicate?'Already awaiting verification.':'Unverified barcode captured for later review.');U('');E('')}catch(e){E(e instanceof Error?e.message:'Capture unavailable.')}return}

 const epoch=networkEpoch.current;

 lock.current=true;B(true);SetExternalUpdated(false);SetCaptureSource(source);P(null);Sel([]);AM('');AA('arrival');Reason('');E('');U(value);
 try{
  const queued=pendingRef.current.some(x=>x.code===value);
  let operation:number|null=null;
  if(queued){operation=await refreshScope(epoch);if(operation===null||!mounted.current||epoch!==networkEpoch.current||!networkAvailable())throw Error('Pending capture cannot be verified in the current operation. Review context first.')}
  const response=await lookupHousehold(value);
  if(mounted.current&&networkAvailable()&&epoch===networkEpoch.current){
   if(response.viewer_id!==owner)throw Error('Account changed. Scan again.');
   if(queued&&operation!==null){
    if(response.valid&&response.operation_id!==operation)throw Error('Operation changed during lookup. Capture remains pending.');
    showQueue(finishQueue(window.sessionStorage,owner,operation,value,!response.valid));
    SetQueueMsg(response.valid?'Lookup verified. Review current presence; no attendance recorded.':'Barcode not verified. Capture retained for review or discard.');
   }
   P(response);
   try{window.sessionStorage.setItem(reviewKey,value)}catch{/* review is not restored after refresh */}
  }
 }catch(e){if(mounted.current&&epoch===networkEpoch.current){if(pendingRef.current.some(x=>x.code===value)){try{const q=readQueue(window.sessionStorage,owner);if(q)showQueue(finishQueue(window.sessionStorage,owner,q.operation,value,true))}catch{/* original error retained */}}E(e instanceof Error?e.message:'Scan unavailable.')}}

 finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 // Reopen the household that was under review before a page refresh. Read-only lookup; nothing is recorded.
 useEffect(()=>{
  let saved:string|null=null;try{saved=window.sessionStorage.getItem(reviewKey)}catch{return}
  if(!saved)return;const code=saved;
  const t=window.setTimeout(()=>void scan(code,'restored'),0);
  return()=>window.clearTimeout(t);
 },[reviewKey]);
 async function readmitVerified(){
 if(scannerILPMode!=='production'||!networkAvailable()||lock.current||!packet||packet.readmission_ready!==true||error)return;
 if(!(await confirmAction('Confirm household readmission? A new admission begins, but no member is recorded present and no space is reserved until you confirm arrivals.')))return;
 const epoch=networkEpoch.current;lock.current=true;B(true);E('');AM('');
 try{const d=await readmitVerifiedHousehold(submitted,packet);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){P(d);Sel([]);AA('arrival');Reason('');AM('Household readmitted. Select members who are physically present.')}}catch(x){if(mounted.current){E(x instanceof Error?x.message:'Readmission not confirmed.');P(null)}}finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 async function recordArrivals(){
 if(!networkAvailable()||lock.current||!packet||packet.mode!=='members'||!selected.length||error||!canRecord)return;
 if(attendanceAction==='departure'&&!reason.trim())return;if(!(await confirmAction('Confirm '+attendanceAction+' of '+selected.length+' selected person(s)? Household reservation stays in place.')))return;
 const epoch=networkEpoch.current;lock.current=true;B(true);E('');AM('');
 const prefs=loadPreferences(owner);const beep=prepareScanSound(prefs.scanSound,prefs.scanTone);
 try{const d=await recordScannerAttendance(submitted,packet,selected,attendanceAction,reason);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){P(d);Sel([]);AM(d.recorded_count+' member '+attendanceAction+'(s) recorded.');Reason('');beep()}}catch(x){if(mounted.current){E(x instanceof Error?x.message:'Arrival not confirmed.');P(null);Sel([])}}finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 const logs=history.data??[];
 const flagged=logs.filter(x=>/invalid|reject|revok|suspicious|fail|denied|blocked|expired/i.test(x.scan_result));
 const reset=()=>{if(!lock.current){try{window.sessionStorage.removeItem(reviewKey)}catch{/* nothing stored */}U('');SetExternalUpdated(false);SetCaptureSource(null);P(null);Sel([]);AM('');AA('arrival');Reason('');E('')}};
 return <div className="scanner-workspace admin-scanner"><section className="admin-module-banner"><span className="admin-module-icon"><ScanBarcode size={27}/></span><div><small className="admin-module-kicker">IDENTITY & ATTENDANCE</small><h1>Barcode scanner</h1><p>Verify a representative barcode before recording actual arrivals, departures or re-entry.</p><div className="admin-module-context"><Badge value={online?'Network detected':'Offline'}/><small>Network detection does not confirm server availability.</small></div></div></section><div className="admin-scan-summary"><div><small>Scanner mode</small><strong>{online?'Live mobile monitoring':'Offline'}</strong></div><div><small>Recent recorded scans</small><strong>{history.error||!history.data?'—':logs.length}</strong></div><div><small>Flagged recent records</small><strong>{history.error||!history.data?'—':flagged.length}</strong></div></div><div className="dashboard-toolbar"><div><p className="muted">Pair a staff scanner to receive captures in order. Verify each household before confirming attendance.</p><small>CODE128 · {scannerILPMode==="blocked"?"Allocation connection unavailable":"ILP accommodation allocation"}</small></div><div className="dashboard-actions"><span className="map-live-label"><span className={history.error?'offline-dot':'live-dot'}/>Recorded history auto-refresh · 5s</span><Link className="button" to="/app/accommodation">Accommodation map <ArrowRight size={15}/></Link></div></div>
 <div className="scanner-workspace-grid"><div className="scanner-main"><MobileScannerPairing owner={owner} disabled={!online||busy||!!error||selected.length>0||!!(submitted&&!packet?.confirmed&&!externalUpdated)} onCode={v=>scan(v,'mobile')}/><details className="scanner-secondary-panel" open={pending.length>0||conflict}><summary>Offline pending scans ({pending.length}/20)</summary><Card title="Offline pending barcode review"><p className="muted">Previously captured offline barcodes remain reviewable in this tab (maximum 20, eight-hour expiration). Mobile scanning requires an online connection. Captures are not verified, reserved or checked in. Refresh and navigation retain them while this tab and account remain active. Sign-out or account change clears them; closing the tab normally ends the session. Use only an authorized device. Reconnect and explicitly verify each capture. Never replay attendance writes automatically.</p><p role="status">{scopeMsg} {pending.length}/20 awaiting review.</p>{queueMsg&&<p role="status">{queueMsg}</p>}{conflict&&<p role="alert">Old operation captures are quarantined. Discard them individually before starting a new queue.</p>}<button type="button" disabled={!online||busy} onClick={()=>void refreshScope()}>Refresh operation context</button>{pending.map((x,i)=><div key={x.code} className="toolbar"><span>#{i+1} {maskPending(x.code)} / {date(x.capturedAt)}</span><Badge value={conflict?'Operation conflict':x.failed?'Failed — review required':'Pending verification'}/><button type="button" disabled={!online||busy||conflict||selected.length>0||!!(submitted&&!packet?.confirmed&&!externalUpdated)} onClick={()=>void scan(x.code,'manual')}>Verify online</button><button type="button" disabled={busy} onClick={async ()=>{if((await confirmAction('Discard this unverified capture?'))){try{showQueue(discardQueue(window.sessionStorage,owner,x.code));if(networkAvailable())void refreshScope()}catch{SetQueueMsg('Unable to discard from session storage.')}}}}>Discard</button></div>)}</Card></details></div><div className="scanner-result"><Card title="Current verification" action={<button type="button" disabled={busy||(!submitted&&!error)} onClick={reset}>Finish / clear review</button>}>{error?<div className="scan-result-banner error" role="alert"><AlertCircle size={28}/><h2>Scan not confirmed</h2><p>{error}</p><p>Check the recorded stay before submitting another scan.</p></div>:busy?<div className="scan-result-banner neutral" role="status"><Clock size={28}/><h2>Processing scan</h2><p>Checking the database and existing shelter-stay status…</p></div>:packet?<><div className={'scan-result-banner '+(packet.valid?'neutral':'error')} role="status"><ShieldCheck size={30}/><h2>{packet.valid?'Household verified':'Barcode not verified'}</h2>{packet.valid&&<strong className="scanner-household-name">{packet.full_name??'Household representative'}</strong>}<p>{packet.message}</p>{packet.valid&&<div className="ss-admin-verify-meta"><span>{captureSource==='mobile'?'Mobile barcode capture':captureSource==='restored'?'Restored after refresh':'Pending capture review'}</span><span>{externalUpdated?'Shared record updated':'Server verified'}</span></div>}</div>{packet.mode==='members'&&<section className="registration-review-block"><h3>Live household attendance</h3><p className="muted">Synced with the shared database every 5 seconds while this household is open. Staff can also confirm attendance here.</p><div className="household-summary"><div><small>Registered</small><strong>{packet.group_size}</strong></div><div><small>Confirmed present</small><strong>{packet.members?.filter(m=>!!m.arrived_at&&!m.departed_at).length??0}</strong></div><div><small>Not yet arrived</small><strong>{packet.members?.filter(m=>!m.arrived_at).length??0}</strong></div></div><div className={'ss-admin-assignment '+(assigned?'is-assigned':'')}><div><small>{scannerILPMode==='blocked'?'Allocation unavailable':'ILP accommodation'}</small><strong>{reviewStatus}</strong></div><div><strong>{packet.space_name??'Not assigned yet'}</strong><small>Reserved slots: {packet.reserved_capacity} · Present: {presentCount} · Departed: {departedCount}</small></div>{assigned&&<p className="muted">Existing reservation retained. No second assignment approval is needed.</p>}</div><h3>Attendance actions</h3><div className="ss-admin-attendance-tabs">{([['arrival','Check in'],['departure','Check out'],['reentry','Re-entry']] as const).map(([value,label])=><button key={value} type="button" aria-pressed={attendanceAction===value} disabled={busy||eligibleCounts[value]===0} onClick={()=>{AA(value);Sel([]);Reason('')}}>{label} <small>{eligibleCounts[value]}</small></button>)}</div><p className="muted">{eligibleCounts[attendanceAction]===0?'No eligible household members for this action.':attendanceAction==='arrival'?'Select only members who have physically arrived for the first time.':attendanceAction==='departure'?'Select members physically leaving. The reservation is retained.':'Select previously departed members who have physically returned.'} Re-entry preserves earlier attendance history.</p>{packet.members?.map(m=><label key={m.person_id} className="check household-arrival-option"><input type="checkbox" checked={selected.includes(m.person_id)} disabled={busy||(attendanceAction==="arrival"?!!m.arrived_at:attendanceAction==="reentry"?!m.arrived_at||!m.departed_at:!m.arrived_at||!!m.departed_at)} onChange={e=>Sel(old=>e.target.checked?[...old,m.person_id]:old.filter(id=>id!==m.person_id))}/><span><strong>{m.full_name}</strong><small>{m.relationship} · {m.departed_at?'Departed '+date(m.departed_at):m.arrived_at?'Present since '+date(m.arrived_at):'Not yet arrived'}</small></span></label>)}{ilpReview&&<section className="registration-review-block"><h3>ILP accommodation allocation</h3><p role="status">{scannerILPMode==='blocked'?'ILP connection unavailable. No automatic allocation permitted.':'Select physically present members and confirm. ILP will evaluate the entire household; no reservation is confirmed until the server record is refreshed.'}</p></section>}{attendanceAction==="departure"&&<label>Departure reason<textarea maxLength={500} required value={reason} onChange={e=>Reason(e.target.value)}/></label>}<button type="button" className="primary" disabled={!selected.length||busy||!canRecord||(attendanceAction==="departure"&&!reason.trim())} onClick={()=>void recordArrivals()}>{attendanceAction==='arrival'&&!assigned?'Confirm arrivals & assign':attendanceAction==='departure'?'Confirm departure':attendanceAction==='reentry'?'Confirm re-entry':'Confirm arrival'} — {selected.length} person(s)</button>{arrivalMessage&&<p role="status">{arrivalMessage}</p>}<p className="muted">Individual arrivals and departures are recorded separately. Reservations remain until group release. Record all present members as departed before releasing a household or closing the operation.</p></section>}{packet.mode==="blocked"&&packet.cooldown_until&&<div className="registration-correction-panel"><h3>Household readmission</h3><p>Automatic readmission available after {date(packet.cooldown_until)}. Urgent shelter needs must be referred to authorized personnel.</p><button type="button" className="primary" disabled={scannerILPMode!=='production'||!online||busy||packet.readmission_ready!==true} onClick={()=>void readmitVerified()}>Confirm household readmission</button></div>}{packet.mode==="legacy"&&<div className="notice"><p>This household needs a verified individual roster. Complete household reconciliation before recording attendance.</p></div>}</>:<div className="scan-result-banner neutral"><ScanBarcode size={40}/><h2>Ready to scan</h2><p>Waiting for a barcode from the paired mobile scanner.</p></div>}</Card><details className="scanner-secondary-panel"><summary>Check-in guide</summary><Card title="Check-in workflow"><div className="scanner-workflow">{['Read representative CODE128 barcode','Verify active approval and household','Select physically present members','Confirm recorded member arrivals'].map((v,i)=><div key={v}><span>{i+1}</span>{v}</div>)}</div><p className="muted">One representative barcode per household. Each re-entry starts a new recorded visit; duplicate open visits are blocked. Unverified household rosters require reconciliation.</p></Card></details></div></div>
 <AttendanceBoardPanel/>
 <Card title="Live recorded scan activity (latest 10)" action={<button disabled={history.loading||busy} onClick={history.refresh}><RefreshCw size={15}/>Refresh</button>}>{history.error&&<p role="alert">{history.error}</p>}{history.data?<Table headers={['Time','Evacuee','Barcode','Current space','Result']} rows={logs.map(x=>[date(x.scanned_at),x.full_name??'Unknown',x.qr_value,x.space_code??'Not assigned',<Badge value={x.scan_result}/>])}/>:<p>{history.loading?'Loading history…':'Scan history unavailable.'}</p>}<p className="muted">Latest 10 server-recorded scans. Capture verification is not attendance confirmation. Space reflects the current active assignment.</p></Card>
 <Card title="Suspicious / unsuccessful recorded scans">{history.data?<>{flagged.length?<Table headers={['Time','Barcode','Recorded result']} rows={flagged.map(x=>[date(x.scanned_at),x.qr_value,<Badge value={x.scan_result}/>])}/>:<p className="dashboard-empty">No flagged results in the retrieved scan history.</p>}<p className="muted">This view filters the retrieved records only. Not every invalid attempt or duplicate is stored in scan history.</p></>:<p>Scan history unavailable.</p>}</Card></div>
}









