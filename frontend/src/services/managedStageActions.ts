import {backend,type LiveSpace} from './supabase';
import {managedStageAllowed} from './managedStagePolicy';
import {scannerILPMode} from './ilpScanner';
import {validateSplit,type SplitPacket,type Placement} from './splitProposal';
import type {ManagedPacket} from './managedReservationStage';
/* Split households run on the coordinated production release, or on a local staging copy. */
export const managedStageEnabled=()=>scannerILPMode==='production'||managedStageAllowed(import.meta.env.DEV,import.meta.env.VITE_SCANSAFE_MANAGED_STAGE,import.meta.env.VITE_SUPABASE_URL,window.location.hostname);
const fail=()=>Error('Action not confirmed. Refresh before retrying.');
async function action(name:string,args:Record<string,unknown>,uid:string){
 if(!managedStageEnabled())throw Error('Split household actions are unavailable.');
 const sb=backend(),before=await sb.auth.getSession();
 if(before.error||before.data.session?.user.id!==uid)throw Error('Account changed.');
 const {data,error}=await sb.rpc(name,args);
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed. Recheck result.');
 if(error)throw Error(error.code==='40001'?'Review changed. Reload before retrying.':'Action not confirmed. Reload before retrying.');
 return data;
}
const note=(s:string)=>s.trim().length>0&&s.trim().length<=500;
const positive=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
export async function reserveManaged(d:SplitPacket,p:Placement[],reason:string,confirmed:boolean){
 validateSplit(d,p,reason,confirmed);
 const r=await action('stage_reserve_reviewed',{p_group:d.group_id,p_token:d.review_token,p_placements:p,p_reason:reason.trim(),p_guardian:confirmed},d.viewer_id);
 if(!r||r.viewer_id!==d.viewer_id||r.group_id!==d.group_id||r.operation_id!==d.operation_id||!positive(r.reservation_id)||r.revision!==1||r.status!=='split'||r.reserved_slots!==p.length||!Array.isArray(r.members)||r.members.length!==p.length||!p.every(x=>r.members.filter((m:any)=>m.person_id===x.person_id&&m.space_id===x.space_id&&m.present===false).length===1))throw fail();
 return r.reservation_id as number;
}
export async function reunifyManaged(d:ManagedPacket,s:LiveSpace,reason:string,confirmed:boolean){
 if(d.status!=='split'||!confirmed||!note(reason)||!positive(s.space_id)||!Number.isSafeInteger(s.capacity)||!Number.isSafeInteger(s.current_occupancy)||s.status==='inactive'||s.capacity-s.current_occupancy+d.members.filter(m=>m.space_id===s.space_id).length<d.reserved_slots)throw Error('Review eligible destination, reason and household agreement.');
 const r=await action('stage_reunify_reviewed',{p_id:d.reservation_id,p_revision:d.revision,p_space:s.space_id,p_capacity:s.capacity,p_reserved:s.current_occupancy,p_reason:reason.trim(),p_confirmed:confirmed},d.viewer_id);
 if(!r||r.viewer_id!==d.viewer_id||r.group_id!==d.group_id||r.operation_id!==d.operation_id||r.reservation_id!==d.reservation_id||r.revision!==d.revision+1||r.status!=='reunified'||r.reserved_slots!==d.reserved_slots||!Array.isArray(r.members)||r.members.length!==d.members.length||!d.members.every(x=>r.members.filter((m:any)=>m.person_id===x.person_id&&m.space_id===s.space_id&&m.present===x.present).length===1))throw fail();
}
export async function releaseManaged(d:ManagedPacket,reason:string){
 if(!note(reason)||d.members.some(m=>m.present))throw Error('Record all departures and a release reason first.');
 const r=await action('stage_release_reviewed',{p_id:d.reservation_id,p_revision:d.revision,p_reason:reason.trim()},d.viewer_id);
 if(!r||r.viewer_id!==d.viewer_id||r.group_id!==d.group_id||r.operation_id!==d.operation_id||r.reservation_id!==d.reservation_id||r.revision!==d.revision+1||r.status!=='released'||r.released!==true||r.reserved_slots!==0)throw fail();
}
