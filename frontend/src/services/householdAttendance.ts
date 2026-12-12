import {backend} from './supabase';
export type ArrivalMember={person_id:string;full_name:string;relationship:string;arrived_at:string|null;departed_at?:string|null};
export type HouseholdLookup={valid:boolean;viewer_id:string;mode:'invalid'|'blocked'|'legacy'|'members';message:string;evacuee_id?:number;group_id?:number;full_name?:string;group_size?:number;operation_id?:number|null;review_token?:string;members?:ArrivalMember[];reserved_capacity?:number;space_name?:string|null;space_id?:number|null;confirmed?:boolean;recorded_count?:number;action?:string;readmission_ready?:boolean;cooldown_until?:string;readmission_confirmed?:boolean};
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function validate(d:HouseholdLookup,uid:string){
 if(!d||d.viewer_id!==uid||typeof d.valid!=='boolean'||typeof d.message!=='string'||!['invalid','blocked','legacy','members'].includes(d.mode)||d.valid===(d.mode==='invalid'))throw Error('Household lookup response not confirmed.');
 if(d.valid&&(!Number.isSafeInteger(d.evacuee_id)||!Number.isSafeInteger(d.group_id)||!Number.isSafeInteger(d.group_size)||d.group_size!<1||typeof d.full_name!=='string'||typeof d.review_token!=='string'||! /^[a-f0-9]{32}$/.test(d.review_token)||!Array.isArray(d.members)||d.members.some(m=>!m||!uuid.test(m.person_id)||typeof m.full_name!=='string'||typeof m.relationship!=='string'||(m.arrived_at!==null&&!Number.isFinite(Date.parse(m.arrived_at)))||(m.departed_at!=null&&(!m.arrived_at||!Number.isFinite(Date.parse(m.departed_at))||Date.parse(m.departed_at)<Date.parse(m.arrived_at))))||new Set(d.members.map(m=>m.person_id)).size!==d.members.length||!Number.isSafeInteger(d.reserved_capacity)||d.reserved_capacity!<0))throw Error('Household lookup response not confirmed.');
 if(d.mode==='members'&&(d.members!.length!==d.group_size||!Number.isSafeInteger(d.operation_id)))throw Error('Verified household is incomplete.');
 return d;
}
export async function lookupHousehold(raw:string){const code=raw.trim();if(!code||code.length>200)throw Error('Enter a valid barcode.');const uid=await viewer(),{data,error}=await backend().rpc('lookup_scansafe_household_attendance',{p_barcode_value:code});if(await viewer()!==uid)throw Error('Account changed.');if(error)throw Error('Barcode lookup unavailable ('+(error.code??'unknown')+').');return validate(data,uid)}
export async function confirmArrivals(code:string,packet:HouseholdLookup,ids:string[],action:'arrival'|'departure'|'reentry'='arrival',reason=''){
 if(packet.mode!=='members'||!packet.valid||!ids.length||new Set(ids).size!==ids.length||ids.some(id=>!packet.members?.some(m=>m.person_id===id&&(action==='arrival'?!m.arrived_at:action==='reentry'?!!m.arrived_at&&!!m.departed_at:!!m.arrived_at&&!m.departed_at))))throw Error('Select only eligible household members for this attendance action.');
 if(action==='departure'&&(!reason.trim()||reason.trim().length>500))throw Error('Departure reason required (1-500 characters).');
 const uid=await viewer();if(uid!==packet.viewer_id)throw Error('Account changed.');
 const {data,error}=await backend().rpc('record_scansafe_household_attendance',{p_barcode_value:code.trim(),p_review_token:packet.review_token,p_person_ids:ids,p_action:action,p_reason:reason.trim()||null});
 if(await viewer()!==uid)throw Error('Account changed.');if(error)throw Error(error.code==='40001'?'Attendance changed. Scan again.':error.message??'Arrival recording not confirmed.');
 const d=validate(data,uid);
 if(!d.confirmed||d.action!==action||d.recorded_count!==ids.length||d.mode!=='members'||d.group_id!==packet.group_id||d.evacuee_id!==packet.evacuee_id||d.operation_id!==packet.operation_id||d.reserved_capacity!==d.group_size||ids.some(id=>!d.members?.some(m=>m.person_id===id&&(action==='departure'?!!m.departed_at:!!m.arrived_at&&!m.departed_at))))throw Error('Arrival result not confirmed. Scan again before retrying.');
 return d;
}



export async function readmitVerifiedHousehold(code:string,packet:HouseholdLookup){
 if(packet.mode!=='blocked'||packet.readmission_ready!==true||!packet.valid)throw Error('Readmission is not confirmed eligible.');
 const uid=await viewer();if(uid!==packet.viewer_id)throw Error('Account changed.');
 const {data,error}=await backend().rpc('readmit_scansafe_verified_household',{p_barcode_value:code.trim(),p_review_token:packet.review_token});
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.code==='40001'?'Readmission changed. Scan again.':error.message??'Readmission not confirmed.');
 const d=validate(data,uid);
 if(d.readmission_confirmed!==true||d.mode!=='members'||d.group_id!==packet.group_id||d.evacuee_id!==packet.evacuee_id||d.operation_id!==packet.operation_id||d.reserved_capacity!==0||d.members?.some(m=>m.arrived_at||m.departed_at))throw Error('Readmission result not confirmed. Scan again.');
 return d;
}
