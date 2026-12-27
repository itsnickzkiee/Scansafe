import {ManagedStageScanner} from '../../components/ManagedStagePanels';
import {WhyThisSpace,allocationKey} from '../../components/WhyThisSpace';
import {confirmAction} from '../../services/actionDialog';

import './admin-refine.css';
import './scanner-monitor.css';
import {useOnlineHint} from '../../components/ConnectionNotice';
import {useRef,useState,useEffect} from 'react';
import {Link} from 'react-router-dom';
import {ScanBarcode,AlertCircle,Clock,ShieldCheck,RefreshCw,ArrowRight} from 'lucide-react';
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
 const [explained,Explain]=useState('');
 const reviewKey='scansafe-admin-review:'+owner;
 const history=useMapRead(readScanHistory,5000,true,'operations',true);
 const online=useOnlineHint(),networkEpoch=useRef(0);
 function clearReview(){P(null);Sel([]);AM('');AA('arrival');Reason('')}
 useEffect(()=>{
  const invalidate=()=>{networkEpoch.current++;clearReview();E('Connection changed. Verify the barcode again before another transaction.')};
  window.addEventListener('offline',invalidate);window.addEventListener('online',invalidate);
  return()=>{networkEpoch.current++;window.removeEventListener('offline',invalidate);window.removeEventListener('online',invalidate)}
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
 if(!networkAvailable()){clearReview();E('No internet connection. Reconnect, then scan the barcode again.');return}

 const epoch=networkEpoch.current;

 lock.current=true;B(true);SetExternalUpdated(false);SetCaptureSource(source);P(null);Sel([]);AM('');AA('arrival');Reason('');E('');U(value);
 try{
  const response=await lookupHousehold(value);
  if(mounted.current&&networkAvailable()&&epoch===networkEpoch.current){
   if(response.viewer_id!==owner)throw Error('Account changed. Scan again.');
   P(response);
   try{window.sessionStorage.setItem(reviewKey,value)}catch{/* review is not restored after refresh */}
  }
 }catch(e){if(mounted.current&&epoch===networkEpoch.current)E(e instanceof Error?e.message:'Scan unavailable.')}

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
 try{const d=await recordScannerAttendance(submitted,packet,selected,attendanceAction,reason);if(mounted.current&&epoch===networkEpoch.current&&networkAvailable()){P(d);if(attendanceAction==='arrival'&&packet.reserved_capacity===0)Explain(allocationKey(d));Sel([]);AA('arrival');AM(d.recorded_count+' member '+attendanceAction+'(s) recorded.');Reason('');beep()}}catch(x){if(mounted.current){E(x instanceof Error?x.message:'Arrival not confirmed.');P(null);Sel([])}}finally{lock.current=false;if(mounted.current){B(false);history.refresh()}}
 }
 const logs=history.data??[];
 const flagged=logs.filter(x=>/invalid|reject|revok|suspicious|fail|denied|blocked|expired/i.test(x.scan_result));
 const reset=()=>{if(!lock.current){try{window.sessionStorage.removeItem(reviewKey)}catch{/* nothing stored */}U('');SetExternalUpdated(false);SetCaptureSource(null);P(null);Sel([]);AM('');AA('arrival');Reason('');E('')}};
 const household=!error&&!busy&&packet?.valid&&packet.mode==='members'?packet:null;
 const action=eligibleCounts[attendanceAction]>0?attendanceAction:null;
 const choose=(next:'arrival'|'departure'|'reentry')=>{AA(next);Sel([]);Reason('')};
 const eligible=(m:NonNullable<HouseholdLookup['members']>[number])=>action==='arrival'?!m.arrived_at:action==='departure'?!!m.arrived_at&&!m.departed_at:action==='reentry'?!!m.arrived_at&&!!m.departed_at:false;
 const finish=<button type="button" disabled={busy||(!submitted&&!error)} onClick={reset}>Finish review</button>;
 return <div className="scanner-workspace admin-scanner"><div className="scanner-topline"><div className="scanner-counts"><span><strong>{history.error||!history.data?'—':logs.length}</strong> recent scans</span><span><strong>{history.error||!history.data?'—':flagged.length}</strong> flagged</span><span><i className={!online||history.error?'offline-dot':'live-dot'}/>{!online?'Offline':history.error?'History unavailable':'Live'}</span></div><Link className="button" to="/app/accommodation">Accommodation map <ArrowRight size={15}/></Link></div>
 <div className="scanner-workspace-grid"><div className="scanner-main"><MobileScannerPairing owner={owner} disabled={!online||busy||!!error||selected.length>0||!!(submitted&&!packet?.confirmed&&!externalUpdated)} onCode={v=>scan(v,'mobile')}/></div><div className="scanner-result">{household?<section className="scanner-household panel" aria-label="Current household">
 <div className="scanner-household-head"><div><small>Current household</small><h2>{household.full_name??'Household representative'} <span>Verified</span></h2></div>{finish}</div>
 <dl className="scanner-facts"><div><dt>Assigned area</dt><dd>{household.space_name??'Not assigned yet'}</dd><small>{scannerILPMode==='blocked'?'Allocation unavailable':household.reserved_capacity+' slot(s) reserved'}</small></div><div><dt>Present</dt><dd>{presentCount} of {household.group_size}</dd></div><div><dt>Departed</dt><dd>{departedCount}</dd></div></dl>
 {explained===allocationKey(household)&&<WhyThisSpace size={household.group_size!}/>}
 <h3>Household members</h3>
 {household.members?.map(m=><label key={m.person_id} className="scanner-member">{eligible(m)&&<input type="checkbox" checked={selected.includes(m.person_id)} disabled={busy} onChange={e=>Sel(old=>e.target.checked?[...old,m.person_id]:old.filter(id=>id!==m.person_id))}/>}<span><strong>{m.full_name}</strong><small>{m.relationship}</small></span><small className={m.arrived_at&&!m.departed_at?'is-present':''}>{m.departed_at?'Departed '+date(m.departed_at):m.arrived_at?'Present since '+date(m.arrived_at):'Not yet arrived'}</small></label>)}
 {action==='departure'&&<label className="scanner-reason">Departure reason<textarea maxLength={500} required value={reason} onChange={e=>Reason(e.target.value)}/></label>}
 <div className="scanner-household-foot"><div><strong>{action==='arrival'?'Select who is physically here':action==='departure'?'Select who is leaving':action==='reentry'?'Select who has returned':awaitingCount===0&&departedCount===0?'All members have arrived':presentCount===0?'No one is currently present':'No new arrivals to record'}</strong><small>{action==='arrival'&&ilpReview?(scannerILPMode==='blocked'?'ILP connection unavailable. No automatic allocation permitted.':'ILP assigns the whole household when you confirm.'):action?'The household reservation is kept.':'Record a check out when someone leaves.'}</small></div><div className="scanner-household-actions">
 {action!=='departure'&&presentCount>0&&<button type="button" className={action?'':'primary'} disabled={busy} onClick={()=>choose('departure')}>Check out</button>}
 {action!=='reentry'&&departedCount>0&&<button type="button" disabled={busy} onClick={()=>choose('reentry')}>Re-entry</button>}
 {(action==='departure'||action==='reentry')&&<button type="button" disabled={busy} onClick={()=>choose('arrival')}>Cancel</button>}
 {action&&<button type="button" className="primary" disabled={!selected.length||busy||!canRecord||(action==='departure'&&!reason.trim())} onClick={()=>void recordArrivals()}>{action==='arrival'&&!assigned?'Confirm arrivals & assign':action==='departure'?'Confirm departure':action==='reentry'?'Confirm re-entry':'Confirm arrival'} ({selected.length})</button>}
 </div></div>{arrivalMessage&&<p className="scanner-household-note" role="status">{arrivalMessage}</p>}
 </section>:<Card title="Current verification" action={finish}>{error?<div className="scan-result-banner error" role="alert"><AlertCircle size={28}/><h2>Scan not confirmed</h2><p>{error}</p><p>Check the recorded stay before submitting another scan.</p></div>:busy?<div className="scan-result-banner neutral" role="status"><Clock size={28}/><h2>Processing scan</h2><p>Checking the database and existing shelter-stay status…</p></div>:packet?<><div className={'scan-result-banner '+(packet.valid?'neutral':'error')} role="status"><ShieldCheck size={30}/><h2>{packet.valid?'Household verified':'Barcode not verified'}</h2>{packet.valid&&<strong className="scanner-household-name">{packet.full_name??'Household representative'}</strong>}<p>{packet.message}</p></div>{packet.mode==="blocked"&&packet.cooldown_until&&<div className="registration-correction-panel"><h3>Household readmission</h3><p>Automatic readmission available after {date(packet.cooldown_until)}. Urgent shelter needs must be referred to authorized personnel.</p><button type="button" className="primary" disabled={scannerILPMode!=='production'||!online||busy||packet.readmission_ready!==true} onClick={()=>void readmitVerified()}>Confirm household readmission</button></div>}{packet.mode==="legacy"&&<div className="notice"><p>This household needs a verified individual roster. Complete household reconciliation before recording attendance.</p></div>}{packet.valid&&packet.mode==="blocked"&&<ManagedStageScanner scanned={submitted}/>}</>:<div className="scan-result-banner neutral"><ScanBarcode size={40}/><h2>Ready to scan</h2><p>Waiting for a barcode from the paired mobile scanner.</p></div>}</Card>}<details className="scanner-secondary-panel"><summary>Check-in guide</summary><Card title="Check-in workflow"><div className="scanner-workflow">{['Read representative CODE128 barcode','Verify active approval and household','Select physically present members','Confirm recorded member arrivals'].map((v,i)=><div key={v}><span>{i+1}</span>{v}</div>)}</div><p className="muted">One representative barcode per household. Each re-entry starts a new recorded visit; duplicate open visits are blocked. Unverified household rosters require reconciliation.</p></Card></details></div></div>
 <AttendanceBoardPanel/>
 <Card title="Live recorded scan activity (latest 10)" action={<button disabled={history.loading||busy} onClick={history.refresh}><RefreshCw size={15}/>Refresh</button>}>{history.error&&<p role="alert">{history.error}</p>}{history.data?<Table headers={['Time','Evacuee','Barcode','Current space','Result']} rows={logs.map(x=>[date(x.scanned_at),x.full_name??'Unknown',x.qr_value,x.space_code??'Not assigned',<Badge value={x.scan_result}/>])}/>:<p>{history.loading?'Loading history…':'Scan history unavailable.'}</p>}<p className="muted">Latest 10 server-recorded scans. Capture verification is not attendance confirmation. Space reflects the current active assignment.</p></Card>
 <Card title="Suspicious / unsuccessful recorded scans">{history.data?<>{flagged.length?<Table headers={['Time','Barcode','Recorded result']} rows={flagged.map(x=>[date(x.scanned_at),x.qr_value,<Badge value={x.scan_result}/>])}/>:<p className="dashboard-empty">No flagged results in the retrieved scan history.</p>}<p className="muted">This view filters the retrieved records only. Not every invalid attempt or duplicate is stored in scan history.</p></>:<p>Scan history unavailable.</p>}</Card></div>
}









