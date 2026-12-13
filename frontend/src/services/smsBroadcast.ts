import {backend} from './supabase';
import {notificationStageEnabled,assertNotificationOwner} from './notificationStage';
import {notificationStageAllowed} from './notificationStagePolicy';
// Existing ScanSafe project has the reviewed count-only migration. Sending gates remain unchanged.
const liveCountOnly=()=>{try{const u=new URL(import.meta.env.VITE_SUPABASE_URL??'');return u.origin==='https://qsqcicxryimijulkcgkq.supabase.co'&&u.pathname==='/'&&!u.username&&!u.password&&!u.search&&!u.hash}catch{return false}};
export const smsPreviewEnabled=()=>liveCountOnly()||notificationStageEnabled()||notificationStageAllowed(import.meta.env.VITE_SCANSAFE_SMS_PREVIEW_ONLY,import.meta.env.VITE_SUPABASE_URL,import.meta.env.VITE_SCANSAFE_NOTIFICATION_STAGE_URL,import.meta.env.DEV,import.meta.env.MODE==='sms-preview');
export const smsPublishEnabled=()=>!liveCountOnly()&&import.meta.env.VITE_SCANSAFE_SMS_PREVIEW_ONLY!=='true'&&import.meta.env.MODE!=='sms-preview'&&notificationStageEnabled();
async function assertPreviewOwner(owner:string){if(!smsPreviewEnabled())throw Error('Recipient preview disabled.');const {data,error}=await backend().auth.getSession();if(error||!owner||data.session?.user.id!==owner)throw Error('Account changed; review again.')}
export type BroadcastScope='registered'|'approved';
export type BroadcastDraft={title:string;body:string;level:'info'|'warning'|'urgent';category:'announcement'|'emergency'|'accommodation'|'system';scope:BroadcastScope;sms:string;sendSms:boolean};
export const smsPrefix='ScanSafe: ';
export const validSms=(s:string)=>s.trim().length>=1&&s.trim().length<=150&&/^[A-Za-z0-9 .,!?;:()/'-]+$/.test(s.trim());
export function validBroadcast(d:BroadcastDraft){return !!d.title.trim()&&d.title.trim().length<=100&&!!d.body.trim()&&d.body.trim().length<=1500&&['info','warning','urgent'].includes(d.level)&&['announcement','emergency','accommodation','system'].includes(d.category)&&['registered','approved'].includes(d.scope)&&(d.category!=='emergency'||d.level==='urgent')&&(d.level!=='urgent'||d.sendSms&&d.scope==='registered')&&(!d.sendSms||validSms(d.sms))}
export async function previewBroadcast(owner:string,scope:BroadcastScope){
 await assertPreviewOwner(owner);
 const {data,error}=await backend().rpc(liveCountOnly()?'preview_scansafe_household_sms_broadcast':'stage_preview_scansafe_sms_broadcast',{p_scope:scope});
 await assertPreviewOwner(owner);
 if(error||data?.owner_id!==owner||data.scope!==scope||data.limit!==200||!Number.isSafeInteger(data.eligible_numbers)||data.eligible_numbers<0)throw Error('Recipient preview unavailable. No announcement published.');
 return data.eligible_numbers as number;
}
export async function publishBroadcast(owner:string,d:BroadcastDraft,count:number,token:string){
 if(!smsPublishEnabled()||!validBroadcast(d)||!Number.isSafeInteger(count)||count<0||count>200||(!d.sendSms&&count!==0)||!/^[a-f0-9-]{36}$/i.test(token))throw Error('Review an eligible preview first.');
 await assertNotificationOwner(owner);
 const {data,error}=await backend().rpc('stage_publish_scansafe_sms_broadcast',{p_token:token,p_title:d.title.trim(),p_body:d.body.trim(),p_level:d.level,p_category:d.category,p_scope:d.scope,p_sms:d.sendSms?d.sms.trim():null,p_expected:count});
 await assertNotificationOwner(owner);
 if(error){if(error.code==='40001')return {changed:true as const};throw Error('Publication not confirmed. Retry only this same reviewed request or inspect publication history.')}
 if(data?.owner_id!==owner||data.request_token!==token||data.queued_count!==count||!Number.isSafeInteger(data.notification_id)||data.notification_id<=0)throw Error('Publication receipt not confirmed. Do not create a new request.');
 return {changed:false as const,id:data.notification_id as number,count};
}
