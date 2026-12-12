import {useRef,useState} from 'react';
import {backend} from '../services/supabase';
import {Card} from './UI';

type Result={code:string;algorithm:string;version:string;mode:string;hypothetical:true;writesEnabled:false;space:string|null;slotsWouldReserve:number;arrivalsWouldRecord:number;spacesEvaluated:number};
export function ILPTestMode({owner}:{owner:string}){
 const [open,O]=useState(false),[mode,M]=useState<'fictional'|'live'>('fictional'),[size,S]=useState(5),[arrivals,A]=useState(3),[accessible,X]=useState(false),[busy,B]=useState(false),[result,R]=useState<Result|null>(null),[error,E]=useState('');
 const lock=useRef(false);
 const clear=()=>{R(null);E('')};
 async function run(){
  if(lock.current||!navigator.onLine||!Number.isInteger(size)||size<1||size>50||!Number.isInteger(arrivals)||arrivals<1||arrivals>size)return;
  lock.current=true;B(true);clear();
  const controller=new AbortController();const timeout=window.setTimeout(()=>controller.abort(),25000);
  try{
   const {data,error}=await backend().auth.getSession();const session=data.session;
   if(error||!session||session.user.id!==owner)throw Error('Sign in again.');
   const res=await fetch('/api/ilp-test',{method:'POST',credentials:'same-origin',cache:'no-store',redirect:'error',signal:controller.signal,headers:{'Content-Type':'application/json','Authorization':'Bearer '+session.access_token},body:JSON.stringify({mode,size,arrivals,accessible})});
   const d=await res.json();
   const after=await backend().auth.getSession();
   if(after.error||after.data.session?.user.id!==owner)throw Error('Account changed. Reopen the scanner.');
   if(!res.ok)throw Error(d.code==='NO_RECONCILED_ACTIVE_OPERATION'?'Live capacity needs a reconciled active operation. Use fictional spaces instead.':'ILP test unavailable ('+String(d.code??res.status)+'). No changes made.');
   if(d.code!=='TEST_COMPLETE'||d.algorithm!=='ILP'||d.hypothetical!==true||d.writesEnabled!==false||d.mode!==mode||(d.space!==null&&typeof d.space!=='string')||d.slotsWouldReserve!==(d.space===null?0:size)||d.arrivalsWouldRecord!==(d.space===null?0:arrivals)||!Number.isInteger(d.spacesEvaluated))throw Error('Test result could not be verified.');
   R(d);
  }catch(e){E(e instanceof Error?e.message:'Test unavailable. No changes made.')}
  finally{window.clearTimeout(timeout);lock.current=false;B(false)}
 }
 return <Card title="ILP Test Mode" action={<button type="button" disabled={busy} onClick={()=>{O(!open);clear()}}>{open?'Close test':'Open test'}</button>}>
 <p className="muted">Administrator only · Read-only simulation. Existing scanner and GBEAA remain active. No reservations, attendance or resident records are changed.</p>
 {open&&<><div className="form-grid"><label>Capacity source<select value={mode} disabled={busy} onChange={e=>{M(e.target.value as 'fictional'|'live');clear()}}><option value="fictional">Fictional spaces (3 and 5 slots)</option><option value="live">Live reconciled capacity snapshot</option></select></label><label>Fictional household size<input type="number" min={1} max={50} value={size} disabled={busy} onChange={e=>{S(Number(e.target.value));clear()}}/></label><label>Fictional arrivals<input type="number" min={1} max={size} value={arrivals} disabled={busy} onChange={e=>{A(Number(e.target.value));clear()}}/></label><label className="check"><input type="checkbox" checked={accessible} disabled={busy} onChange={e=>{X(e.target.checked);clear()}}/> Accessibility required</label></div><button className="primary" type="button" disabled={busy||!Number.isInteger(size)||size<1||size>50||!Number.isInteger(arrivals)||arrivals<1||arrivals>size} onClick={()=>void run()}>{busy?'Evaluating…':'Run ILP simulation'}</button>{error&&<p role="alert">{error}</p>}{result&&<div className="notice" role="status"><strong>{result.space?'Hypothetical recommendation: '+result.space:'No suitable whole-household space'}</strong><p>Would reserve: {result.slotsWouldReserve} · Would record present: {result.arrivalsWouldRecord} · Spaces evaluated: {result.spacesEvaluated}</p><p>ILP {result.version} · Simulation only. Actual database unchanged.</p></div>}</>}
 </Card>
}