import {backend} from './supabase';
export type SmsPreference={viewer_id:string;eligible:boolean;masked_number:string|null;enabled:boolean};
export type SmsJob={sms_id:number;notification_id:number;kind:'checkin'|'checkout'|'readmission'|'closure'|'delivery'|'provided'|'unavailable'|'need_cancelled'|'broadcast'|'registration'|'correction'|'approval'|'accommodation'|'pickup'|'urgent';status:string;created_at:string;expires_at:string;updated_at:string;provider_id:string|null;delivery_provider?:'textbee'|'semaphore'|null};
export type SmsSummary={total:number;counts:Record<string,number>;as_of:string;textbee_receipt_record_updated_at:string|null;semaphore_receipt_record_updated_at:string|null};
export type SmsDashboard={viewer_id:string;jobs:SmsJob[];summary?:SmsSummary};
export const smsKinds=['checkin','checkout','readmission','closure','delivery','provided','unavailable','need_cancelled','broadcast','registration','correction','approval','accommodation','pickup','urgent'];
export const smsStatuses=['queued','processing','provider_queued','provider_pending','network_sent','failed','refunded','uncertain','cancelled','expired'];
const id=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const time=(v:unknown)=>typeof v==='string'&&Number.isFinite(Date.parse(v));
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
async function rpc(n:string,p:Record<string,unknown>={}){const {data,error}=await backend().rpc(n,p);if(error||!data)throw Error(error?.message??'SMS request not confirmed.');return data}
function preferenceOK(d:SmsPreference,uid:string){return d?.viewer_id===uid&&typeof d.eligible==='boolean'&&typeof d.enabled==='boolean'&&(!d.enabled||d.eligible)&&(d.eligible?typeof d.masked_number==='string'&&/^\*{7}[0-9]{4}$/.test(d.masked_number):d.masked_number===null)}
export async function readSmsPreference():Promise<SmsPreference>{
 const uid=await viewer(),d=await rpc('get_scansafe_sms_preference');
 if(await viewer()!==uid||!preferenceOK(d,uid))throw Error('SMS preference could not be confirmed.');
 return d;
}
export async function setSmsPreference(p:SmsPreference,enabled:boolean,confirmed:boolean){
 const uid=await viewer();if(uid!==p.viewer_id||enabled&&(!p.eligible||!confirmed))throw Error('Confirm the registered representative number first.');
 const d=await rpc('set_scansafe_sms_preference',{p_enabled:enabled,p_confirmed:confirmed});
 if(await viewer()!==uid||!preferenceOK(d,uid)||d.enabled!==enabled)throw Error('SMS preference not confirmed. Refresh.');
 return d as SmsPreference;
}
export type RegistrationSmsReview={viewer_id:string;evacuee_id:number;eligible:boolean;enabled:boolean};
export async function readRegistrationSmsReview(id:number):Promise<RegistrationSmsReview>{const uid=await viewer(),d=await rpc('get_scansafe_registration_sms_review',{p_evacuee_id:id});if(await viewer()!==uid||d.viewer_id!==uid||d.evacuee_id!==id||typeof d.eligible!=='boolean'||typeof d.enabled!=='boolean'||d.enabled&&!d.eligible)throw Error('SMS preference unavailable.');return d}
export async function readSmsDashboard():Promise<SmsDashboard>{
 const uid=await viewer(),d=await rpc('get_scansafe_sms_dashboard');
 if(await viewer()!==uid||d.viewer_id!==uid||!Array.isArray(d.jobs)||d.jobs.length>100||new Set(d.jobs.map((j:SmsJob)=>j?.sms_id)).size!==d.jobs.length||d.jobs.some((j:SmsJob)=>!j||!id(j.sms_id)||!id(j.notification_id)||!smsKinds.includes(j.kind)||!smsStatuses.includes(j.status)||!time(j.created_at)||!time(j.expires_at)||!time(j.updated_at)||(j.provider_id!==null&&!(typeof j.provider_id==='string'&&/^(?:[0-9]{1,30}|[a-fA-F0-9]{24})$/.test(j.provider_id)))))throw Error('SMS queue could not be confirmed.');
 if(d.jobs.some((j:SmsJob)=>j.delivery_provider!==undefined&&j.delivery_provider!==null&&!['textbee','semaphore'].includes(j.delivery_provider)))throw Error('Invalid SMS provider record.');
 if(d.summary!==undefined){const s=d.summary;if(!s||!Number.isSafeInteger(s.total)||s.total<d.jobs.length||!s.counts||typeof s.counts!=='object'||Array.isArray(s.counts)||Object.entries(s.counts).some(([k,v])=>!smsStatuses.includes(k)||!Number.isSafeInteger(v)||Number(v)<0)||Object.values(s.counts).reduce((n:number,v)=>n+Number(v),0)!==s.total||!time(s.as_of)||![s.textbee_receipt_record_updated_at,s.semaphore_receipt_record_updated_at].every(v=>v===null||time(v)))throw Error('SMS summary could not be confirmed.');}
 return d;
}
export async function dispatchSms(d:SmsDashboard,j:SmsJob,confirmed:boolean){
 const uid=await viewer();
 if(d.viewer_id!==uid||!confirmed||j.status!=='queued'||Date.parse(j.expires_at)<=Date.now()||!d.jobs.some(x=>x.sms_id===j.sms_id&&x.status==='queued'&&x.expires_at===j.expires_at))throw Error('Select a current queued message and confirm sending.');
 const {data,error}=await backend().functions.invoke('scansafe-sms-dispatch',{body:{sms_id:j.sms_id,confirmed:true}});
 if(error)throw Error('SMS dispatch not confirmed. Provider may be disabled, or the request may have been interrupted. Refresh and inspect the queue before another action.');
 if(await viewer()!==uid||data?.sms_id!==j.sms_id||!['provider_queued','provider_pending','network_sent','failed','refunded','uncertain','cancelled'].includes(data.status))throw Error('SMS outcome not confirmed. Refresh; do not automatically resend.');
 return data as {sms_id:number;status:string};
}

