import {backend} from './supabase';
import {notificationStageAllowed,parseDeliveryDashboard,dispatchAllowed,type DeliveryJob} from './notificationStagePolicy';
export const notificationStageEnabled=()=>notificationStageAllowed(import.meta.env.VITE_SCANSAFE_NOTIFICATION_STAGE,import.meta.env.VITE_SUPABASE_URL,import.meta.env.VITE_SCANSAFE_NOTIFICATION_STAGE_URL,import.meta.env.DEV,import.meta.env.MODE==='android');
export const productionPushEnabled=()=>import.meta.env.MODE==='android'&&import.meta.env.VITE_SCANSAFE_NATIVE_PUSH_ENABLED==='true'&&import.meta.env.VITE_SUPABASE_URL==='https://qsqcicxryimijulkcgkq.supabase.co';
export const pushEnrollmentEnabled=()=>productionPushEnabled()||notificationStageEnabled();
export async function assertPushOwner(owner:string){if(!pushEnrollmentEnabled())throw Error('Android push enrollment disabled.');const {data,error}=await backend().auth.getSession();if(error||!owner||data.session?.user.id!==owner)throw Error('Account changed; review again.')}
export async function assertNotificationOwner(owner:string){if(!notificationStageEnabled())throw Error('Staged notification integration disabled.');const {data,error}=await backend().auth.getSession();if(error||!owner||data.session?.user.id!==owner)throw Error('Account changed; review again.')}
export async function setPushConsent(owner:string,enabled:boolean,token:string|null,confirmed:boolean){
 await assertPushOwner(owner);
 if(enabled&&(!confirmed||!token||token.length<20||token.length>4096||/[\s\x00-\x1f\x7f]/.test(token)))throw Error('Valid device and explicit permission required.');
 const {data,error}=await backend().rpc(productionPushEnabled()?'set_scansafe_announcement_push_preference':'stage_set_scansafe_push_preference_v2',{p_owner:owner,p_token:enabled?token:null,p_enabled:enabled,p_confirmed:enabled&&confirmed});
 await assertPushOwner(owner);
 if(error||data?.viewer_id!==owner||data.enabled!==enabled||!Number.isSafeInteger(data.revision)||data.revision<0||(enabled&&data.revision===0))throw Error('Device preference not confirmed. Review before retrying.');
 return {enabled,revision:data.revision as number};
}
export async function readDeliveryJobs(owner:string){
 await assertNotificationOwner(owner);const sb=backend();
 const [sms,push]=await Promise.all([sb.rpc('get_scansafe_sms_dashboard'),sb.rpc('stage_get_scansafe_push_dashboard')]);
 await assertNotificationOwner(owner);
 if(sms.error||push.error)throw Error('Administrator delivery dashboard unavailable.');
 return [...parseDeliveryDashboard(sms.data,owner,'sms'),...parseDeliveryDashboard(push.data,owner,'push')];
}
export async function dispatchDelivery(owner:string,rows:DeliveryJob[],job:DeliveryJob,confirmed:boolean){
 await assertNotificationOwner(owner);if(!dispatchAllowed(rows,job,confirmed))throw Error('Review a current queued job.');
 const {data,error}=await backend().functions.invoke('scansafe-notification-dispatch',{body:{channel:job.channel,job_id:job.job_id,confirmed:true}});
 await assertNotificationOwner(owner);
 if(error||data?.job_id!==job.job_id||data.channel!==job.channel||!['uncertain','cancelled',job.channel==='sms'?'provider_queued':'provider_accepted'].includes(data.status))throw Error('Outcome not confirmed. Refresh and inspect; do not automatically resend.');
 return data.status as string;
}

export async function readPushConsent(owner:string){
 await assertPushOwner(owner);const {data,error}=await backend().rpc(productionPushEnabled()?'get_scansafe_announcement_push_preference':'stage_get_scansafe_push_preference');await assertPushOwner(owner);
 if(error||data?.viewer_id!==owner||typeof data.enabled!=='boolean'||!Number.isSafeInteger(data.revision)||data.revision<0)throw Error('Push preference unavailable.');
 return {enabled:data.enabled as boolean,revision:data.revision as number};
}