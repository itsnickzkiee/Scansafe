import {backend} from './supabase';
export const stockCategories=['food','water','hygiene','bedding','baby'] as const;
export const incidentCategories=['medical_referral','facility','sanitation','safety','other'] as const;
export type Stock={stock_id:number;shelter_id:number;category:string;item_name:string;unit:string;quantity:number;low_threshold:number;version:number};
export type Incident={incident_id:number;operation_id:number;shelter_id:number;category:string;summary:string;status:'reported'|'referred'|'resolved';referral_destination:string|null;resolution_note:string|null;version:number;creator_name:string;created_at:string;events:{event_id:number;status:string;note:string;actor_name:string;created_at:string}[]};
export type ReliefData={viewer_id:string;can_manage_stock:boolean;operation_id:number|null;shelters:{id:number;name:string}[];stock:Stock[];movements:{movement_id:number;stock_id:number;movement_type:string;quantity_delta:number;balance_after:number;reason:string;actor_name:string;created_at:string}[];incidents:Incident[]};
const id=(v:unknown):v is number=>typeof v==='number'&&Number.isSafeInteger(v)&&v>0;
const qty=(v:unknown):v is number=>typeof v==='number'&&Number.isFinite(v)&&Math.abs(v*100-Math.round(v*100))<1e-5;
const str=(v:unknown,max=500):v is string=>typeof v==='string'&&!!v.trim()&&v.trim().length<=max;
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
async function rpc(name:string,args:Record<string,unknown>={}){const {data,error}=await backend().rpc(name,args);if(error||data==null)throw Error(error?.message??'Server response not confirmed. Refresh before retrying.');return data}
export async function readReliefOperations():Promise<ReliefData>{
 const uid=await viewer(),d=await rpc('get_scansafe_relief_operations');
 if(await viewer()!==uid||d.viewer_id!==uid||typeof d.can_manage_stock!=='boolean'||(d.operation_id!==null&&!id(d.operation_id))||!Array.isArray(d.shelters)||d.shelters.some((s:ReliefData['shelters'][number])=>!id(s.id)||!str(s.name))||!Array.isArray(d.stock)||d.stock.some((s:Stock)=>!id(s.stock_id)||!id(s.version)||!d.shelters.some((h:ReliefData['shelters'][number])=>h.id===s.shelter_id)||!stockCategories.includes(s.category as typeof stockCategories[number])||!str(s.item_name,100)||!str(s.unit,30)||!qty(s.quantity)||s.quantity<0||!qty(s.low_threshold)||s.low_threshold<0)||!Array.isArray(d.movements)||d.movements.some((m:ReliefData['movements'][number])=>!id(m.movement_id)||!id(m.stock_id)||!['receipt','adjustment','fulfillment'].includes(m.movement_type)||!qty(m.quantity_delta)||!qty(m.balance_after)||m.balance_after<0)||!Array.isArray(d.incidents)||d.incidents.some((i:Incident)=>!id(i.incident_id)||!id(i.version)||!id(i.operation_id)||!id(i.shelter_id)||!incidentCategories.includes(i.category as typeof incidentCategories[number])||!['reported','referred','resolved'].includes(i.status)||!str(i.summary)||!Array.isArray(i.events)))throw Error('Relief operations response could not be confirmed.');
 return d;
}
async function mutate(d:ReliefData,name:string,args:Record<string,unknown>,validate:(r:any)=>boolean){const uid=await viewer();if(uid!==d.viewer_id)throw Error('Account changed.');const r=await rpc(name,args);if(await viewer()!==uid||r.viewer_id!==uid||!validate(r))throw Error('Update not confirmed. Refresh before retrying.');return r}
export async function createStock(d:ReliefData,shelter:number,category:string,item:string,unit:string,low:number){
 if(!d.can_manage_stock||!d.shelters.some(s=>s.id===shelter)||!stockCategories.includes(category as typeof stockCategories[number])||!str(item,100)||!str(unit,30)||!qty(low)||low<0||low>1000000)throw Error('Complete valid stock catalog fields.');
 return mutate(d,'create_scansafe_relief_stock',{p_shelter:shelter,p_category:category,p_item:item.trim(),p_unit:unit.trim(),p_low:low},r=>id(r.stock_id)&&r.quantity===0);
}
export async function moveStock(d:ReliefData,s:Stock,delta:number,type:'receipt'|'adjustment',reason:string){
 if(!d.can_manage_stock||!d.stock.some(x=>x.stock_id===s.stock_id&&x.version===s.version)||!qty(delta)||delta===0||Math.abs(delta)>1000000||(type==='receipt'&&delta<0)||s.quantity+delta<0||!str(reason))throw Error('Check stock balance, movement quantity and reason.');
 return mutate(d,'move_scansafe_relief_stock',{p_stock:s.stock_id,p_version:s.version,p_delta:delta,p_type:type,p_reason:reason.trim()},r=>r.stock_id===s.stock_id&&r.version===s.version+1&&Math.round(r.quantity*100)===Math.round((s.quantity+delta)*100));
}
export async function createIncident(d:ReliefData,shelter:number,category:string,summary:string){
 if(!d.operation_id||!d.shelters.some(s=>s.id===shelter)||!incidentCategories.includes(category as typeof incidentCategories[number])||!str(summary))throw Error('Select shelter and category and enter an operational summary.');
 return mutate(d,'create_scansafe_shelter_incident',{p_shelter:shelter,p_category:category,p_summary:summary.trim()},r=>id(r.incident_id)&&r.version===1&&r.status==='reported');
}
export async function advanceIncident(d:ReliefData,i:Incident,status:'referred'|'resolved',note:string,destination:string){
 if(i.operation_id!==d.operation_id||!d.incidents.some(x=>x.incident_id===i.incident_id&&x.version===i.version)||!str(note)||!(i.status==='reported'&&status==='referred'||['reported','referred'].includes(i.status)&&status==='resolved'&&(i.category!=='medical_referral'||i.status==='referred'))||(status==='referred'&&!str(destination,150)))throw Error('Complete valid incident transition and confirmed referral or resolution details.');
 return mutate(d,'advance_scansafe_shelter_incident',{p_incident:i.incident_id,p_version:i.version,p_status:status,p_note:note.trim(),p_destination:destination.trim()},r=>r.incident_id===i.incident_id&&r.version===i.version+1&&r.status===status);
}

