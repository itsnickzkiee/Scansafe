import {backend} from './supabase';
export type VerifiedMember={person_id:string;full_name:string;relationship:string;verified_at:string};
export type VerifiedMembers={viewer_id:string;evacuee_id:number;group_id:number|null;declared_size:number;verified_count:number;state:'awaiting_registration_approval'|'legacy_verification_required'|'reconciliation_required'|'verified';members:VerifiedMember[];attendance_mode:'group_legacy'};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export async function readVerifiedMembers(id:number,staff=false):Promise<VerifiedMembers>{
 const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;
 if(before.error||!uid)throw Error('Sign in again.');
 const {data:d,error}=await sb.rpc('get_scansafe_verified_members',staff?{p_evacuee_id:id}:{});
 const after=await sb.auth.getSession();if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed.');
 if(error)throw Error('Verified member records unavailable ('+(error.code??'unknown')+').');
 if(d?.viewer_id!==uid||Number(d.evacuee_id)!==id||!Number.isSafeInteger(d.declared_size)||d.declared_size<1||!Number.isSafeInteger(d.verified_count)||d.verified_count<0||!['awaiting_registration_approval','legacy_verification_required','reconciliation_required','verified'].includes(d.state)||d.attendance_mode!=='group_legacy'||!Array.isArray(d.members)||d.members.some((m:VerifiedMember)=>!m||!uuid.test(m.person_id)||typeof m.full_name!=='string'||typeof m.relationship!=='string'||typeof m.verified_at!=='string')||new Set(d.members.map((m:VerifiedMember)=>m.person_id)).size!==d.members.length||(d.state==='verified'&&(d.verified_count!==d.declared_size||d.members.length!==d.verified_count))||(d.state==='legacy_verification_required'&&(d.verified_count!==0||d.members.length!==0)))throw Error('Verified member response could not be confirmed.');
 return d as VerifiedMembers;
}

