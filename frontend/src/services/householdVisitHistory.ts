import {backend} from './supabase';
export type Visit={visit_id:number;operation_id:number;admission_started_at:string;arrived_at:string;departed_at:string|null;departure_reason:string|null};
export type VisitMember={person_id:string;full_name:string;relationship:string;current_member:boolean;status:'inside'|'checked_out'|'not_arrived'|'no_active_stay'|'historical';arrived_at:string|null;departed_at:string|null;visit_count:number;visits:Visit[]};
export type HouseholdVisitData={viewer_id:string;evacuee_id:number;group_id:number;representative:string;declared_size:number;operation_id:number|null;active_stay:boolean;members:VisitMember[]};
const timestamp=(s:unknown)=>typeof s==='string'&&Number.isFinite(Date.parse(s));
const positive=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
export async function readHouseholdVisitHistory(evacueeId?:number,expectedOwner?:string,expectedRecord?:number):Promise<HouseholdVisitData>{
 const sb=backend(),a=await sb.auth.getSession(),uid=a.data.session?.user.id;
 if(a.error||!uid||(expectedOwner!=null&&uid!==expectedOwner))throw Error('Sign in again.');
 const {data:d,error}=await sb.rpc('get_scansafe_household_visit_history',{p_evacuee_id:evacueeId??null});
 const b=await sb.auth.getSession();
 if(error||b.error||b.data.session?.user.id!==uid||d?.viewer_id!==uid||(evacueeId!=null&&d.evacuee_id!==evacueeId)||(expectedRecord!=null&&d.evacuee_id!==expectedRecord)||!positive(d.evacuee_id)||!positive(d.group_id)||!positive(d.declared_size)||typeof d.representative!=='string'||typeof d.active_stay!=='boolean'||!Array.isArray(d.members)||d.members.some((m:VisitMember)=>!m||typeof m.person_id!=='string'||typeof m.full_name!=='string'||typeof m.relationship!=='string'||typeof m.current_member!=='boolean'||!['inside','checked_out','not_arrived','no_active_stay','historical'].includes(m.status)||!Number.isSafeInteger(m.visit_count)||!Array.isArray(m.visits)||m.visit_count<m.visits.length||(m.arrived_at!==null&&!timestamp(m.arrived_at))||(m.departed_at!==null&&!timestamp(m.departed_at))||m.visits.some(v=>!positive(v.visit_id)||!positive(v.operation_id)||!timestamp(v.arrived_at)||(v.departed_at!==null&&(!timestamp(v.departed_at)||Date.parse(v.departed_at)<Date.parse(v.arrived_at))))))throw Error('Household attendance history unavailable or not confirmed.');
 return d;
}
