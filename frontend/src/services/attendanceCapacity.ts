import {backend} from './supabase';
export type SpaceAttendance={space_id:number;space_code:string;space_name:string;capacity:number;reserved_capacity:number;confirmed_present:number;unknown_reserved_slots:number;reservation_mismatch:boolean};
export type AttendanceCapacity={viewer_id:string;operation_id:number|null;reserved_capacity:number;confirmed_present:number;unknown_reserved_slots:number;spaces:SpaceAttendance[]};
const count=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
export async function readAttendanceCapacity():Promise<AttendanceCapacity>{
 const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;if(before.error||!uid)throw Error('Sign in again.');
 const {data:d,error}=await sb.rpc('get_scansafe_attendance_capacity');const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed.');
 if(error)throw Error('Attendance summary unavailable.');
 if(d?.viewer_id!==uid||!count(d.reserved_capacity)||!count(d.confirmed_present)||!count(d.unknown_reserved_slots)||!Array.isArray(d.spaces)||d.spaces.some((s:SpaceAttendance)=>!s||!count(s.space_id)||typeof s.space_name!=='string'||!count(s.capacity)||!count(s.reserved_capacity)||!count(s.confirmed_present)||!count(s.unknown_reserved_slots)||typeof s.reservation_mismatch!=='boolean'||(!s.reservation_mismatch&&(s.reserved_capacity>s.capacity||s.confirmed_present+s.unknown_reserved_slots>s.reserved_capacity)))||new Set(d.spaces.map((s:SpaceAttendance)=>s.space_id)).size!==d.spaces.length||['reserved_capacity','confirmed_present','unknown_reserved_slots'].some(k=>d.spaces.reduce((n:number,s:Record<string,number>)=>n+s[k],0)!==d[k]))throw Error('Attendance summary could not be confirmed.');
 return d as AttendanceCapacity;
}

