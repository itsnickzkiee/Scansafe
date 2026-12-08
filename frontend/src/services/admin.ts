import {backend,readProfile,type Profile,type LiveSpace} from './supabase';
export async function requireAdmin(){
 const sb=backend();const {data,error}=await sb.auth.getSession();const id=data.session?.user.id;
 if(error||!id)throw Error('Administrator sign-in required.');
 const p=await readProfile(id);
 if(p.id!==id||p.role!=='admin')throw Error('Administrator access required.');
 return id;
}
export async function readPersonnel(){
 const id=await requireAdmin(),sb=backend();
 const {data,error}=await sb.rpc('get_scansafe_admin_personnel');
 const session=await sb.auth.getSession();
 if(session.error||session.data.session?.user.id!==id)throw Error('Account changed. Sign in again.');
 if(error)throw Error('Personnel directory unavailable ('+(error.code??'unknown')+').');
 if(data?.owner_id!==id||!Array.isArray(data.personnel)||!Number.isSafeInteger(data.evacuees)||data.evacuees<0||data.personnel.some((p:Profile)=>!p||typeof p.id!=='string'||typeof p.full_name!=='string'||!['admin','staff'].includes(p.role))||!data.personnel.some((p:Profile)=>p.id===id&&p.role==='admin')||new Set(data.personnel.map((p:Profile)=>p.id)).size!==data.personnel.length)throw Error('Personnel directory response could not be verified.');
 return {personnel:data.personnel as Profile[],evacuees:data.evacuees as number,complete:true,warning:''};
}
export type Shelter={shelter_id:number;shelter_name:string;capacity:number;occupied:number};
export async function readConfiguration(){
 const id=await requireAdmin(),sb=backend();
 const [report,snapshot]=await Promise.all([sb.rpc('get_scansafe_report_summary'),sb.rpc('scansafe_admin_dashboard_snapshot')]);
 const session=await sb.auth.getSession();
 if(session.error||session.data.session?.user.id!==id)throw Error('Account changed. Sign in again.');
 if(report.error||snapshot.error)throw Error('Shelter configuration unavailable ('+(report.error?.code??snapshot.error?.code??'unknown')+').');
 const d=report.data,s=snapshot.data?.spaces;
 const valid=(v:unknown)=>typeof v==='number'&&Number.isFinite(v)&&v>=0;
 if(!d||!Number.isSafeInteger(d.active_shelters)||d.active_shelters<0||!Array.isArray(d.shelters)||d.active_shelters>d.shelters.length||d.shelters.some((x:Shelter)=>!x||x.shelter_id==null||typeof x.shelter_name!=='string'||!valid(x.capacity)||!valid(x.occupied))||!Array.isArray(s)||s.some((x:LiveSpace)=>!x||x.space_id==null||x.shelter_id==null||typeof x.space_code!=='string'||typeof x.space_name!=='string'||typeof x.status!=='string'||typeof x.is_primary!=='boolean'||!valid(x.capacity)||!valid(x.current_occupancy)))throw Error('Incomplete shelter configuration response.');
 return {shelters:d.shelters as Shelter[],activeShelters:d.active_shelters as number,spaces:(s as LiveSpace[]).filter(x=>x.status!=='inactive')};
}

