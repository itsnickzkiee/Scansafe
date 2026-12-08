import {backend} from './supabase';
export type SplitMember={person_id:string;full_name:string;relationship:string;known_adult:boolean};
export type SplitSpace={space_id:number;shelter_id:number;space_code:string;space_name:string;available:number;accessible:boolean;is_primary:boolean};
export type Placement={person_id:string;space_id:number};
export type SplitPacket={viewer_id:string;group_id:number;operation_id:number;group_size:number;members:SplitMember[];spaces:SplitSpace[];requires_accessibility:boolean;review_token:string;reservations_changed:false;latest_proposal:{proposal_id:number;created_at:string;status:'proposed_not_reserved';snapshot_matches:boolean;placements:Placement[];reason:string}|null};
const id=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
export async function readSplitOptions(group:number):Promise<SplitPacket>{
 if(!id(group))throw Error('Invalid household.');
 const uid=await viewer(),{data:d,error}=await backend().rpc('get_scansafe_split_proposal_options',{p_group_id:group});
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.message??'Split proposal options unavailable.');
 if(d?.viewer_id!==uid||d.group_id!==group||!id(d.operation_id)||!id(d.group_size)||d.group_size<2||d.group_size>50||typeof d.requires_accessibility!=='boolean'||d.reservations_changed!==false||typeof d.review_token!=='string'||!/^[a-f0-9]{32}$/.test(d.review_token)||!Array.isArray(d.members)||d.members.length!==d.group_size||d.members.some((m:SplitMember)=>!m||!uuid.test(m.person_id)||typeof m.full_name!=='string'||typeof m.relationship!=='string'||typeof m.known_adult!=='boolean')||new Set(d.members.map((m:SplitMember)=>m.person_id)).size!==d.members.length||!Array.isArray(d.spaces)||d.spaces.some((s:SplitSpace)=>!s||!id(s.space_id)||!id(s.shelter_id)||!id(s.available)||typeof s.space_name!=='string'||typeof s.space_code!=='string'||typeof s.accessible!=='boolean'||typeof s.is_primary!=='boolean'||(d.requires_accessibility&&!s.accessible))||new Set(d.spaces.map((s:SplitSpace)=>s.space_id)).size!==d.spaces.length)throw Error('Split options could not be confirmed.');
 const latest=d.latest_proposal;if(latest!==null&&(!latest||!id(latest.proposal_id)||latest.status!=='proposed_not_reserved'||typeof latest.snapshot_matches!=='boolean'||typeof latest.reason!=='string'||!Array.isArray(latest.placements)||latest.placements.some((p:Placement)=>!p||!uuid.test(p.person_id)||!id(p.space_id))))throw Error('Saved proposal could not be confirmed.');
 return d;
}
export function validateSplit(d:SplitPacket,placements:Placement[],reason:string,reviewed:boolean){
 if(!reviewed||!reason.trim()||reason.trim().length>500)throw Error('Enter a reason and confirm guardian and household review.');
 if(placements.length!==d.group_size||new Set(placements.map(p=>p.person_id)).size!==d.group_size||placements.some(p=>!d.members.some(m=>m.person_id===p.person_id)||!d.spaces.some(s=>s.space_id===p.space_id)))throw Error('Choose one eligible space for every verified member.');
 const used=[...new Set(placements.map(p=>p.space_id))];if(used.length<2)throw Error('Select at least two spaces.');
 const spaces=used.map(i=>d.spaces.find(s=>s.space_id===i)!);
 if(new Set(spaces.map(s=>s.shelter_id)).size!==1)throw Error('All proposed spaces must be in the same shelter.');
 for(const s of spaces){const people=placements.filter(p=>p.space_id===s.space_id);if(people.length>s.available)throw Error('Proposed capacity exceeded: '+s.space_name);if(!people.some(p=>d.members.find(m=>m.person_id===p.person_id)?.known_adult))throw Error('Each proposed space must include a known adult.');}
}
export async function saveSplitProposal(d:SplitPacket,placements:Placement[],reason:string,reviewed:boolean){
 validateSplit(d,placements,reason,reviewed);
 const uid=await viewer();if(uid!==d.viewer_id)throw Error('Account changed.');
 const {data:r,error}=await backend().rpc('save_scansafe_split_proposal',{p_group_id:d.group_id,p_review_token:d.review_token,p_placements:placements,p_reason:reason.trim(),p_guardian_review:reviewed});
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.code==='40001'?'Roster or capacity changed. Reload proposal options.':error.message??'Proposal save not confirmed.');
 if(r?.viewer_id!==uid||r.group_id!==d.group_id||r.operation_id!==d.operation_id||!id(r.proposal_id)||r.status!=='proposed_not_reserved'||r.reservations_changed!==false)throw Error('Proposal result not confirmed. Reload before retrying.');
 return r.proposal_id as number;
}

