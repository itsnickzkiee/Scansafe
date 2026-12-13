import {useEffect,useRef,useState} from 'react';
import {Smartphone,ExternalLink,Copy} from 'lucide-react';
import {Card} from './UI';
import {mobileScanner,scannerTime,type ScannerCapture,type ScannerReply} from '../services/mobileScanner';
export function MobileScannerPairing({owner,disabled,onCode}:{owner:string;disabled:boolean;onCode:(code:string)=>void|Promise<void>}){
 const [pair,P]=useState<ScannerReply|null>(null),[rows,R]=useState<ScannerCapture[]>([]),[status,S]=useState('Not connected'),[error,E]=useState(''),[busy,B]=useState(false);const lock=useRef(false);
 const session=pair?.session_id;
 const appUrl=new URL('staff-scanner.html',window.location.href).href; const [copyStatus,SetCopyStatus]=useState('');
 const [snapshotSession,SetSnapshotSession]=useState<string>();
 const seen=useRef(new Map<string,Set<string>>());
 const initialized=useRef(new Set<string>());
 const autoKey=session?owner+':'+session:'';
 function delivered(){let ids=seen.current.get(autoKey);if(!ids){ids=new Set<string>();try{const stored=JSON.parse(sessionStorage.getItem('scansafe-mobile-reviewed:'+autoKey)??'[]');if(Array.isArray(stored))for(const id of stored)if(typeof id==='string')ids.add(id)}catch{/* in-memory fallback */}seen.current.set(autoKey,ids)}return ids}
 function markDelivered(id:string){const ids=delivered();ids.add(id);try{sessionStorage.setItem('scansafe-mobile-reviewed:'+autoKey,JSON.stringify([...ids]))}catch{/* in-memory fallback */}}
 useEffect(()=>{
  if(!autoKey||snapshotSession!==session||status!=='connected'||!rows.length)return;
  const ids=delivered();
  const captures=rows.filter(r=>!!r.barcode).slice().sort((a,b)=>Date.parse(a.captured_at)-Date.parse(b.captured_at)||a.id.localeCompare(b.id));
  if(!initialized.current.has(autoKey)){
   initialized.current.add(autoKey);
   // On entry, auto-open the latest capture only; earlier inbox entries remain manually reviewable.
   for(const row of captures.slice(0,-1))markDelivered(row.id);
  }
  if(disabled)return;
  const next=captures.find(r=>!ids.has(r.id));
  if(next?.barcode){markDelivered(next.id);void onCode(next.barcode)}
 },[autoKey,snapshotSession,session,status,rows,disabled,onCode]);
 useEffect(()=>{let alive=true;void mobileScanner(owner,'current').then(d=>{if(alive&&!lock.current&&d.session_id){P(old=>old??d);S(d.status)}}).catch(()=>{});return()=>{alive=false}},[owner]);
 useEffect(()=>{if(!session)return;let alive=true,running=false;const tick=async()=>{if(running||!alive)return;running=true;try{const d=await mobileScanner(owner,'desktop',{session});if(alive){S(d.status);R(d.rows??[]);SetSnapshotSession(session);if(d.status==='connected')P(x=>x?{...x,code:undefined}:x)}}catch{if(alive){S('Connection unavailable');R([])}}finally{running=false}};void tick();const t=setInterval(()=>void tick(),2500);return()=>{alive=false;clearInterval(t)}},[owner,session]);
 async function create(){if(lock.current)return;lock.current=true;B(true);E('');try{const d=await mobileScanner(owner,'create');if(d.status!=='waiting'||!d.session_id||!d.code)throw Error(d.status==='no_operation'?'Start an authorized active evacuation operation first.':'Pairing unavailable: '+d.status);P(d);R([]);S('waiting')}catch(e){E(e instanceof Error?e.message:'Pairing unavailable.')}finally{lock.current=false;B(false)}}
 async function disconnect(){if(!session||lock.current)return;lock.current=true;B(true);try{await mobileScanner(owner,'disconnect',{session});P(null);R([]);S('Disconnected');E('')}catch{E('Disconnection not confirmed. Reconnect and retry.')}finally{lock.current=false;B(false)}}
 return <Card title="Connect Mobile Scanner" action={<Smartphone size={20}/>}><p className="muted">Pair your authorized staff account on a phone. Both devices need internet, but can be on different networks. Mobile captures automatically open the next verification when the scanner is ready. Finish or clear the current review before the next capture. Attendance still requires staff confirmation.</p><div className="notice"><strong>ScanSafe Staff Scanner</strong><p className="muted">Installable web app · Online barcode scanning · Automatic web updates</p><a className="button primary" href={appUrl} target="_blank" rel="noopener noreferrer"><ExternalLink size={16}/> Open / Install Scanner App</a><button type="button" onClick={async()=>{try{await navigator.clipboard.writeText(appUrl);SetCopyStatus("Scanner link copied.")}catch{SetCopyStatus("Copy the link shown below.")}}}><Copy size={15}/> Copy phone link</button><p style={{overflowWrap:"anywhere"}}><a href={appUrl} target="_blank" rel="noopener noreferrer">{appUrl}</a></p>{copyStatus&&<p role="status">{copyStatus}</p>}<p className="muted">Open this link on your Android phone in Chrome or on iPhone in Safari, then install or add to Home Screen. Internet, camera permission and authorized staff pairing are required. Use this web app for household selection and attendance confirmation. The legacy APK v1.0 is not the updated scanner; do not use the old installer for this workflow.</p></div><p role="status"><strong>{status==='connected'?'Mobile scanner connected':status==='waiting'?'Waiting for mobile scanner':status}</strong></p>{error&&<p role="alert">{error}</p>}{pair?.code&&status==='waiting'&&<div className="notice"><small>One-time access code</small><h2 style={{letterSpacing:3}}>{pair.code}</h2><p>Expires {pair.pair_expires?scannerTime(pair.pair_expires):'in five minutes'}. Sign in on the phone using your own same authorized account.</p></div>}<div className="toolbar"><button type="button" className="primary" disabled={busy} onClick={()=>void create()}>{pair?'Generate new code':'Generate access code'}</button>{session&&<button type="button" disabled={busy} onClick={()=>void disconnect()}>Disconnect</button>}</div>{status==='connected'&&<><h3>Mobile scan inbox ({rows.length}/100)</h3>{!rows.length&&<p className="muted">No mobile captures yet.</p>}{rows.map(r=><div className="toolbar" key={r.id}><div><strong>{r.name??'Unverified barcode'}</strong><p className="muted">{scannerTime(r.captured_at)} · {r.valid?'Barcode verified at capture':'Not verified'}</p></div><button type="button" disabled={disabled||!r.barcode} onClick={()=>{if(r.barcode){markDelivered(r.id);void onCode(r.barcode)}}}>Review household</button></div>)}</>}</Card>
}
