import {ManagedStageScanner} from './components/ManagedStagePanels';
import {WhyThisSpace,allocationKey} from './components/WhyThisSpace';
import {confirmAction,cancelPendingDialogs} from './services/actionDialog';
import {ActionDialogHost} from './components/ActionDialogHost';
import {useEffect,useRef,useState,type FormEvent} from 'react';
import {createRoot} from 'react-dom/client';
import {ScanBarcode,Smartphone,ShieldCheck,MapPin,CheckCircle2} from 'lucide-react';
import {BarcodeCamera} from './components/BarcodeCamera';
import {useScanReceiptSound} from './hooks/useScanReceiptSound';
import {SoundPreferences} from './components/SoundPreferences';
import './pages/modules/settings-compact.css';
import {Brand} from './components/UI';
import {backend,readProfile,type Profile} from './services/supabase';
import {mobileScanner,scannerTime,type ScannerCapture,type ScannerReply} from './services/mobileScanner';
import {lookupHousehold,type HouseholdLookup,type ArrivalMember} from './services/householdAttendance';
import {scannerILPMode,recordScannerAttendance} from './services/ilpScanner';
import {usesILPReview,scannerCanRecord,type AttendanceAction} from './services/ilpScannerRouting';
import './styles.css';
import './pages/modules/admin-refine.css';
import './mobileScanner.css';
type InstallPrompt = Event & {prompt:()=>Promise<void>;userChoice:Promise<{outcome:string}>};
function ScannerInstall({busy}:{busy:boolean}){
 const [prompt,SetPrompt]=useState<InstallPrompt|null>(null);
 const [installed,SetInstalled]=useState(false);
 const [notice,SetNotice]=useState('');
 useEffect(()=>{
  if(navigator.userAgent.includes('ScanSafeStaffScanner/')||!location.pathname.endsWith('/staff-scanner.html'))return;
  const standalone=window.matchMedia('(display-mode: standalone)');
  const sync=()=>SetInstalled(standalone.matches||(navigator as Navigator&{standalone?:boolean}).standalone===true);
  sync();
  const before=(e:Event)=>{e.preventDefault();SetPrompt(e as InstallPrompt)};
  const done=()=>{SetInstalled(true);SetPrompt(null)};
  window.addEventListener('beforeinstallprompt',before);window.addEventListener('appinstalled',done);standalone.addEventListener('change',sync);
  if('serviceWorker' in navigator)void navigator.serviceWorker.register('./service-worker.js').catch(()=>{});
  return()=>{window.removeEventListener('beforeinstallprompt',before);window.removeEventListener('appinstalled',done);standalone.removeEventListener('change',sync)};
 },[]);
 if(navigator.userAgent.includes('ScanSafeStaffScanner/')||!location.pathname.endsWith('/staff-scanner.html'))return null;
 return <section className="ss-phone-install"><strong>{installed?'Scanner web app installed':'Install ScanSafe Staff Scanner'}</strong><p>{installed?'Open from your home screen. Reopen or refresh online to receive new deployments.':'Install once and reopen online for the latest version. In Chrome use Install app or Add to Home screen; in Safari use Share > Add to Home Screen.'}</p>{!installed&&prompt&&<button className="primary" onClick={async()=>{try{await prompt.prompt();const result=await prompt.userChoice;SetNotice(result.outcome==='accepted'?'Installation requested.':'Installation dismissed.');SetPrompt(null)}catch{SetNotice('Use your browser menu to install.')}}}>Install Scanner App</button>}{notice&&<p role="status">{notice}</p>}<button type="button" disabled={busy} onClick={()=>location.reload()}>Refresh to latest version</button></section>
}
const eligible=(m:ArrivalMember,a:AttendanceAction)=>a==='arrival'?!m.arrived_at:a==='departure'?!!m.arrived_at&&!m.departed_at:!!m.arrived_at&&!!m.departed_at;
const actionLabel={arrival:'Check-in',departure:'Check-out',reentry:'Re-entry'} as const;
const attendanceTime=(s?:string|null)=>s?new Date(s).toLocaleString('en-PH',{timeZone:'Asia/Manila',year:'numeric',month:'short',day:'numeric',hour:'numeric',minute:'2-digit',second:'2-digit'}):'Not recorded';
function StaffScanner(){
 const [profile,P]=useState<Profile|null>(null),[email,M]=useState(''),[password,W]=useState(''),[pairCode,C]=useState(''),[pair,Q]=useState<ScannerReply|null>(null),[rows,R]=useState<ScannerCapture[]>([]),[error,E]=useState(''),[notice,N]=useState(''),[busy,B]=useState(false),[ready,T]=useState(false);const lock=useRef(false);
 const [review,V]=useState<HouseholdLookup|null>(null),[barcode,Code]=useState(''),[selected,Sel]=useState<string[]>([]),[complete,Done]=useState(false),[connectionError,CE]=useState('');
 const [explained,Explain]=useState('');
 const [manual,Manual]=useState(''),[action,Action]=useState<AttendanceAction>('arrival'),[reason,Reason]=useState('');
 function resetReview(){V(null);Code('');Sel([]);Done(false);Manual('');Action('arrival');Reason('')}
 useEffect(()=>{let alive=true;const sb=backend();const load=async()=>{try{const {data}=await sb.auth.getSession();if(!alive)return;if(!data.session){P(null);Q(null);R([]);return}const p=await readProfile(data.session.user.id);if(!alive)return;if(!['admin','staff'].includes(p.role)){P(null);E('Authorized staff accounts only.');await sb.auth.signOut({scope:'local'});return}P(p)}catch{if(alive)E('Unable to verify staff access.')}finally{if(alive)T(true)}};void load();const {data:{subscription}}=sb.auth.onAuthStateChange((_e,s)=>{if(!s){P(null);Q(null);R([]);resetReview()}});return()=>{alive=false;subscription.unsubscribe()}},[]);
 const session=pair?.session_id,token=pair?.token,owner=profile?.id;
 useEffect(()=>{cancelPendingDialogs()},[owner]);
 const receiptSound=useScanReceiptSound(owner);
 useEffect(()=>{if(!session||!token||!owner)return;let alive=true,running=false;const tick=async()=>{if(running||!alive)return;running=true;try{const d=await mobileScanner(owner,'mobile',{session,token});if(!alive)return;if(d.status!=='connected'){Q(null);R([]);resetReview();N('Pairing ended. Generate a new access code.')}else{R(d.rows??[]);CE('')}}catch{if(alive){CE('Connection unavailable. No offline mobile submission.');R([])}}finally{running=false}};void tick();const t=setInterval(()=>void tick(),2500);return()=>{alive=false;clearInterval(t)}},[owner,session,token]);
 async function signIn(e:FormEvent){e.preventDefault();if(lock.current)return;lock.current=true;B(true);E('');try{const {data,error}=await backend().auth.signInWithPassword({email:email.trim(),password});if(error||!data.user)throw Error('Sign in failed.');const p=await readProfile(data.user.id);if(!['admin','staff'].includes(p.role)){await backend().auth.signOut({scope:'local'});throw Error('Authorized staff accounts only.')}P(p);W('')}catch(e){E(e instanceof Error?e.message:'Sign in failed.')}finally{lock.current=false;B(false)}}
 async function connect(e:FormEvent){e.preventDefault();if(!owner||lock.current)return;lock.current=true;B(true);E('');N('');try{const d=await mobileScanner(owner,'pair',{code:pairCode.trim().toUpperCase()});if(d.status!=='connected'||!d.session_id||!d.token)throw Error(d.status==='rate_limited'?'Too many attempts. Try again in one minute.':'Code invalid, used, expired, or belongs to a different account.');Q(d);C('')}catch(e){E(e instanceof Error?e.message:'Pairing failed.')}finally{lock.current=false;B(false)}}
 async function loadReview(code:string){
  if(!owner)throw Error('Sign in again.');
  const packet=await lookupHousehold(code);
  if(packet.viewer_id!==owner)throw Error('Account changed.');
  V(packet);Sel([]);Done(false);
 }
 async function capture(code:string){
  code=code.trim();if(!code||code.length>200||!owner||!session||!token||lock.current||!navigator.onLine||connectionError)return;
  lock.current=true;B(true);E('');N('');resetReview();Code(code);
  try{
   const d=await mobileScanner(owner,'capture',{session,token,code,request:crypto.randomUUID()});
   if(!['captured','duplicate'].includes(d.status))throw Error('Capture not accepted: '+d.status);
   if(d.status==='captured')receiptSound.play();
   await loadReview(code);
   N('Household lookup complete. Select the attendance action and eligible members.');
   const h=await mobileScanner(owner,'mobile',{session,token});if(h.status==='connected')R(h.rows??[]);else{Q(null);resetReview();N('Pairing ended. Generate a new access code.')}
  }catch(e){E(e instanceof Error?e.message:'Capture not confirmed.')}finally{lock.current=false;B(false)}
 }
 async function refreshReview(){
  if(!owner||!session||!token||!barcode||lock.current||!navigator.onLine)return;
  lock.current=true;B(true);E('');N('');V(null);Sel([]);Done(false);
  try{const h=await mobileScanner(owner,'mobile',{session,token});if(h.status!=='connected')throw Error('Pairing ended. Reconnect the scanner.');await loadReview(barcode)}
  catch(e){E(e instanceof Error?e.message:'Unable to refresh household.')}finally{lock.current=false;B(false)}
 }
 async function record(){
  if(!owner||!session||!token||!review||!barcode||!selected.length||lock.current||!navigator.onLine||connectionError||error||!scannerCanRecord(scannerILPMode,review,action)||selected.some(id=>!review.members?.some(m=>m.person_id===id&&eligible(m,action)))||(action==='departure'&&!reason.trim()))return;
  if(!(await confirmAction('Confirm '+actionLabel[action]+' for '+selected.length+' selected member(s)? '+(action==='arrival'?'ILP will allocate accommodation if required.':'Existing accommodation reservation remains in place.'))))return;
  lock.current=true;B(true);E('');N('');
  try{
   const h=await mobileScanner(owner,'mobile',{session,token});if(h.status!=='connected')throw Error('Pairing ended. Reconnect the scanner.');
   const d=await recordScannerAttendance(barcode,review,selected,action,reason);
   V(d);if(action==='arrival'&&review.reserved_capacity===0)Explain(allocationKey(d));Sel([]);Reason('');Done(true);N(d.recorded_count+' '+actionLabel[action]+' record(s) confirmed. Attendance and accommodation saved.');
  }catch(e){V(null);Sel([]);Done(false);E((e instanceof Error?e.message:'Attendance not confirmed.')+' Refresh household before retrying.')}finally{lock.current=false;B(false)}
 }
 async function exit(){if(lock.current)return;if(!await confirmAction('Sign out of the staff scanner? Your current scanner session will be disconnected.',{title:'Sign out?',confirmLabel:'Sign out',tone:'danger'}))return;if(lock.current)return;lock.current=true;B(true);try{if(owner&&session)await mobileScanner(owner,'disconnect',{session});await backend().auth.signOut({scope:'local'});P(null);Q(null);R([]);N('');resetReview();CE('')}catch{E('Disconnect not confirmed. Reconnect and retry.')}finally{lock.current=false;B(false)}}
 return <main className="ss-mobile-scanner"><header><Brand/><span>STAFF SCANNER · {navigator.userAgent.includes("ScanSafeStaffScanner/")?"NATIVE 1.2":"WEB 1.3"}</span></header><ScannerInstall busy={busy||!!barcode}/><section className="panel"><h1><ScanBarcode/> Mobile Scanner</h1><p className="muted">Authorized personnel only. Scan or enter the household barcode, then record each member's check-in, check-out or re-entry. {scannerILPMode==="blocked"?"Allocation connection unavailable. No automatic allocation permitted.":"ILP evaluates accommodation when attendance is confirmed."}</p>{connectionError&&<p role="alert" className="notice">{connectionError}</p>}{error&&<p role="alert" className="notice">{error}</p>}{notice&&<p role="status" className="notice">{notice}</p>}{!ready?<p>Checking account...</p>:!profile?<form onSubmit={signIn}><label>Staff email<input type="email" value={email} onChange={e=>M(e.target.value)} autoComplete="username" required/></label><label>Password<input type="password" value={password} onChange={e=>W(e.target.value)} autoComplete="current-password" required/></label><button className="primary" disabled={busy}>Sign in</button></form>:<><div className="ss-phone-account"><strong>{profile.full_name}</strong>{!pair&&<button disabled={busy} onClick={()=>void exit()}>Sign out</button>}</div>{!pair?<form onSubmit={connect}><h2><Smartphone size={20}/> Pair to desktop</h2><label>One-time access code<input value={pairCode} onChange={e=>C(e.target.value.toUpperCase())} maxLength={12} autoComplete="off" autoCapitalize="characters" placeholder="12-character code" required/></label><button className="primary" disabled={busy||! /^[A-F0-9]{12}$/.test(pairCode)}>Connect scanner</button></form>:<><div className="ss-phone-pair-status"><ShieldCheck size={18}/> Paired to your ScanSafe desktop session</div><div className="ss-phone-action-grid"><button type="button" disabled={busy} onClick={()=>void exit()}>Disconnect & sign out</button><button type="button" onClick={()=>void receiptSound.enable()}>{receiptSound.ready?'Test receipt sound':'Enable receipt sound'}</button></div><details className="ss-settings-section"><summary>Scanner sound settings</summary><div className="ss-phone-sound"><SoundPreferences owner={profile.id} channel="scan"/></div></details>{!barcode?<><BarcodeCamera disabled={busy||!navigator.onLine||!!connectionError} onCode={capture}/><form onSubmit={e=>{e.preventDefault();void capture(manual)}}><label>Manual barcode input<input value={manual} maxLength={200} autoComplete="off" disabled={busy} onChange={e=>Manual(e.target.value)} placeholder="Enter household barcode"/></label><button type="submit" className="primary" disabled={busy||!!connectionError||!navigator.onLine||!manual.trim()}>Verify barcode</button></form></>:<section className="ss-phone-review">
 <div className="toolbar"><button disabled={busy} onClick={()=>{resetReview();E('');N('')}}>Scan next household</button><button disabled={busy||!!connectionError} onClick={()=>void refreshReview()}>Refresh household</button></div>
 {busy&&!review?<p role="status">Verifying household and accommodation...</p>:null}
 {review&&<><div className={'ss-phone-result '+(review.valid?'ss-phone-verified':'')}><ShieldCheck size={24}/><div><strong>{review.valid?'Household verified':'Barcode not verified'}</strong><p>{review.full_name??review.message}</p></div></div>
 {review.valid&&review.mode==='members'?<><h2>Household attendance selection</h2><div className="ss-phone-counts"><div><small>Registered</small><strong>{review.group_size}</strong></div><div><small>Selected members</small><strong>{selected.length}</strong></div><div><small>Not yet arrived</small><strong>{review.members?.filter(m=>!m.arrived_at).length??0}</strong></div></div><p className="muted">Confirmed present: {review.members?.filter(m=>!!m.arrived_at&&!m.departed_at).length??0}. Select only members eligible for the chosen action.</p><div className="ss-admin-attendance-tabs">{(['arrival','departure','reentry'] as const).map(a=><button key={a} type="button" aria-pressed={action===a} disabled={busy||!review.members?.some(m=>eligible(m,a))||!scannerCanRecord(scannerILPMode,review,a)} onClick={()=>{Action(a);Sel([]);Reason('');Done(false)}}>{actionLabel[a]}</button>)}</div>
 {review.members?.map(m=><label className="ss-phone-member" key={m.person_id}><input type="checkbox" checked={selected.includes(m.person_id)} disabled={busy||!eligible(m,action)||!scannerCanRecord(scannerILPMode,review,action)} onChange={e=>Sel(old=>e.target.checked?[...old,m.person_id]:old.filter(id=>id!==m.person_id))}/><span><strong>{m.full_name}</strong><small>{m.relationship}</small><small>Time in: {attendanceTime(m.arrived_at)}</small><small>Time out: {attendanceTime(m.departed_at)}</small></span><small className={m.arrived_at&&!m.departed_at?'ss-phone-present':''}>{m.departed_at?'Checked out':m.arrived_at?'Checked in':selected.includes(m.person_id)?'Selected':'Not arrived'}</small></label>)}
 <div className="ss-phone-allocation"><MapPin size={20}/><div><strong>{review.reserved_capacity?review.space_name??'Existing household reservation':'Accommodation pending'}</strong><p>{review.reserved_capacity?review.reserved_capacity+' reserved slots. New arrivals use existing reservation.':busy?'Processing ILP request...':usesILPReview(scannerILPMode,review)?(scannerILPMode==='blocked'?'ILP connection unavailable.':'ILP evaluates accommodation after confirmation.'):'Recommendation unavailable. Refresh household.'}</p></div></div>
 {explained===allocationKey(review)&&<WhyThisSpace size={review.group_size!}/>}
 {complete&&<p className="success-note"><CheckCircle2 size={18}/> Attendance saved. {review.recorded_count} member record(s) confirmed.</p>}
 {action==='departure'&&<label>Temporary check-out reason<textarea maxLength={500} value={reason} disabled={busy} onChange={e=>Reason(e.target.value)}/></label>}<button type="button" className="primary ss-phone-confirm" disabled={busy||!!error||!!connectionError||!selected.length||!scannerCanRecord(scannerILPMode,review,action)||(action==='departure'&&!reason.trim())} onClick={()=>void record()}>Confirm {actionLabel[action]} — {selected.length} person(s){review.reserved_capacity===0?" & assign accommodation":""}</button>
 <p className="muted">Check-out is temporary and does not release reserved accommodation. Permanent release, readmission and reconciliation remain staff-managed in the admin system.</p></>:<p className="notice">{review.message} {review.valid?'Split households are handled below. Other cases continue on the admin system.':''}</p>}{review.valid&&review.mode==='blocked'&&<ManagedStageScanner scanned={barcode}/>}</>}
 </section>}<h2>Session scan history ({rows.length}/100)</h2>{!rows.length&&<p className="muted">No captures yet.</p>}{rows.map(r=><article className="ss-mobile-scan-row" key={r.id}><strong>{r.name??'Unverified barcode'}</strong><span>{scannerTime(r.captured_at)}</span><small>{r.valid?'Verified barcode capture':'Unverified barcode capture'}</small></article>)}</>}</>}</section></main>
}
createRoot(document.getElementById('root')!).render(<><ActionDialogHost/><StaffScanner/></>);
