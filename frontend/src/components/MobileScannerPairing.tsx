import {useEffect,useRef,useState} from 'react';
import {Smartphone,ExternalLink,Copy} from 'lucide-react';
import {Card} from './UI';
import {useScanReceiptSound} from '../hooks/useScanReceiptSound';
import {mobileScanner,scannerTime,type ScannerCapture,type ScannerReply} from '../services/mobileScanner';
export function MobileScannerPairing({owner,disabled,onCode}:{owner:string;disabled:boolean;onCode:(code:string)=>void|Promise<void>}){
 const [pair,P]=useState<ScannerReply|null>(null),[rows,R]=useState<ScannerCapture[]>([]),[status,S]=useState('Not connected'),[error,E]=useState(''),[busy,B]=useState(false);const lock=useRef(false);
 const session=pair?.session_id;
 const appUrl=new URL('staff-scanner.html',window.location.href).href; const [copyStatus,SetCopyStatus]=useState('');
 const [snapshotSession,SetSnapshotSession]=useState<string>();
 const seen=useRef(new Map<string,Set<string>>());
 const receiptSound=useScanReceiptSound(owner);
 const heard=useRef(new Map<string,Set<string>>());
 const autoKey=session?owner+':'+session:'';
 function delivered(){let ids=seen.current.get(autoKey);if(!ids){ids=new Set<string>();try{const stored=JSON.parse(sessionStorage.getItem('scansafe-mobile-reviewed:'+autoKey)??'[]');if(Array.isArray(stored))for(const id of stored)if(typeof id==='string')ids.add(id)}catch{/* in-memory fallback */}seen.current.set(autoKey,ids)}return ids}
 function markDelivered(id:string){const ids=delivered();ids.add(id);try{sessionStorage.setItem('scansafe-mobile-reviewed:'+autoKey,JSON.stringify([...ids]))}catch{/* in-memory fallback */}}
 useEffect(()=>{
  if(!autoKey||snapshotSession!==session||status!=='connected' )return;
  const ids=delivered();
  const captures=rows.filter(r=>!!r.barcode).slice().sort((a,b)=>Date.parse(a.captured_at)-Date.parse(b.captured_at)||a.id.localeCompare(b.id));
  // The first snapshot is a baseline, not a new arrival sound. Preserve all unseen captures in FIFO order.
  const prior=heard.current.get(autoKey);
  if(prior){if(captures.some(r=>!prior.has(r.id)))receiptSound.play();for(const r of captures)prior.add(r.id)}
  else heard.current.set(autoKey,new Set(captures.map(r=>r.id)));
  if(disabled)return;
  const next=captures.find(r=>!ids.has(r.id));
  if(next?.barcode){markDelivered(next.id);void onCode(next.barcode)}
 },[autoKey,snapshotSession,session,status,rows,disabled,onCode,receiptSound.play]);
 useEffect(()=>{let alive=true;void mobileScanner(owner,'current').then(d=>{if(alive&&!lock.current&&d.session_id){P(old=>old??d);S(d.status)}}).catch(()=>{});return()=>{alive=false}},[owner]);
 useEffect(()=>{if(!session)return;let alive=true,running=false;const tick=async()=>{if(running||!alive)return;running=true;try{const d=await mobileScanner(owner,'desktop',{session});if(alive){S(d.status);R(d.rows??[]);SetSnapshotSession(session);if(d.status==='connected')P(x=>x?{...x,code:undefined}:x)}}catch{if(alive){S('Connection unavailable');R([])}}finally{running=false}};void tick();const t=setInterval(()=>void tick(),2500);return()=>{alive=false;clearInterval(t)}},[owner,session]);
 async function create(){if(lock.current)return;lock.current=true;B(true);E('');try{const d=await mobileScanner(owner,'create');if(d.status!=='waiting'||!d.session_id||!d.code)throw Error(d.status==='no_operation'?'Start an authorized active evacuation operation first.':'Pairing unavailable: '+d.status);heard.current.set(owner+':'+d.session_id,new Set());P(d);R([]);S('waiting')}catch(e){E(e instanceof Error?e.message:'Pairing unavailable.')}finally{lock.current=false;B(false)}}
 async function disconnect(){if(!session||lock.current)return;lock.current=true;B(true);try{await mobileScanner(owner,'disconnect',{session});P(null);R([]);S('Disconnected');E('')}catch{E('Disconnection not confirmed. Reconnect and retry.')}finally{lock.current=false;B(false)}}
 return <Card title="Mobile scanner connection" action={<Smartphone size={20}/>}><div className="scanner-connection-state"><strong role="status">{status==='connected'&&<i className="live-dot"/>}{status==='connected'?'Scanner connected':status==='waiting'?'Awaiting pairing':status}</strong>{status==='connected'&&<small>Phone scans appear here automatically.</small>}<div><button type="button" onClick={()=>void receiptSound.enable()}>{receiptSound.ready?'Test sound':'Enable sound'}</button>{session&&<button type="button" disabled={busy} onClick={()=>void disconnect()}>Disconnect</button>}</div></div>{error&&<p role="alert">{error}</p>}{pair?.code&&status==='waiting'&&<div className="notice"><small>One-time access code</small><h2 style={{letterSpacing:3}}>{pair.code}</h2><p>Expires {pair.pair_expires?scannerTime(pair.pair_expires):'in five minutes'}. Sign in on the phone using your own same authorized account.</p></div>}{status!=='connected'&&<div className="toolbar"><button type="button" className="primary" disabled={busy} onClick={()=>void create()}>{pair?'Generate new code':'Generate access code'}</button></div>}{status==='connected'&&<><h3>Recent scans</h3><p className="muted">Finish the current review to open the next scan.</p><div className="scanner-capture-list">{!rows.length&&<p className="muted">No mobile captures yet.</p>}{rows.slice().sort((a,b)=>Date.parse(b.captured_at)-Date.parse(a.captured_at)||b.id.localeCompare(a.id)).map(r=><div className="scanner-capture-row" key={r.id}><div><strong>{r.name??'Unverified barcode'}</strong><p className="muted">{scannerTime(r.captured_at)} · {r.valid?'Barcode verified at capture':'Not verified'}</p><small>{r.barcode&&!delivered().has(r.id)?'Waiting for review':'Review available'}</small></div><button type="button" disabled={disabled||!r.barcode} onClick={()=>{if(r.barcode){markDelivered(r.id);void onCode(r.barcode)}}}>Review</button></div>)}</div></>}<details className="scanner-secondary-panel"><summary>Install scanner app</summary><div className="scanner-install"><p>Put the staff scanner on your phone.</p><div className="scanner-install-actions"><a className="button primary" href={appUrl} target="_blank" rel="noopener noreferrer"><ExternalLink size={16}/> Open scanner</a><button type="button" onClick={async()=>{try{await navigator.clipboard.writeText(appUrl);SetCopyStatus("Scanner link copied.")}catch{SetCopyStatus("Copy the link shown below.")}}}><Copy size={15}/> Copy link</button></div>{copyStatus&&<p role="status">{copyStatus}</p>}<ul><li><strong>Android</strong> Chrome menu, then Install app</li><li><strong>iPhone</strong> Safari Share, then Add to Home Screen</li></ul><small>Needs internet, camera access and your staff account.</small><a className="scanner-install-link" href={appUrl} target="_blank" rel="noopener noreferrer">{appUrl}</a></div></details></Card>
}
