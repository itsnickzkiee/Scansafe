import {backend} from './supabase';
export type AccessRole='admin'|'staff'|'evacuee'|'suspended_staff';
export type AccessAction='enroll'|'suspend'|'reactivate';
export type AccessItem={account_id:string;full_name:string;role:AccessRole;revision:number};
export type AccessEvent={event_id:number;from_role:AccessRole;to_role:AccessRole;reason:string;created_at:string};
export type AccessPacket=AccessItem&{viewer_id:string;email:string|null;email_confirmed:boolean;last_sign_in_at:string|null;blocker:string|null;history:AccessEvent[]};
export type AccessDirectory={viewer_id:string;items:AccessItem[]};
const roles=['admin','staff','evacuee','suspended_staff'];
const integer=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
const uuid=(v:unknown)=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const date=(v:unknown)=>v===null||typeof v==='string'&&Number.isFinite(Date.parse(v));
const validItem=(x:AccessItem)=>!!x&&uuid(x.account_id)&&typeof x.full_name==='string'&&roles.includes(x.role)&&integer(x.revision);
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
async function rpc(name:string,args:Record<string,unknown>={}){const {data,error}=await backend().rpc(name,args);if(error)throw Error(error.code==='40001'?'Personnel access changed. Reopen review.':error.message??'Personnel request not confirmed.');return data}
function packet(d:AccessPacket,uid:string,account:string){
 if(!validItem(d)||d.viewer_id!==uid||d.account_id!==account||(d.email!==null&&typeof d.email!=='string')||typeof d.email_confirmed!=='boolean'||!date(d.last_sign_in_at)||(d.blocker!==null&&typeof d.blocker!=='string')||!Array.isArray(d.history)||d.history.some(e=>!e||!integer(e.event_id)||e.event_id<1||!roles.includes(e.from_role)||!roles.includes(e.to_role)||typeof e.reason!=='string'||!date(e.created_at)))throw Error('Personnel account response could not be verified.');
 return d;
}
export async function readAccessDirectory():Promise<AccessDirectory>{
 const uid=await viewer(),d=await rpc('get_scansafe_personnel_lifecycle');
 if(await viewer()!==uid||!d||d.viewer_id!==uid||!Array.isArray(d.items)||d.items.some((x:AccessItem)=>!validItem(x)||x.role==='evacuee')||new Set(d.items.map((x:AccessItem)=>x.account_id)).size!==d.items.length||!d.items.some((x:AccessItem)=>x.account_id===uid&&x.role==='admin'))throw Error('Personnel access directory could not be verified.');
 return d;
}
export async function readAccessAccount(account:string):Promise<AccessPacket>{
 const uid=await viewer(),id=account.trim().toLowerCase();if(!uuid(id))throw Error('Enter the exact Auth user UUID.');
 const d=await rpc('get_scansafe_personnel_account',{p_account:id});if(await viewer()!==uid)throw Error('Account changed.');return packet(d,uid,id);
}
export function actionFor(role:AccessRole):AccessAction|null{return role==='evacuee'?'enroll':role==='staff'?'suspend':role==='suspended_staff'?'reactivate':null}
export async function changeAccess(d:AccessPacket,action:AccessAction,email:string,reason:string,confirmed:boolean){
 const uid=await viewer(),expected=action==='suspend'?'suspended_staff':'staff';
 if(d.viewer_id!==uid||d.account_id===uid||d.blocker||actionFor(d.role)!==action||!confirmed||!reason.trim()||reason.trim().length>500||!integer(d.revision))throw Error('Review and explicitly confirm an eligible personnel action.');
 if(action==='enroll'&&(!d.email_confirmed||!d.email||email.trim().toLowerCase()!==d.email.toLowerCase()))throw Error('Confirm the dedicated verified Auth email.');
 const result=await rpc('change_scansafe_personnel_access',{p_account:d.account_id,p_expected_role:d.role,p_revision:d.revision,p_action:action,p_email:action==='enroll'?email.trim().toLowerCase():null,p_reason:reason.trim(),p_confirmed:true});
 if(await viewer()!==uid)throw Error('Account changed.');
 const next=packet(result,uid,d.account_id);
 if(next.role!==expected||next.revision<=d.revision||!next.history.some(e=>e.event_id===next.revision&&e.from_role===d.role&&e.to_role===expected))throw Error('Access change not confirmed. Reopen review.');
 return next;
}

