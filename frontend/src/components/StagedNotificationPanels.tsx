import {confirmAction} from '../services/actionDialog';
import {useCallback,useRef,useState} from 'react';
import {Card,Table} from './UI';
import {useMapRead} from '../hooks/useMapRead';
import {notificationStageEnabled,readDeliveryJobs,dispatchDelivery,readPushConsent} from '../services/notificationStage';
import {nativePushStageEnabled,enrollPush,disablePush} from '../services/nativePushStage';
import type {DeliveryJob} from '../services/notificationStagePolicy';
const format=(v:string)=>new Date(v).toLocaleString('en-PH',{timeZone:'Asia/Manila'});
const labels:Record<string,string>={queued:'Awaiting review',processing:'Processing',provider_queued:'Gateway accepted / queued',provider_accepted:'FCM accepted (not device receipt)',provider_pending:'Provider pending',network_sent:'Reported sent to network',failed:'Failed',refunded:'Refunded',uncertain:'Uncertain — do not automatically resend',cancelled:'Cancelled',expired:'Expired'};
export function StagedDeliveryPanel({owner,active=true}:{owner:string;active?:boolean}){return notificationStageEnabled()?<DeliveryPanel owner={owner} active={active}/>:null}
function DeliveryPanel({owner,active}:{owner:string;active:boolean}){
 const loader=useCallback(()=>readDeliveryJobs(owner),[owner]),state=useMapRead(loader,15000,active);
 const [busy,B]=useState(false),[blocked,K]=useState(false),[msg,M]=useState('');const lock=useRef(false);
 async function send(job:DeliveryJob){if(!state.data||state.error||state.loading||busy||blocked||lock.current)return;if(!(await confirmAction('Dispatch exactly one reviewed staging notification? Use consenting test accounts only.')))return;
 lock.current=true;B(true);M('');try{M('Recorded: '+(labels[await dispatchDelivery(owner,state.data,job,true)]??'Review outcome'))}catch{M('Dispatch not confirmed. Inspect provider and queue; do not resend automatically.')}finally{K(true);B(false);lock.current=false;state.refresh()}}
 return <Card title="Staged TextBee and FCM delivery" action={<button disabled={busy} onClick={()=>{K(false);M('');state.refresh()}}>Refresh / review</button>}>
 <p className="muted">Non-production only. Provider acceptance is not proof of handset delivery. Disabled provider flags prevent sends. One reviewed job at a time; no automatic retries.</p>
 {state.error&&<p role="alert">{state.error}</p>}{msg&&<p role="status">{msg}</p>}
 {state.data&&!state.error?<><Table headers={['Channel','Job','Notice','Status','Provider receipt','Expires','Action']} rows={state.data.map(j=>[j.channel.toUpperCase(),j.job_id,j.notification_id,labels[j.status]??j.status,j.provider_id??'Not recorded',format(j.expires_at),<button key={j.channel+j.job_id} disabled={busy||blocked||state.loading||j.status!=='queued'||Date.parse(j.expires_at)<=Date.now()} onClick={()=>void send(j)}>Review send</button>])}/>{!state.data.length&&<p>No queued notifications.</p>}</>:<p>{state.loading?'Loading delivery queue…':'Delivery queue unavailable.'}</p>}
 </Card>
}
export function StagedPushPreference({owner}:{owner:string}){return nativePushStageEnabled()?<PushPanel owner={owner}/>:null}
function PushPanel({owner}:{owner:string}){
 const loader=useCallback(()=>readPushConsent(owner),[owner]),state=useMapRead(loader,15000,true,'preferences',true);
 const [confirm,C]=useState(false),[busy,B]=useState(false),[msg,M]=useState('');const lock=useRef(false);
 async function change(enabled:boolean){if(lock.current||busy||state.loading||enabled&&!confirm)return;lock.current=true;B(true);M('');
 try{if(enabled)await enrollPush(owner,confirm);else await disablePush(owner);M(enabled?'Device enrollment confirmed. Delivery is not yet verified.':'Device preference disabled; local cleanup requested.');C(false)}catch(e){M(e instanceof Error?e.message:'Preference not confirmed.')}finally{lock.current=false;B(false);state.refresh()}}
 return <Card title="Background notifications (Android)" action={<button disabled={busy} onClick={state.refresh}>Refresh</button>}>
 <p>Allow generic announcement alerts on this device, including when the app is in the background. In-app notices remain available without push. Do not use a shared device without permission. No emergency response or delivery guarantee.</p>
 {state.error&&<p role="alert">{state.error}</p>}{msg&&<p role="status">{msg}</p>}
 <p>Account preference: {state.data&&!state.error?(state.data.enabled?'Enabled':'Disabled'):'Not confirmed'}</p>
 <label><input type="checkbox" checked={confirm} disabled={busy} onChange={e=>C(e.target.checked)}/> I agree to register this Android device for ScanSafe notifications.</label>
 <button className="primary" disabled={busy||state.loading||!!state.error||!confirm} onClick={()=>void change(true)}>Enable / refresh this device</button>
 <button disabled={busy||state.loading} onClick={()=>void change(false)}>Disable push</button>
 </Card>
}
