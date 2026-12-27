// Client contract for split (managed) households. The database keeps the historical stage_* names.
// Screens call these only when managedStageEnabled() allows it.
import {backend} from './supabase';
export type ManagedMember={person_id:string;space_id:number;space_name:string;present:boolean;full_name?:string;arrived_before?:boolean};
export type ManagedPacket={viewer_id:string;reservation_id:number;group_id:number;operation_id:number;revision:number;status:'split'|'reunified';reserved_slots:number;members:ManagedMember[];evacuee_id?:number;barcode_id?:number;confirmed?:boolean;recorded_count?:number;action?:string};
type ReportRow={space_id:number;reserved_slots:number;managed_confirmed_present:number};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const count=(n:unknown)=>typeof n==='number'&&Number.isSafeInteger(n)&&n>=0;
const id=(n:unknown)=>count(n)&&Number(n)>0;
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id;}
function packet(d:ManagedPacket,uid:string):ManagedPacket{
 if(!d||d.viewer_id!==uid||![d.reservation_id,d.group_id,d.operation_id,d.revision].every(id)||!['split','reunified'].includes(d.status)||!id(d.reserved_slots)||!Array.isArray(d.members)||d.members.length!==d.reserved_slots||d.members.some(m=>!m||!uuid.test(m.person_id)||!id(m.space_id)||typeof m.space_name!=='string'||typeof m.present!=='boolean'||typeof m.arrived_before!=='boolean'||(m.present&&!m.arrived_before))||new Set(d.members.map(m=>m.person_id)).size!==d.members.length)throw Error('Managed reservation response could not be confirmed.');
 const rooms=new Set(d.members.map(m=>m.space_id)).size;
 if(d.status==='split'?rooms<2:rooms!==1)throw Error('Reservation mode does not match member placements.');
 return d;
}
async function call(name:string,args:Record<string,unknown>={},expectedViewer?:string){
 const uid=await viewer();if(expectedViewer&&uid!==expectedViewer)throw Error('Account changed.');
 const {data,error}=await backend().rpc(name,args);
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.code==='40001'?'Reservation changed. Scan again.':error.code==='22023'&&error.message?error.message:'Split household service unavailable; no action confirmed.');
 return {data,uid};
}
export async function lookupManagedBarcode(raw:string){
 const code=raw.trim();if(!code||code.length>200)throw Error('Enter a valid barcode.');
 const {data,uid}=await call('stage_lookup_managed_barcode',{p_barcode:code});const d=packet(data,uid);
 if(!id(d.barcode_id)||!id(d.evacuee_id))throw Error('Representative barcode could not be confirmed.');
 return d;
}
export async function recordManagedAttendance(code:string,review:ManagedPacket,people:string[],action:'arrival'|'departure'|'reentry',reason=''){
 packet(review,review.viewer_id);
 if(!code.trim()||!['arrival','departure','reentry'].includes(action)||!people.length||new Set(people).size!==people.length||people.some(person=>!review.members.some(m=>m.person_id===person&&(action==='departure'?m.present:!m.present&&m.arrived_before===(action==='reentry'))))||(action==='departure'&&(!reason.trim()||reason.trim().length>500)))throw Error('Select eligible members and required departure reason.');
 const {data,uid}=await call('stage_record_managed_attendance',{p_barcode:code.trim(),p_reservation:review.reservation_id,p_revision:review.revision,p_people:people,p_action:action,p_reason:reason.trim()},review.viewer_id);
 const d=packet(data,uid);
 if(d.confirmed!==true||d.action!==action||d.recorded_count!==people.length||d.reservation_id!==review.reservation_id||d.group_id!==review.group_id||d.operation_id!==review.operation_id||d.revision!==review.revision+1||d.reserved_slots!==review.reserved_slots||d.barcode_id!==review.barcode_id||d.evacuee_id!==review.evacuee_id||d.status!==review.status||review.members.some(old=>!d.members.some(m=>m.person_id===old.person_id&&m.space_id===old.space_id&&m.present===(people.includes(old.person_id)?action!=='departure':old.present)&&m.arrived_before===(people.includes(old.person_id)?true:old.arrived_before))))throw Error('Attendance result not confirmed. Scan again.');
 return d;
}
export async function readMyManagedReservation(){
 const {data,uid}=await call('stage_get_my_managed_reservation');if(!data||data.viewer_id!==uid||!Object.hasOwn(data,'reservation'))throw Error('Portal response not confirmed.');
 return data.reservation===null?null:packet(data.reservation,uid);
}
export async function readManagedReport():Promise<ReportRow[]>{
 const {data,uid}=await call('stage_get_managed_report');if(data?.viewer_id!==uid||!Array.isArray(data.spaces)||data.spaces.some((r:ReportRow)=>!r||!id(r.space_id)||!count(r.reserved_slots)||!count(r.managed_confirmed_present)||r.managed_confirmed_present>r.reserved_slots)||new Set(data.spaces.map((r:ReportRow)=>r.space_id)).size!==data.spaces.length)throw Error('Managed report not confirmed.');
 return data.spaces;
}
