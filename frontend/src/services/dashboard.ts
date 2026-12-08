import {backend,type LiveSpace} from './supabase';
import type {RecordRow} from './registrations';
export type DashboardActivity={event_type:string;title:string;description:string;created_at:string};
export type DashboardData={pending:number;approved:number;total:number;capacity:number;occupied:number;available:number;percent:number;pendingRows:RecordRow[];spaces:LiveSpace[];activity:DashboardActivity[]};
const number=(v:unknown)=>typeof v==='number'&&Number.isFinite(v)&&v>=0;
export function parseDashboard(d:any):DashboardData{
 const s=d?.stats;
 const keys=['pending_registrations','approved_evacuees','total_evacuees','total_capacity','current_occupancy','available_spaces','occupancy_percent'];
 if(!s||!keys.every(k=>number(s[k]))||!Array.isArray(d.evacuees)||!Array.isArray(d.spaces)||!Array.isArray(d.activity))throw Error('Incomplete dashboard snapshot.');
 if(d.evacuees.some((r:any)=>!r||!Number.isSafeInteger(Number(r.evacuee_id))||typeof r.full_name!=='string'||typeof r.approval_status!=='string')||d.spaces.some((r:any)=>!r||r.space_id==null||typeof r.space_code!=='string'||typeof r.space_name!=='string'||typeof r.status!=='string'||typeof r.is_primary!=='boolean'||!number(r.capacity)||!number(r.current_occupancy))||d.activity.some((a:any)=>!a||typeof a.title!=='string'||typeof a.description!=='string'||typeof a.created_at!=='string'||typeof a.event_type!=='string'))throw Error('Dashboard snapshot has invalid records.');
 return {pending:s.pending_registrations,approved:s.approved_evacuees,total:s.total_evacuees,capacity:s.total_capacity,occupied:s.current_occupancy,available:s.available_spaces,percent:s.occupancy_percent,pendingRows:d.evacuees.filter((r:RecordRow)=>r.approval_status==='pending').map((r:RecordRow)=>({...r,evacuee_id:Number(r.evacuee_id)})),spaces:d.spaces.filter((r:LiveSpace)=>r.is_primary&&r.status!=='inactive'),activity:d.activity};
}
export async function readDashboardSnapshot():Promise<DashboardData>{
 const {data,error}=await backend().rpc('scansafe_admin_dashboard_snapshot');
 if(error)throw Error('Dashboard snapshot unavailable ('+(/^[A-Z0-9]{4,12}$/.test(error.code??'')?error.code:'unknown')+').');
 return parseDashboard(data);
}

