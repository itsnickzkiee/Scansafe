import {backend} from './supabase';
import {notificationStageEnabled,assertNotificationOwner} from './notificationStage';
import {notificationStageAllowed} from './notificationStagePolicy';
// Production publication is transactional; dispatch is independently gated server-side.
export const liveProduction=()=>{try{const u=new URL(import.meta.env.VITE_SUPABASE_URL??'');return u.origin==='https://qsqcicxryimijulkcgkq.supabase.co'&&u.pathname==='/'&&!u.username&&!u.password&&!u.search&&!u.hash}catch{return false}};
export const smsPreviewEnabled=()=>liveProduction()||notificationStageEnabled()||notificationStageAllowed(import.meta.env.VITE_SCANSAFE_SMS_PREVIEW_ONLY,import.meta.env.VITE_SUPABASE_URL,import.meta.env.VITE_SCANSAFE_NOTIFICATION_STAGE_URL,import.meta.env.DEV,import.meta.env.MODE==='sms-preview');
export const smsPublishEnabled=()=>liveProduction()||import.meta.env.VITE_SCANSAFE_SMS_PREVIEW_ONLY!=='true'&&import.meta.env.MODE!=='sms-preview'&&notificationStageEnabled();
async function assertPreviewOwner(owner:string){if(!smsPreviewEnabled())throw Error('Recipient preview disabled.');const {data,error}=await backend().auth.getSession();if(error||!owner||data.session?.user.id!==owner)throw Error('Account changed; review again.')}
export type BroadcastScope='registered'|'approved'|'selected';
export type BroadcastDraft={title:string;body:string;level:'info'|'warning'|'urgent';category:'announcement'|'emergency'|'accommodation'|'system';scope:BroadcastScope;sms:string;sendSms:boolean;selectedIds?:number[]};
export const smsPrefix='ScanSafe: ';
export const validSms=(s:string)=>s.trim().length>=1&&s.trim().length<=150&&/^[A-Za-z0-9 .,!?;:()/'-]+$/.test(s.trim());
export function validBroadcast(d:BroadcastDraft){return !!d.title.trim()&&d.title.trim().length<=100&&!!d.body.trim()&&d.body.trim().length<=1500&&['info','warning','urgent'].includes(d.level)&&['announcement','emergency','accommodation','system'].includes(d.category)&&['registered','approved','selected'].includes(d.scope)&&(d.scope!=='selected'||!!d.selectedIds?.length&&d.selectedIds.length<=200&&new Set(d.selectedIds).size===d.selectedIds.length&&d.selectedIds.every(id=>Number.isSafeInteger(id)&&id>0))&&(d.category!=='emergency'||d.level==='urgent')&&(d.level!=='urgent'||d.sendSms&&d.scope==='registered')&&(!d.sendSms||validSms(d.sms))}
export type SmsRecipient={evacuee_id:number;full_name:string;eligible_numbers:number};
export async function listSmsRecipients(owner:string):Promise<SmsRecipient[]>{
 await assertPreviewOwner(owner);
 if(!liveProduction())throw Error('Specific recipient selection is available on the production SMS service.');
 const {data,error}=await backend().rpc('list_scansafe_sms_recipients');
 await assertPreviewOwner(owner);
 if(error||data?.owner_id!==owner||!Array.isArray(data.rows)||data.rows.some((r:SmsRecipient)=>!Number.isSafeInteger(r.evacuee_id)||r.evacuee_id<=0||typeof r.full_name!=='string'||!Number.isSafeInteger(r.eligible_numbers)||r.eligible_numbers<=0))throw Error('Eligible recipient list unavailable. No SMS sent.');
 return data.rows;
}
export function suggestedSms(body:string){const short=body.trim().replace(/\s+/g,' ');return validSms(short)?short:''}
export async function previewBroadcast(owner:string,scope:BroadcastScope,selectedIds:number[]=[]){
 await assertPreviewOwner(owner);
 if(scope==='selected'&&!liveProduction())throw Error('Specific recipient selection is not enabled in this environment.');
 const {data,error}=await backend().rpc(scope==='selected'?'review_scansafe_selected_sms':liveProduction()?'review_scansafe_announcement_sms':'stage_preview_scansafe_sms_broadcast',scope==='selected'?{p_ids:selectedIds}:{p_scope:scope});
 await assertPreviewOwner(owner);
 if(error||data?.owner_id!==owner||data.scope!==scope||data.limit!==200||!Number.isSafeInteger(data.eligible_numbers)||data.eligible_numbers<0)throw Error('Recipient preview unavailable. No announcement published.');
 if(liveProduction()&&(!/^[a-f0-9-]{36}$/i.test(data.review_token??'')||typeof data.dispatch_enabled!=='boolean'))throw Error('Production review ticket unavailable.');
 return {count:data.eligible_numbers as number,token:liveProduction()?data.review_token as string:crypto.randomUUID(),dispatchEnabled:liveProduction()?data.dispatch_enabled as boolean:null};
}
export async function publishBroadcast(owner:string,d:BroadcastDraft,count:number,token:string){
 if(!smsPublishEnabled()||!validBroadcast(d)||!Number.isSafeInteger(count)||count<0||count>200||(!d.sendSms&&count!==0)||!/^[a-f0-9-]{36}$/i.test(token))throw Error('Review an eligible preview first.');
 if(liveProduction()&&!d.sendSms)throw Error('Use the in-app-only composer when no SMS is requested.');
 if(liveProduction())await assertPreviewOwner(owner);else await assertNotificationOwner(owner);
 const args={p_token:token,p_title:d.title.trim(),p_body:d.body.trim(),p_level:d.level,p_category:d.category,p_sms:d.sendSms?d.sms.trim():null,p_expected:count};
 const {data,error}=await backend().rpc(liveProduction()?'publish_scansafe_announcement_sms':'stage_publish_scansafe_sms_broadcast',liveProduction()?args:{...args,p_scope:d.scope});
 if(liveProduction())await assertPreviewOwner(owner);else await assertNotificationOwner(owner);
 if(error){if(error.code==='40001')return {changed:true as const};throw Error('Publication not confirmed. Retry only this same reviewed request or inspect publication history.')}
 if(data?.owner_id!==owner||data.request_token!==token||data.queued_count!==count||!Number.isSafeInteger(data.notification_id)||data.notification_id<=0)throw Error('Publication receipt not confirmed. Do not create a new request.');
 return {changed:false as const,id:data.notification_id as number,count,dispatchEnabled:liveProduction()?data.dispatch_enabled===true:null};
}
