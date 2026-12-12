import {ILPTestMode} from './components/ILPTestMode';
import {useEffect,useRef,useState,type FormEvent} from 'react';
import {createRoot} from 'react-dom/client';
import {ScanBarcode,Smartphone,ShieldCheck,MapPin,CheckCircle2} from 'lucide-react';
import {BarcodeCamera} from './components/BarcodeCamera';
import {Brand} from './components/UI';
import {backend,readProfile,type Profile} from './services/supabase';
import {mobileScanner,scannerTime,type ScannerCapture,type ScannerReply} from './services/mobileScanner';
import {lookupHousehold,type HouseholdLookup} from './services/householdAttendance';
import {readScannerAllocation,scannerArrivalAllowed,type ScannerAllocation} from './services/scannerAllocation';
import {scannerILPMode,recordScannerAttendance} from './services/ilpScanner';
import {usesILPReview,scannerCanRecord} from './services/ilpScannerRouting';
import './styles.css';
import './pages/modules/admin-refine.css';
import './mobileScanner.css';
type InstallPrompt = Event & {prompt:()=>Promise<void>;userChoice:Promise<{outcome:string}>};
function ScannerInstall({busy}:{busy:boolean}){
 const [prompt,SetPrompt]=useState<InstallPrompt|null>(null);
 const [installed,SetInstalled]=useState(false);
 const [notice,SetNotice]=useState('');
 useEffect(()=>{
  if(!location.pathname.endsWith('/staff-scanner.html'))return;
  const standalone=window.matchMedia('(display-mode: standalone)');
  const sync=()=>SetInstalled(standalone.matches||(navigator as Navigator&{standalone?:boolean}).standalone===true);
  sync();
  const before=(e:Event)=>{e.preventDefault();SetPrompt(e as InstallPrompt)};
  const done=()=>{SetInstalled(true);SetPrompt(null)};
  window.addEventListener('beforeinstallprompt',before);window.addEventListener('appinstalled',done);standalone.addEventListener('change',sync);
  if('serviceWorker' in navigator)void navigator.serviceWorker.register('./service-worker.js').catch(()=>{});
  return()=>{window.removeEventListener('beforeinstallprompt',before);window.removeEventListener('appinstalled',done);standalone.removeEventListener('change',sync)};
 },[]);
 if(!location.pathname.endsWith('/staff-scanner.html'))return null;
 return <section className="ss-phone-install"><strong>{installed?'Scanner web app installed':'Install ScanSafe Staff Scanner'}</strong><p>{installed?'Open from your home screen. Reopen or refresh online to receive new deployments.':'Install once and reopen online for the latest version. In Chrome use Install app or Add to Home screen; in Safari use Share > Add to Home Screen.'}</p>{!installed&&prompt&&<button className="primary" onClick={async()=>{try{await prompt.prompt();const result=await prompt.userChoice;SetNotice(result.outcome==='accepted'?'Installation requested.':'Installation dismissed.');SetPrompt(null)}catch{SetNotice('Use your browser menu to install.')}}}>Install Scanner App</button>}{notice&&<p role="status">{notice}</p>}<button type="button" disabled={busy} onClick={()=>location.reload()}>Refresh to latest version</button></section>
}
function StaffScanner(){
 const [profile,P]=useState<Profile|null>(null),[email,M]=useState(''),[password,W]=useState(''),[pairCode,C]=useState(''),[pair,Q]=useState<ScannerReply|null>(null),[rows,R]=useState<ScannerCapture[]>([]),[error,E]=useState(''),[notice,N]=useState(''),[busy,B]=useState(false),[ready,T]=useState(false);const lock=useRef(false);
 const [review,V]=useState<HouseholdLookup|null>(null),[barcode,Code]=useState(''),[selected,Sel]=useState<string[]>([]),[allocation,A]=useState<ScannerAllocation|null>(null),[complete,Done]=useState(false),[connectionError,CE]=useState('');
 function resetReview(){V(null);Code('');Sel([]);A(null);Done(false)}
 useEffect(()=>{let alive=true;const sb=backend();const load=async()=>{try{const {data}=await sb.auth.getSession();if(!alive)return;if(!data.session){P(null);Q(null);R([]);return}const p=await readProfile(data.session.user.id);if(!alive)return;if(!['admin','staff'].includes(p.role)){P(null);E('Authorized staff accounts only.');await sb.auth.signOut({scope:'local'});return}P(p)}catch{if(alive)E('Unable to verify staff access.')}finally{if(alive)T(true)}};void load();const {data:{subscription}}=sb.auth.onAuthStateChange((_e,s)=>{if(!s){P(null);Q(null);R([]);resetReview()}});return()=>{alive=false;subscription.unsubscribe()}},[]);
 const session=pair?.session_id,token=pair?.token,owner=profile?.id;
 useEffect(()=>{if(!session||!token||!owner)return;let alive=true,running=false;const tick=async()=>{if(running||!alive)return;running=true;try{const d=await mobileScanner(owner,'mobile',{session,token});if(!alive)return;if(d.status!=='connected'){Q(null);R([]);resetReview();N('Pairing ended. Generate a new access code.')}else{R(d.rows??[]);CE('')}}catch{if(alive){CE('Connection unavailable. No offline mobile submission.');R([])}}finally{running=false}};void tick();const t=setInterval(()=>void tick(),2500);return()=>{alive=false;clearInterval(t)}},[owner,session,token]);
 async function signIn(e:FormEvent){e.preventDefault();if(lock.current)return;lock.current=true;B(true);E('');try{const {data,error}=await backend().auth.signInWithPassword({email:email.trim(),password});if(error||!data.user)throw Error('Sign in failed.');const p=await readProfile(data.user.id);if(!['admin','staff'].includes(p.role)){await backend().auth.signOut({scope:'local'});throw Error('Authorized staff accounts only.')}P(p);W('')}catch(e){E(e instanceof Error?e.message:'Sign in failed.')}finally{lock.current=false;B(false)}}
 async function connect(e:FormEvent){e.preventDefault();if(!owner||lock.current)return;lock.current=true;B(true);E('');N('');try{const d=await mobileScanner(owner,'pair',{code:pairCode.trim().toUpperCase()});if(d.status!=='connected'||!d.session_id||!d.token)throw Error(d.status==='rate_limited'?'Too many attempts. Try again in one minute.':'Code invalid, used, expired, or belongs to a different account.');Q(d);C('')}catch(e){E(e instanceof Error?e.message:'Pairing failed.')}finally{lock.current=false;B(false)}}
 async function loadReview(code:string){
  if(!owner)throw Error('Sign in again.');
  const packet=await lookupHousehold(code);
  if(packet.viewer_id!==owner)throw Error('Account changed.');
  V(packet);Sel([]);A(null);Done(false);
  if(scannerILPMode==='legacy'&&packet.valid&&packet.mode==='members'&&packet.reserved_capacity===0)A(await readScannerAllocation(packet));
 }
 async function capture(code:string){
  if(!owner||!session||!token||lock.current||!navigator.onLine)return;
  lock.current=true;B(true);E('');N('');resetReview();Code(code.trim());
  try{
   const d=await mobileScanner(owner,'capture',{session,token,code,request:crypto.randomUUID()});
   if(!['captured','duplicate'].includes(d.status))throw Error('Capture not accepted: '+d.status);
   await loadReview(code);
   N('Household lookup complete; select physically present members and confirm below.');
   const h=await mobileScanner(owner,'mobile',{session,token});if(h.status==='connected')R(h.rows??[]);else{Q(null);resetReview();N('Pairing ended. Generate a new access code.')}
  }catch(e){E(e instanceof Error?e.message:'Capture not confirmed.')}finally{lock.current=false;B(false)}
 }
 async function refreshReview(){
  if(!owner||!session||!token||!barcode||lock.current||!navigator.onLine)return;
  lock.current=true;B(true);E('');N('');V(null);Sel([]);A(null);Done(false);
  try{const h=await mobileScanner(owner,'mobile',{session,token});if(h.status!=='connected')throw Error('Pairing ended. Reconnect the scanner.');await loadReview(barcode)}
  catch(e){E(e instanceof Error?e.message:'Unable to refresh household.')}finally{lock.current=false;B(false)}
 }
 async function record(){
  if(!owner||!session||!token||!review||!barcode||!selected.length||lock.current||!navigator.onLine||connectionError||error||!scannerCanRecord(scannerILPMode,review,scannerArrivalAllowed(review,allocation),'arrival'))return;
  if(!window.confirm('Confirm arrival of '+selected.length+' physically present member(s)? '+(scannerILPMode==='legacy'?'GBEAA':'ILP')+' will allocate accommodation if required.'))return;
  lock.current=true;B(true);E('');N('');
  try{
   const h=await mobileScanner(owner,'mobile',{session,token});if(h.status!=='connected')throw Error('Pairing ended. Reconnect the scanner.');
   const d=await recordScannerAttendance(barcode,review,selected);
   V(d);Sel([]);A(null);Done(true);N(d.recorded_count+' arrival(s) confirmed. Attendance and accommodation saved.');
  }catch(e){V(null);Sel([]);A(null);Done(false);E((e instanceof Error?e.message:'Arrival not confirmed.')+' Refresh household before retrying.')}finally{lock.current=false;B(false)}
 }
 async function exit(){if(lock.current)return;lock.current=true;B(true);try{if(owner&&session)await mobileScanner(owner,'disconnect',{session});await backend().auth.signOut({scope:'local'});P(null);Q(null);R([]);N('');resetReview();CE('')}catch{E('Disconnect not confirmed. Reconnect and retry.')}finally{lock.current=false;B(false)}}
 return <main className="ss-mobile-scanner"><header><Brand/><span>STAFF SCANNER · {location.pathname.endsWith("/staff-scanner.html")?"WEB 1.2":"NATIVE 1.1"}</span></header><ScannerInstall busy={busy||!!barcode}/><section className="panel"><h1><ScanBarcode/> Mobile Scanner</h1><p className="muted">Authorized personnel only. Scan a household, select physically present members, and confirm arrivals. {scannerILPMode==="legacy"?"GBEAA assigns accommodation automatically when eligible.":"ILP staging workflow; live activation disabled."}</p>{connectionError&&<p role="alert" className="notice">{connectionError}</p>}{error&&<p role="alert" className="notice">{error}</p>}{notice&&<p role="status" className="notice">{notice}</p>}{!ready?<p>Checking account...</p>:!profile?<form onSubmit={signIn}><label>Staff email<input type="email" value={email} onChange={e=>M(e.target.value)} autoComplete="username" required/></label><label>Password<input type="password" value={password} onChange={e=>W(e.target.value)} autoComplete="current-password" required/></label><button className="primary" disabled={busy}>Sign in</button></form>:<><div className="toolbar"><strong>{profile.full_name}</strong><button disabled={busy} onClick={()=>void exit()}>Disconnect & sign out</button></div>{profile.role==="admin"&&location.pathname.endsWith("/staff-scanner.html")&&<ILPTestMode owner={profile.id}/>}{!pair?<form onSubmit={connect}><h2><Smartphone size={20}/> Pair to desktop</h2><label>One-time access code<input value={pairCode} onChange={e=>C(e.target.value.toUpperCase())} maxLength={12} autoComplete="off" autoCapitalize="characters" placeholder="12-character code" required/></label><button className="primary" disabled={busy||! /^[A-F0-9]{12}$/.test(pairCode)}>Connect scanner</button></form>:<><p><ShieldCheck size={18}/> Paired to your ScanSafe desktop session</p>{!barcode?<BarcodeCamera disabled={busy||!navigator.onLine||!!connectionError} onCode={capture}/>:<section className="ss-phone-review">
 <div className="toolbar"><button disabled={busy} onClick={()=>{resetReview();E('');N('')}}>Scan next household</button><button disabled={busy||!!connectionError} onClick={()=>void refreshReview()}>Refresh household</button></div>
 {busy&&!review?<p role="status">Verifying household and accommodation...</p>:null}
 {review&&<><div className={'ss-phone-result '+(review.valid?'ss-phone-verified':'')}><ShieldCheck size={24}/><div><strong>{review.valid?'Household verified':'Barcode not verified'}</strong><p>{review.full_name??review.message}</p></div></div>
 {review.valid&&review.mode==='members'?<><h2>Household attendance selection</h2><div className="ss-phone-counts"><div><small>Registered</small><strong>{review.group_size}</strong></div><div><small>Selected arrivals</small><strong>{selected.length}</strong></div><div><small>Not yet arrived</small><strong>{review.members?.filter(m=>!m.arrived_at).length??0}</strong></div></div><p className="muted">Confirmed present: {review.members?.filter(m=>!!m.arrived_at&&!m.departed_at).length??0}. Select only members physically present who have never checked in.</p>
 {review.members?.map(m=><label className="ss-phone-member" key={m.person_id}><input type="checkbox" checked={selected.includes(m.person_id)||!!m.arrived_at&&!m.departed_at} disabled={busy||!!m.arrived_at} onChange={e=>Sel(old=>e.target.checked?[...old,m.person_id]:old.filter(id=>id!==m.person_id))}/><span><strong>{m.full_name}</strong><small>{m.relationship}</small></span><small className={m.arrived_at&&!m.departed_at?'ss-phone-present':''}>{m.departed_at?'Departed':m.arrived_at?'Checked in':selected.includes(m.person_id)?'Selected':'Not arrived'}</small></label>)}
 <div className="ss-phone-allocation"><MapPin size={20}/><div><strong>{review.reserved_capacity?review.space_name??'Existing household reservation':allocation?.kind==='whole'?allocation.spaceName:'Accommodation pending'}</strong><p>{review.reserved_capacity?review.reserved_capacity+' reserved slots. New arrivals use existing reservation.':allocation?.kind==='whole'?'GBEAA recommendation; live capacity is rechecked at confirmation.':allocation?.kind==='no_whole_space'?'No suitable whole-household space. Refer to admin for split accommodation or other authorized assistance.':busy?(scannerILPMode==='legacy'?'Checking GBEAA...':'Processing ILP request...'):usesILPReview(scannerILPMode,review)?(scannerILPMode==='blocked'?'Staging connection unavailable.':'ILP evaluates accommodation after confirmation.'):'Recommendation unavailable. Refresh household.'}</p></div></div>
 {complete&&<p className="success-note"><CheckCircle2 size={18}/> Check-in successful. {review.recorded_count} arrival(s) recorded.</p>}
 <button type="button" className="primary ss-phone-confirm" disabled={busy||!!error||!!connectionError||!selected.length||!scannerCanRecord(scannerILPMode,review,scannerArrivalAllowed(review,allocation),'arrival')} onClick={()=>void record()}>Confirm arrival — {selected.length} person(s){review.reserved_capacity===0?" & assign accommodation":""}</button>
 <p className="muted">Departures, re-entry, readmission and legacy household processing remain available on the admin system.</p></>:<p className="notice">{review.message} {review.valid?'Continue this workflow on the admin system.':''}</p>}</>}
 </section>}<h2>Session scan history ({rows.length}/100)</h2>{!rows.length&&<p className="muted">No captures yet.</p>}{rows.map(r=><article className="ss-mobile-scan-row" key={r.id}><strong>{r.name??'Unverified barcode'}</strong><span>{scannerTime(r.captured_at)}</span><small>{r.valid?'Verified barcode capture':'Unverified barcode capture'}</small></article>)}</>}</>}</section></main>
}
createRoot(document.getElementById('root')!).render(<StaffScanner/>);
