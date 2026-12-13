import {useCallback,useRef,useState} from 'react';
import {Badge,Card} from './UI';
import {useMapRead} from '../hooks/useMapRead';
import {confirmAction} from '../services/actionDialog';
import {notifySync} from '../services/syncSignals';
import {readTransactionalSms,requestTransactionalSms,respondTransactionalSms,setTransactionalSms,type TransactionalSmsState} from '../services/transactionalSms';
export const transactionalSmsConsentEnabled=import.meta.env.VITE_SCANSAFE_TRANSACTIONAL_SMS_CONSENT==='true';
const consentLabel=(d:TransactionalSmsState)=>d.enabled?'SMS Enabled':!d.eligible?'No eligible number':d.request_status==='pending'?'Pending Consent':d.request_status==='declined'?'Consent Declined':'SMS Disabled';
function useConsent(evacuee?:number,notice?:number){
 const loader=useCallback(()=>readTransactionalSms(evacuee,notice),[evacuee,notice]);
 const state=useMapRead(loader,5000,true,'preferences',true);
 const [busy,B]=useState(false),[err,E]=useState('');const lock=useRef(false);
 const d=state.error?null:state.data;
 async function run(fn:()=>Promise<TransactionalSmsState>){if(lock.current||state.error||!d)return;lock.current=true;B(true);E('');try{await fn();notifySync('preferences');notifySync('notices');state.refresh()}catch(e){E(e instanceof Error?e.message:'Consent not confirmed.');state.refresh()}finally{B(false);lock.current=false}}
 return {state,d,busy,err,run};
}
export function AdminTransactionalSms({evacueeId}:{evacueeId:number}){
 const {state,d,busy,err,run}=useConsent(evacueeId);
 async function request(){if(!d?.can_request||!await confirmAction('Send an in-app request for personal SMS consent? The resident must accept. No SMS is sent or enabled by this action.'))return;await run(()=>requestTransactionalSms(evacueeId))}
 return <div className="registration-review-block"><h4>Transactional SMS consent</h4><Badge value={d?consentLabel(d):'Consent status unavailable'}/><p className="muted">Separate from announcement broadcast preferences. Personal SMS is queued for supported events only when consent remains active. Gateway limits and delivery status still apply.</p>{d?.request_status==='pending'&&d.expires_at&&<p>Awaiting response until {new Date(d.expires_at).toLocaleString('en-PH',{timeZone:'Asia/Manila'})}.</p>}{d?.request_status==='declined'&&<p>The evacuee declined. A new request cannot be sent for 24 hours after decline.</p>}{d?.can_request&&<button type="button" className="primary" disabled={busy||state.loading} onClick={()=>void request()}>Request SMS Consent</button>}{(state.error||err)&&<p role="alert">{state.error||err}</p>}</div>;
}
export function TransactionalSmsNotice({noticeId,owner}:{noticeId:number;owner:string}){
 const {state,d,busy,err,run}=useConsent(undefined,noticeId);const [checked,C]=useState(false);
 const own=d?.viewer_id===owner&&d.notification_id===noticeId?d:null;
 async function answer(accept:boolean){if(!own||own.request_status!=='pending'||(accept&&!checked)||!await confirmAction(accept?'Allow personal SMS notifications on your current registered number? Broadcast preferences will not change.':'Decline this request? In-app notifications remain available.'))return;await run(()=>respondTransactionalSms(noticeId,accept,checked))}
 return <div className="notice"><h4>Personal SMS permission</h4>{own?<><p>Registered number: {own.masked_number??'Unavailable'}</p><Badge value={own.request_status??'Unavailable'}/>{own.request_status==='pending'&&<><p>Personal registration, household, accommodation and account notifications. No passwords or codes will be included. You can withdraw consent anytime; announcement settings remain separate.</p><label className="check"><input type="checkbox" checked={checked} disabled={busy} onChange={e=>C(e.target.checked)}/>I confirm I control or have permission to use this number and agree to personal SMS updates.</label><div className="scanner-form-actions"><button type="button" disabled={busy||state.loading} onClick={()=>void answer(false)}>Decline</button><button type="button" className="primary" disabled={busy||state.loading||!own.eligible||!checked} onClick={()=>void answer(true)}>Allow SMS</button></div></>}{own.request_status==='accepted'&&<p>Consent recorded. Your administrator has been notified.</p>}{own.request_status==='declined'&&<p>Consent declined. In-app updates remain available.</p>}</>:<p>{state.loading?'Checking request...':'Consent request unavailable.'}</p>}{(state.error||err)&&<p role="alert">{state.error||err}</p>}</div>;
}
export function TransactionalSmsPreferences({owner}:{owner:string}){
 const {state,d,busy,err,run}=useConsent();const [checked,C]=useState(false);
 const own=d?.viewer_id===owner?d:null;
 async function set(enabled:boolean){if(!own||enabled&&!checked||!await confirmAction(enabled?'Enable personal SMS consent for the registered number?':'Withdraw personal SMS consent? In-app and broadcast preferences are unchanged.'))return;await run(()=>setTransactionalSms(enabled,checked));C(false)}
 return <Card title="Transactional SMS preferences"><p className="muted">Personal account and shelter updates. Separate from announcement broadcasts. Personal notifications may be delayed or unavailable.</p>{own?<><p>{own.masked_number??'No eligible number'} / {consentLabel(own)}</p>{own.enabled?<button type="button" disabled={busy||state.loading} onClick={()=>void set(false)}>Disable personal SMS</button>:own.request_status==='pending'?<p>Open your consent request in Notifications to accept or decline.</p>:<><label className="check"><input type="checkbox" checked={checked} disabled={busy} onChange={e=>C(e.target.checked)}/>I confirm permission to use this number and agree to receive personal SMS notifications.</label><button type="button" className="primary" disabled={busy||state.loading||!own.eligible||!checked} onClick={()=>void set(true)}>Enable personal SMS</button></>}</>:<p>{state.loading?'Loading consent...':'Consent unavailable.'}</p>}{(state.error||err)&&<p role="alert">{state.error||err}</p>}</Card>;
}
