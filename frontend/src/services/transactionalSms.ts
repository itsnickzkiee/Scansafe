import {backend} from './supabase';
export type TransactionalSmsState={viewer_id:string;evacuee_id:number;eligible:boolean;enabled:boolean;masked_number:string|null;request_id:number|null;notification_id:number|null;request_status:'pending'|'accepted'|'declined'|'expired'|'cancelled'|null;expires_at:string|null;can_request:boolean};
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
const id=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
async function call(name:string,args:Record<string,unknown>,expected:{evacuee?:number;notice?:number}={}):Promise<TransactionalSmsState>{
 const uid=await viewer(),{data:d,error}=await backend().rpc(name,args);
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.code==='40001'?'Request changed or expired. Refresh the notification.':error.message||'Consent not confirmed.');
 if(!d||d.viewer_id!==uid||!id(d.evacuee_id)||expected.evacuee!==undefined&&d.evacuee_id!==expected.evacuee||expected.notice!==undefined&&d.notification_id!==expected.notice||typeof d.eligible!=='boolean'||typeof d.enabled!=='boolean'||d.enabled&&!d.eligible||typeof d.can_request!=='boolean'||d.masked_number!==null&&(typeof d.masked_number!=='string'||!/^\*{7}[0-9]{4}$/.test(d.masked_number))||d.request_id!==null&&!id(d.request_id)||d.notification_id!==null&&!id(d.notification_id)||![null,'pending','accepted','declined','expired','cancelled'].includes(d.request_status)||d.expires_at!==null&&!Number.isFinite(Date.parse(d.expires_at)))throw Error('Consent response not verified.');
 return d;
}
export const readTransactionalSms=(evacuee?:number,notice?:number)=>call('get_scansafe_transactional_sms',{p_evacuee_id:evacuee??null,p_notice_id:notice??null},{evacuee,notice});
export const requestTransactionalSms=(id:number)=>call('request_scansafe_transactional_sms',{p_evacuee_id:id},{evacuee:id});
export const respondTransactionalSms=(notice:number,accept:boolean,confirmed:boolean)=>call('respond_scansafe_transactional_sms',{p_notice_id:notice,p_accept:accept,p_confirmed:confirmed},{notice});
export const setTransactionalSms=(enabled:boolean,confirmed:boolean)=>call('set_scansafe_transactional_sms',{p_enabled:enabled,p_confirmed:confirmed});
