import {backend,type LiveSpace} from './supabase';
export type ReservationSpace=LiveSpace & {accessible:boolean;whole_slots:number;split_slots:number;reserved_slots:number;mismatch:boolean};
export type ReservationSnapshot={viewer_id:string;operation_id:number|null;active_operation_count:number;split_writes_enabled:false;recorded_capacity:number;stored_reserved:number;whole_reserved:number;split_reserved:number;reserved_slots:number;households:number;whole_households:number;split_households:number;mismatched_spaces:number;invalid_rows:number;conflicting_groups:number;consistent:boolean;spaces:ReservationSpace[]};
const count=(n:unknown):n is number=>typeof n==='number'&&Number.isSafeInteger(n)&&n>=0;
const positive=(n:unknown):n is number=>count(n)&&n>0;
const invalid=()=>Error('Reservation reconciliation response could not be confirmed.');
export function parseReservationSnapshot(d:any,uid:string):ReservationSnapshot{
 const keys=['active_operation_count','recorded_capacity','stored_reserved','whole_reserved','split_reserved','reserved_slots','households','whole_households','split_households','mismatched_spaces','invalid_rows','conflicting_groups'];
 if(!d||typeof uid!=='string'||!uid||d.viewer_id!==uid||!keys.every(k=>count(d[k]))||d.split_writes_enabled!==false||typeof d.consistent!=='boolean'||!Array.isArray(d.spaces)||(d.active_operation_count===1?!positive(d.operation_id):d.operation_id!==null))throw invalid();
 const spaces=d.spaces as ReservationSpace[];
 for(const s of spaces){
  if(!s||!positive(s.space_id)||!positive(s.shelter_id)||typeof s.space_code!=='string'||!s.space_code||typeof s.space_name!=='string'||typeof s.status!=='string'||typeof s.is_primary!=='boolean'||typeof s.accessible!=='boolean'||!count(s.capacity)||!count(s.current_occupancy)||!count(s.whole_slots)||!count(s.split_slots)||!count(s.reserved_slots)||typeof s.mismatch!=='boolean')throw invalid();
  if(s.reserved_slots!==s.whole_slots+s.split_slots||s.mismatch!==(s.current_occupancy!==s.reserved_slots||s.reserved_slots>s.capacity||(s.status==='inactive'&&s.reserved_slots!==0)))throw invalid();
 }
 const sum=(pick:(s:ReservationSpace)=>number)=>spaces.reduce((n,s)=>n+pick(s),0);
 if(new Set(spaces.map(s=>s.space_id)).size!==spaces.length||sum(s=>s.status==='inactive'?0:s.capacity)!==d.recorded_capacity||sum(s=>s.current_occupancy)!==d.stored_reserved||sum(s=>s.whole_slots)!==d.whole_reserved||sum(s=>s.split_slots)!==d.split_reserved||sum(s=>s.reserved_slots)!==d.reserved_slots||d.reserved_slots!==d.whole_reserved+d.split_reserved||sum(s=>s.mismatch?1:0)!==d.mismatched_spaces||d.households> d.whole_households+d.split_households||d.households<Math.max(d.whole_households,d.split_households)||d.consistent!==(d.mismatched_spaces===0&&d.invalid_rows===0&&d.conflicting_groups===0&&d.active_operation_count<=1))throw invalid();
 if(d.consistent&&(d.households!==d.whole_households+d.split_households||d.stored_reserved!==d.reserved_slots||(d.active_operation_count===0&&(d.reserved_slots!==0||d.households!==0))))throw invalid();
 return d;
}
export async function readReservationSnapshot():Promise<ReservationSnapshot>{
 const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;
 if(before.error||!uid)throw Error('Sign in again.');
 const {data,error}=await sb.rpc('get_scansafe_reservation_snapshot');
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed. Refresh.');
 if(error)throw Error('Reservation reconciliation unavailable.');
 return parseReservationSnapshot(data,uid);
}
