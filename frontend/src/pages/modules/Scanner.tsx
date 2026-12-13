
import './admin-refine.css';
import {ManagedStageScanner} from '../../components/ManagedStagePanels';
import {maskPending} from '../../services/pendingScans';
import {readQueue,bindQueue,appendQueue,finishQueue,discardQueue,type Queue,type QueueRow} from '../../services/pendingScanStorage';
import {readReservationSnapshot} from '../../services/reservations';
import {useOnlineHint} from '../../components/ConnectionNotice';
import {useRef,useState,useEffect} from 'react';
import {Link} from 'react-router-dom';
import {ScanBarcode,CheckCircle2,AlertCircle,Clock,ShieldCheck,RefreshCw,UserRound,MapPin,ArrowRight} from 'lucide-react';
import {loadPreferences,prepareScanSound} from '../../services/preferences';
import {Badge,Card,Table} from '../../components/UI';
import {MobileScannerPairing} from '../../components/MobileScannerPairing';
import {scanCode,readmission,readScanHistory,scanTitle,scanTone,type ScanResult} from '../../services/scanner';
import {useMapRead} from '../../hooks/useMapRead';
import {readScannerAllocation,scannerArrivalAllowed,type ScannerAllocation} from '../../services/scannerAllocation';
import {SplitProposalPanel} from '../../components/SplitProposalPanel';
import {lookupHousehold,readmitVerifiedHousehold,type HouseholdLookup} from '../../services/householdAttendance';
import {scannerILPMode,recordScannerAttendance} from '../../services/ilpScanner';
import {usesILPReview,scannerCanRecord} from '../../services/ilpScannerRouting';
const networkAvailable=():boolean=>navigator.onLine!==false;
const date=(v?:string|null)=>v&&Number.isFinite(Date.parse(v))?new Date(v).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'}):'Not recorded';
const time=(s?:number)=>s==null?'Not recorded':Math.floor(Math.max(0,s)/3600)+'h '+Math.ceil(Math.max(0,s)%3600/60)+'m';
function Fields({items}:{items:[string,unknown][]}){return <dl className="details">{items.map(([k,v])=><div className="contents" key={k}><dt>{k}</dt><dd>{v==null||v===''?'Not recorded':String(v)}</dd></div>)}</dl>}
export default function Scanner({owner}:{owner:string}){
 const [code,C]=useState(''),[submitted,U]=useState(''),[result,R]=useState<ScanResult|null>(null),[error,E]=useState(''),[busy,B]=useState(false),[confirm,K]=useState(false);
 const [packet,P]=useState<HouseholdLookup|null>(null),[selected,Sel]=useState<string[]>([]),[arrivalMessage,AM]=useState(''),[attendanceAction,AA]=useState<'arrival'|'departure'|'reentry'>('arrival'),[reason,Reason]=useState('');
 const [allocation,SetAllocation]=useState<ScannerAllocation|null>(null),[allocationError,SetAllocationError]=useState(''),[allocationLoading,SetAllocationLoading]=useState(false),[allocationRevision,SetAllocationRevision]=useState(0);const lock=useRef(false),mounted=useRef(true);
 const history=useMapRead(readScanHistory,15000);
 const online=useOnlineHint(),[pending,SetPending]=useState<QueueRow[]>([]),[queueMsg,SetQueueMsg]=useState(''),[scopeMsg,SetScopeMsg]=useState('Checking active operation...'),[conflict,SetConflict]=useState(false);
 const pendingRef=useRef<QueueRow[]>([]),networkEpoch=useRef(0),scopeConflict=useRef(false),contextReady=useRef(false);
 function showQueue(q:Queue|null){pendingRef.current=q?.rows??[];SetPending(pendingRef.current)}
 function clearReview(){R(null);P(null);Sel([]);AM('');AA('arrival');Reason('');K(false);SetAllocation(null)}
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
 useEffect(()=>{
  let current=true;
  SetAllocation(null);SetAllocationError('');SetAllocationLoading(false);
  if(scannerILPMode==='legacy'&&packet?.valid&&packet.mode==='members'&&packet.reserved_capacity===0){
   SetAllocationLoading(true);
   void readScannerAllocation(packet).then(d=>{if(current)SetAllocation(d)}).catch(e=>{if(current)SetAllocationError(e instanceof Error?e.message:'Accommodation recommendation unavailable.')}).finally(()=>{if(current)SetAllocationLoading(false)});
  }
  return()=>{current=false};
 },[packet,allocationRevision]);
 const [externalUpdated,SetExternalUpdated]=useState(false);
 const [captureSource,SetCaptureSource]=useState<'mobile'|'manual'|null>(null);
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
 const reviewStatus=assigned?'Accommodation assigned':allocation?.kind==='no_whole_space'?'Admin review required':'Awaiting staff confirmation';
 const allocationCurrent=allocation?.reviewToken===packet?.review_token&&allocation?.groupId===packet?.group_id?allocation:null;
 const ilpReview=usesILPReview(scannerILPMode,packet);
 const canRecord=online&&scannerCanRecord(scannerILPMode,packet,scannerArrivalAllowed(packet,allocationCurrent),attendanceAction)&&!allocationLoading&&!allocationError;
 async function scan(raw:string,source:'mobile'|'manual'){
  const value=raw.trim();if(!value||lock.current)return;
 if(!networkAvailable()){clearReview();try{if(scopeConflict.current)throw Error('Operation changed. Review and discard old captures first.');const x=appendQueue(window.sessionStorage,owner,value);showQueue(x.queue);SetQueueMsg(x.duplicate?'Already awaiting verification.':'Unverified barcode captured for later review.');C('');U('');E('')}catch(e){E(e instanceof Error?e.message:'Capture unavailable.')}return}

 const epoch=networkEpoch.current;

 lock.current=true;B(true);SetExternalUpdated(false);SetCaptureSource(source);R(null);P(null);Sel([]);AM('');AA('arrival');Reason('');E('');K(false);C(value);U(value);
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
  }
 }catch(e){if(mounted.current&&epoch===networkEpoch.current){if(pendingRef.current.some(x=>x.code===value)){try{const q=readQueue(window.sessionStorage,owner);if(q)showQueue(finishQueue(window.sessionStorage,owner,q.operation,value,true))}catch{/* original error retained */}}E(e instanceof Error?e.message:'Scan unavailable.')}}

 finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 async function readmitVerified(){
 if((scannerILPMode!=='legacy'&&scannerILPMode!=='production')||!networkAvailable()||lock.current||!packet||packet.readmission_ready!==true||error)return;
 if(!window.confirm('Confirm household readmission? A new admission begins, but no member is recorded present and no space is reserved until you confirm arrivals.'))return;
 const epoch=networkEpoch.current;lock.current=true;B(true);E('');AM('');
 try{const d=await readmitVerifiedHousehold(submitted,packet);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){P(d);Sel([]);AA('arrival');Reason('');AM('Household readmitted. Select members who are physically present.')}}catch(x){if(mounted.current){E(x instanceof Error?x.message:'Readmission not confirmed.');P(null)}}finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 async function recordArrivals(){
 if(!networkAvailable()||lock.current||!packet||packet.mode!=='members'||!selected.length||error||!canRecord)return;
 if(attendanceAction==='departure'&&!reason.trim())return;if(!window.confirm('Confirm '+attendanceAction+' of '+selected.length+' selected person(s)? Household reservation stays in place.'))return;
 const epoch=networkEpoch.current;lock.current=true;B(true);E('');AM('');
 const beep=prepareScanSound(loadPreferences(owner).scanSound);
 try{const d=await recordScannerAttendance(submitted,packet,selected,attendanceAction,reason);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){P(d);Sel([]);AM(d.recorded_count+' member '+attendanceAction+'(s) recorded.');Reason('');beep()}}catch(x){if(mounted.current){E(x instanceof Error?x.message:'Arrival not confirmed.');P(null);Sel([])}}finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 async function legacyScan(){
 if(scannerILPMode!=='legacy'||!networkAvailable()||lock.current||!packet||packet.mode!=='legacy'||error)return;
 if(!window.confirm('Use the legacy group workflow? Continue only if the entire household is physically present, or to review a previously released stay.'))return;
 const epoch=networkEpoch.current;lock.current=true;B(true);E('');
 const beep=prepareScanSound(loadPreferences(owner).scanSound);
 try{const d=await lookupHousehold(submitted);if(!networkAvailable()||epoch!==networkEpoch.current||d.mode!=='legacy'||d.review_token!==packet.review_token)throw Error('Group changed. Scan again.');const response=await scanCode(submitted);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){P(null);R(response);if(response.valid&&response.scan_state==='checked_in')beep()}}catch(x){if(mounted.current){E(x instanceof Error?x.message:'Legacy scan unavailable.');P(null)}}finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 async function admit(){
 if(scannerILPMode!=='legacy'||!networkAvailable()||lock.current||!confirm||!result||result.scan_state!=='ready_for_readmission')return;
 const epoch=networkEpoch.current;lock.current=true;B(true);E('');K(false);
 const beep=prepareScanSound(loadPreferences(owner).scanSound);
 try{const response=await readmission(submitted,result);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){R(response);if(response.scan_state==='checked_in')beep()}}
 catch(e){if(mounted.current){E(e instanceof Error?e.message:'Readmission unavailable.');R(null)}}
 finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 const space=result?.space_name??result?.assignment?.space_name??result?.space_code??result?.assignment?.space_code;
 const tone=result?scanTone(result):'neutral';
 const logs=history.data??[];
 const flagged=logs.filter(x=>/invalid|reject|revok|suspicious|fail|denied|blocked|expired/i.test(x.scan_result));
 const reset=()=>{if(!lock.current){C('');U('');SetExternalUpdated(false);SetCaptureSource(null);R(null);P(null);Sel([]);AM('');AA('arrival');Reason('');E('');K(false)}};
 return <div className="scanner-workspace admin-scanner"><section className="admin-module-banner"><span className="admin-module-icon"><ScanBarcode size={27}/></span><div><small className="admin-module-kicker">IDENTITY & ATTENDANCE</small><h1>Barcode scanner</h1><p>Verify a representative barcode before recording actual arrivals, departures or re-entry.</p><div className="admin-module-context"><Badge value={online?'Network detected':'Offline'}/><small>Network detection does not confirm server availability.</small></div></div></section><div className="admin-scan-summary"><div><small>Capture mode</small><strong>{online?'Online lookup':'Unverified capture only'}</strong></div><div><small>Pending barcode review</small><strong>{pending.length} / 20</strong></div><div><small>Verification workflow</small><strong>Explicit staff confirmation</strong></div></div>{scannerILPMode==='legacy'&&<ManagedStageScanner/>}<div className="dashboard-toolbar"><div><p className="muted">Scan the representative barcode, review the household, and confirm only members physically present.</p><small>CODE128 · {scannerILPMode==="blocked"?"Allocation connection unavailable":scannerILPMode==="legacy"?"Existing GBEAA and shelter-stay lifecycle":"ILP accommodation allocation"}</small></div><div className="dashboard-actions"><span className="map-live-label"><span className={history.error?'offline-dot':'live-dot'}/>History auto-refresh · 15s</span><Link className="button" to="/app/accommodation">Accommodation map <ArrowRight size={15}/></Link></div></div>
 <div className="scanner-workspace-grid"><div className="scanner-main"><Card title="Scan Barcode" action={<ScanBarcode size={20}/>}><p className="scanner-help">Connect a USB or Bluetooth keyboard-mode barcode scanner. Focus the barcode field, then scan. Enter submits a read-only lookup.</p><form onSubmit={e=>{e.preventDefault();void scan(code,'manual')}}><label>Evacuee barcode value<input value={code} onChange={e=>{C(e.target.value);K(false);R(null);P(null);Sel([]);AM('');AA('arrival');Reason('');E('')}} required disabled={busy} autoComplete="off" autoCapitalize="off" spellCheck={false} placeholder="Enter or scan existing barcode"/></label><div className="scanner-form-actions"><button className="primary" disabled={busy||!code.trim()}>{busy?'Processing…':(online?'Look up household':'Capture unverified barcode')}</button><button type="button" disabled={busy} onClick={reset}>Clear</button></div></form></Card>
 <MobileScannerPairing owner={owner} disabled={!online||busy||!!error||selected.length>0||code.trim()!==submitted||!!(packet?.valid&&!packet.confirmed&&!externalUpdated)||result?.scan_state==='ready_for_readmission'} onCode={v=>scan(v,'mobile')}/><Card title="Offline pending barcode review"><p className="muted">Same-tab session storage, maximum 20 captures, expires after eight hours. Captures are not verified, reserved or checked in. Refresh and navigation retain them while this tab and account remain active. Sign-out or account change clears them; closing the tab normally ends the session. Use only an authorized device. Reconnect and explicitly verify each capture. Never replay attendance writes automatically.</p><p role="status">{scopeMsg} {pending.length}/20 awaiting review.</p>{queueMsg&&<p role="status">{queueMsg}</p>}{conflict&&<p role="alert">Old operation captures are quarantined. Discard them individually before starting a new queue.</p>}<button type="button" disabled={!online||busy} onClick={()=>void refreshScope()}>Refresh operation context</button>{pending.map((x,i)=><div key={x.code} className="toolbar"><span>#{i+1} {maskPending(x.code)} / {date(x.capturedAt)}</span><Badge value={conflict?'Operation conflict':x.failed?'Failed — review required':'Pending verification'}/><button type="button" disabled={!online||busy||conflict} onClick={()=>void scan(x.code,'manual')}>Verify online</button><button type="button" disabled={busy} onClick={()=>{if(window.confirm('Discard this unverified capture?')){try{showQueue(discardQueue(window.sessionStorage,owner,x.code));if(networkAvailable())void refreshScope()}catch{SetQueueMsg('Unable to discard from session storage.')}}}}>Discard</button></div>)}</Card>
<Card title="Last Scanned Evacuee" action={<UserRound size={19}/>}>{packet?.valid?<><div className="registration-review-heading"><div><h2>{packet.full_name}</h2><small>Household representative</small></div><Badge value="Barcode verified"/></div><Fields items={[["Registered members",packet.group_size],["Reserved capacity",packet.reserved_capacity],["Accommodation",packet.space_name]]}/></>:result?.valid?<><div className="registration-review-heading"><div><h2>{result.full_name??'Verified evacuee'}</h2><small>Evacuee ID: {result.evacuee_id??'Not recorded'}</small></div><Badge value={scanTitle(result)}/></div><Fields items={[[ 'Age / gender',[result.age,result.gender].filter(v=>v!=null).join(' / ')],['Group size',result.group_size],['Special needs',result.needs_summary],['Approval',result.approval_status],['Accommodation',space],['Arrival',date(result.arrival_time)]]}/></>:<p className="dashboard-empty">Scan a barcode to view the verified database record.</p>}</Card></div>
 <div className="scanner-result"><Card title="Verification result" action={<ShieldCheck size={20}/>}>{error?<div className="scan-result-banner error" role="alert"><AlertCircle size={28}/><h2>Scan not confirmed</h2><p>{error}</p><p>Check the recorded stay before submitting another scan.</p></div>:busy?<div className="scan-result-banner neutral" role="status"><Clock size={28}/><h2>Processing scan</h2><p>Checking the database and existing shelter-stay status…</p></div>:packet?<><div className={'scan-result-banner '+(packet.valid?'neutral':'error')} role="status"><ShieldCheck size={30}/><h2>{packet.valid?'Household verified':'Barcode not verified'}</h2><p>{packet.message}</p>{packet.valid&&<div className="ss-admin-verify-meta"><span>{captureSource==='mobile'?'Mobile barcode capture':'Desktop barcode lookup'}</span><span>{externalUpdated?'Shared record updated':'Server verified'}</span></div>}</div>{packet.mode==='members'&&<section className="registration-review-block"><h3>Live household attendance</h3><p className="muted">Synced with the shared database every 5 seconds while this household is open. Staff can also record attendance manually here.</p><div className="household-summary"><div><small>Registered</small><strong>{packet.group_size}</strong></div><div><small>Confirmed present</small><strong>{packet.members?.filter(m=>!!m.arrived_at&&!m.departed_at).length??0}</strong></div><div><small>Not yet arrived</small><strong>{packet.members?.filter(m=>!m.arrived_at).length??0}</strong></div></div><div className={'ss-admin-assignment '+(assigned?'is-assigned':allocationCurrent?.kind==='no_whole_space'?'is-exception':'')}><div><small>{scannerILPMode==='blocked'?'Allocation unavailable':scannerILPMode==='legacy'?'GBEAA accommodation':'ILP accommodation'}</small><strong>{reviewStatus}</strong></div><div><strong>{packet.space_name??(allocationCurrent?.kind==='whole'?allocationCurrent.spaceName:'Not assigned yet')}</strong><small>Reserved slots: {packet.reserved_capacity} · Present: {presentCount} · Departed: {departedCount}</small></div>{assigned&&<p className="muted">Existing reservation retained. No second assignment approval is needed.</p>}</div><h3>Manual attendance controls</h3><div className="ss-admin-attendance-tabs">{([['arrival','Check in'],['departure','Check out'],['reentry','Re-entry']] as const).map(([value,label])=><button key={value} type="button" aria-pressed={attendanceAction===value} disabled={busy||eligibleCounts[value]===0} onClick={()=>{AA(value);Sel([]);Reason('')}}>{label} <small>{eligibleCounts[value]}</small></button>)}</div><p className="muted">{eligibleCounts[attendanceAction]===0?'No eligible household members for this action.':attendanceAction==='arrival'?'Select only members who have physically arrived for the first time.':attendanceAction==='departure'?'Select members physically leaving. The reservation is retained.':'Select previously departed members who have physically returned.'} Re-entry preserves earlier attendance history.</p>{packet.members?.map(m=><label key={m.person_id} className="check household-arrival-option"><input type="checkbox" checked={selected.includes(m.person_id)} disabled={busy||(attendanceAction==="arrival"?!!m.arrived_at:attendanceAction==="reentry"?!m.arrived_at||!m.departed_at:!m.arrived_at||!!m.departed_at)} onChange={e=>Sel(old=>e.target.checked?[...old,m.person_id]:old.filter(id=>id!==m.person_id))}/><span><strong>{m.full_name}</strong><small>{m.relationship} · {m.departed_at?'Departed '+date(m.departed_at):m.arrived_at?'Present since '+date(m.arrived_at):'Not yet arrived'}</small></span></label>)}{ilpReview&&<section className="registration-review-block"><h3>ILP accommodation allocation</h3><p role="status">{scannerILPMode==='blocked'?'ILP connection unavailable. No automatic allocation permitted.':'Select physically present members and confirm. ILP will evaluate the entire household; no reservation is confirmed until the server record is refreshed.'}</p></section>}{scannerILPMode==='legacy'&&!ilpReview&&packet.reserved_capacity===0&&<section className="registration-review-block"><h3>GBEAA accommodation recommendation</h3>{allocationLoading?<p role="status">Checking eligible spaces...</p>:allocationError?<div role="alert"><p>{allocationError}</p><button type="button" disabled={busy} onClick={()=>SetAllocationRevision(v=>v+1)}>Retry recommendation</button></div>:allocationCurrent?.kind==='whole'?<div className="notice"><strong>{allocationCurrent.spaceName} ({allocationCurrent.spaceCode})</strong><p>{allocationCurrent.reason}</p><p>Preview only. GBEAA rechecks live capacity when selected arrivals are confirmed. Full household slots will be reserved; only selected members will be recorded present.</p></div>:allocationCurrent?.kind==='no_whole_space'?<><div className="notice" role="status"><strong>No suitable whole-household space</strong><p>{allocationCurrent.reason}</p><p>No check-in or reservation has been made. Refer urgent shelter needs to authorized staff.</p></div>{packet.group_id!=null&&(packet.group_size??0)>=2&&<SplitProposalPanel key={packet.review_token} groupId={packet.group_id}/>}<button type="button" disabled={busy} onClick={()=>SetAllocationRevision(v=>v+1)}>Recheck available space</button></>:<p>Waiting for a confirmed recommendation.</p>}</section>}{attendanceAction==="departure"&&<label>Departure reason<textarea maxLength={500} required value={reason} onChange={e=>Reason(e.target.value)}/></label>}<button type="button" className="primary" disabled={!selected.length||busy||!canRecord||(attendanceAction==="departure"&&!reason.trim())} onClick={()=>void recordArrivals()}>{attendanceAction==='arrival'&&!assigned?'Confirm arrivals & assign':attendanceAction==='departure'?'Confirm departure':attendanceAction==='reentry'?'Confirm re-entry':'Confirm arrival'} — {selected.length} person(s)</button>{arrivalMessage&&<p role="status">{arrivalMessage}</p>}<p className="muted">Individual arrivals and departures are recorded separately. Reservations remain until group release. Record all present members as departed before releasing a household or closing the operation.</p></section>}{packet.mode==="blocked"&&packet.cooldown_until&&<div className="registration-correction-panel"><h3>Household readmission</h3><p>Automatic readmission available after {date(packet.cooldown_until)}. Urgent shelter needs must be referred to authorized personnel.</p><button type="button" className="primary" disabled={(scannerILPMode!=='legacy'&&scannerILPMode!=='production')||!online||busy||packet.readmission_ready!==true} onClick={()=>void readmitVerified()}>Confirm household readmission</button></div>}{packet.mode==="legacy"&&<div className="notice"><p>Legacy record — no verified individual roster. Existing group attendance only.</p><button type="button" disabled={scannerILPMode!=='legacy'||!online||busy} onClick={()=>void legacyScan()}>Continue legacy group process</button></div>}</>:result?<><div className={'scan-result-banner '+tone} role="status">{tone==='success'?<CheckCircle2 size={32}/>:<AlertCircle size={32}/>}<h2>{scanTitle(result)}</h2><p>{result.message??(result.valid?'Barcode verified by the server.':'The barcode could not be verified.')}</p>{result.scan_state==='already_checked_in'&&<p>No new assignment or occupancy was created.</p>}{result.scan_state==='recently_released'&&<p>Readmission is blocked until the backend cooldown ends.</p>}</div><Fields items={[[ 'Barcode',result.qr_value??submitted],['Assignment state',result.assignment_state],['Accommodation',space],['Shelter',result.shelter_name??result.assignment?.shelter_name],['Arrival',date(result.arrival_time)],['Departure',date(result.departure_time)],['Previous space',result.previous_space],['Stay duration',time(result.stay_duration_seconds)],['Cooldown remaining',result.cooldown_remaining_seconds==null?null:time(result.cooldown_remaining_seconds)]]}/>{result.assignment_message&&<p className="notice">{result.assignment_message}</p>}{result.valid&&result.scan_state==='ready_for_readmission'&&<div className="registration-correction-panel"><h3>Confirm new shelter stay</h3><p>Previous stay is complete. The existing backend will check current capacity and process readmission.</p><label className="check"><input type="checkbox" checked={confirm} onChange={e=>K(e.target.checked)}/>The evacuee is present and needs readmission.</label><button className="primary" disabled={!online||!confirm||busy} onClick={()=>void admit()}>Confirm readmission</button></div>}</>:<div className="scan-result-banner neutral"><ScanBarcode size={40}/><h2>Ready to scan</h2><p>Scan using a hardware scanner or review a paired mobile capture.</p></div>}</Card><Card title="Check-in workflow"><div className="scanner-workflow">{['Read representative CODE128 barcode','Verify active approval and household','Select physically present members','Confirm recorded member arrivals'].map((v,i)=><div key={v}><span>{i+1}</span>{v}</div>)}</div><p className="muted">One representative barcode per household. Each re-entry starts a new recorded visit; duplicate open visits are blocked. Legacy group processing is separate.</p></Card></div></div>
 <Card title="Recent database scan history" action={<button disabled={history.loading||busy} onClick={history.refresh}><RefreshCw size={15}/>Refresh</button>}>{history.error&&<p role="alert">{history.error}</p>}{history.data?<Table headers={['Time','Evacuee','Barcode','Current space','Result']} rows={logs.map(x=>[date(x.scanned_at),x.full_name??'Unknown',x.qr_value,x.space_code??'Not assigned',<Badge value={x.scan_result}/>])}/>:<p>{history.loading?'Loading history…':'Scan history unavailable.'}</p>}<p className="muted">Recent persisted scan records. Space reflects the current active assignment, not necessarily the historical scan location.</p></Card>
 <Card title="Suspicious / unsuccessful recorded scans">{history.data?<>{flagged.length?<Table headers={['Time','Barcode','Recorded result']} rows={flagged.map(x=>[date(x.scanned_at),x.qr_value,<Badge value={x.scan_result}/>])}/>:<p className="dashboard-empty">No flagged results in the retrieved scan history.</p>}<p className="muted">This view filters the retrieved records only. Not every invalid attempt or duplicate is stored in scan history.</p></>:<p>Scan history unavailable.</p>}</Card></div>
}









