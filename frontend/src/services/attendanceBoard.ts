import {backend} from './supabase';

export type AttendanceEvent={visit_id:number;person_id:string;event_at:string;kind:'arrival'|'departure';group_id:number;operation_id:number;representative:string;member_name:string;relationship:string};
export type StayRow={stay_id:number;operation_id:number;group_id:number;space_code:string|null;space_name:string|null;departure_time:string|null};
export type PresentMember={person_id:string;name:string;relationship:string;arrived_at:string};
export type PresentHousehold={key:string;representative:string;group_id:number;space:string|null;members:PresentMember[]};
export type AttendanceBoard={households:PresentHousehold[];events:(AttendanceEvent&{space:string|null})[];limit:number};

const stayKey=(x:{operation_id:number;group_id:number})=>x.operation_id+':'+x.group_id;

/** A member is inside when a visit has an arrival and no departure, on a stay that is not released. */
export function buildAttendanceBoard(events:AttendanceEvent[],stays:StayRow[],limit=1000):AttendanceBoard{
 const stay=new Map<string,StayRow>();
 for(const s of stays){const old=stay.get(stayKey(s));if(!old||s.stay_id>old.stay_id)stay.set(stayKey(s),s)}
 const space=(k:string)=>{const s=stay.get(k);return s?(s.space_name??s.space_code):null};
 const departed=new Set(events.filter(e=>e.kind==='departure').map(e=>e.visit_id));
 const households=new Map<string,PresentHousehold>();
 for(const e of events){
  const k=stayKey(e);
  if(e.kind!=='arrival'||departed.has(e.visit_id)||stay.get(k)?.departure_time)continue;
  let h=households.get(k);
  if(!h){h={key:k,representative:e.representative,group_id:e.group_id,space:space(k),members:[]};households.set(k,h)}
  if(!h.members.some(m=>m.person_id===e.person_id))h.members.push({person_id:e.person_id,name:e.member_name,relationship:e.relationship,arrived_at:e.event_at});
 }
 return {
  households:[...households.values()].sort((a,b)=>a.representative.localeCompare(b.representative)),
  events:events.map(e=>({...e,space:space(stayKey(e))})).sort((a,b)=>Date.parse(b.event_at)-Date.parse(a.event_at)||b.visit_id-a.visit_id),
  limit,
 };
}

export async function readAttendanceBoard():Promise<AttendanceBoard>{
 const sb=backend();
 const [detail,stays]=await Promise.all([
  sb.rpc('get_scansafe_attendance_report_detail',{p_start:null,p_end:null}),
  sb.rpc('get_scansafe_stay_history',{p_limit:2000}),
 ]);
 if(detail.error||stays.error||!Array.isArray(detail.data?.events)||!Array.isArray(stays.data))throw new Error('Attendance records are unavailable.');
 return buildAttendanceBoard(detail.data.events,stays.data,detail.data.detail_limit);
}
