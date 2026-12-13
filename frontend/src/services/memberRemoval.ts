import {backend} from './supabase';
import type {AddStatus} from './memberAddition';
export type RemoveOption={person_id:string;full_name:string;relationship:string};
export type RemoveRequest={request_id:number;evacuee_id:number;roster_revision:number;person_id:string;member_name:string;reason:string;status:AddStatus;version:number;created_at:string;review_note:string|null;expires_at:string|null;registration_code:string|null;blocker:string|null};
export type RemovePacket={viewer_id:string;role:'admin'|'evacuee';eligible:boolean;add_active:boolean;options:RemoveOption[];items:RemoveRequest[]};
export type RemoveChecks={identity:boolean;household:boolean;no_operational_history:boolean;assistance:boolean};
const states=['pending','authorized','submitted','rejected','cancelled','expired','completed'];
const uuid=(v:unknown)=>typeof v==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
const int=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
async function rpc(name:string,args:Record<string,unknown>,role:RemovePacket['role']):Promise<RemovePacket>{
 const uid=await viewer(),{data,error}=await backend().rpc(name,args);if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.code==='40001'?'Request changed. Refresh and review again.':error.message||'Removal request unavailable.');
 if(!data||data.viewer_id!==uid||data.role!==role||typeof data.eligible!=='boolean'||typeof data.add_active!=='boolean'||!Array.isArray(data.options)||data.options.some((o:RemoveOption)=>!o||!uuid(o.person_id)||typeof o.full_name!=='string'||typeof o.relationship!=='string'||o.relationship==='Representative')||!Array.isArray(data.items)||data.items.some((r:RemoveRequest)=>!r||!int(r.request_id)||!int(r.evacuee_id)||!int(r.roster_revision)||!int(r.version)||!uuid(r.person_id)||typeof r.member_name!=='string'||typeof r.reason!=='string'||!states.includes(r.status)||!Number.isFinite(Date.parse(r.created_at))||r.expires_at!==null&&!Number.isFinite(Date.parse(r.expires_at))||r.blocker!==null&&typeof r.blocker!=='string'))throw Error('Removal request response not verified.');
 return data;
}
export const readRemoveRequests=(role:RemovePacket['role'])=>rpc('get_scansafe_remove_member_requests',{},role);
export const requestRemove=(person:string,reason:string)=>rpc('request_scansafe_remove_member',{p_person:person,p_reason:reason.trim()},'evacuee');
export const transitionRemove=(role:RemovePacket['role'],r:RemoveRequest,action:'authorize'|'submit'|'reject'|'cancel',note='')=>rpc('transition_scansafe_remove_member',{p_id:r.request_id,p_version:r.version,p_action:action,p_note:note.trim()},role);
export const finalizeRemove=(r:RemoveRequest,note:string,checks:RemoveChecks)=>rpc('apply_scansafe_remove_member',{p_id:r.request_id,p_version:r.version,p_note:note.trim(),p_checks:checks},'admin');
