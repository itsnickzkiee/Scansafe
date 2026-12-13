import {backend} from './supabase';
export const needStatuses={pending:'Pending',preparing:'Preparing',ready_for_pickup:'Ready for Pickup',for_delivery:'For Delivery',provided:'Provided',unavailable:'Unavailable',cancelled:'Cancelled'} as const;
export type NeedStatus=keyof typeof needStatuses;
// Delivered is a presentation status derived from confirmed delivery evidence.
// Preserve the canonical provided lifecycle and all existing server-side guards.
export const needDisplayStatuses={...needStatuses,delivered:'Delivered'} as const;
export type NeedDisplayStatus=keyof typeof needDisplayStatuses;
export function needDisplayStatus(r:NeedRecord):NeedDisplayStatus{
 if(r.status!=='provided'||r.fulfillment_tracking!==true||!r.items.length||!validNeedTracking(r)||!r.fulfillment_events?.length)return r.status;
 return r.items.every(i=>remainingNeed(i)===0)&&r.fulfillment_events.every(f=>f.method==='delivery')?'delivered':r.status;
}
export const needDisplayLabel=(r:NeedRecord)=>needDisplayStatuses[needDisplayStatus(r)];
export const needHistoryLabel=(r:NeedRecord,s:NeedStatus)=>s==='provided'&&needDisplayStatus(r)==='delivered'?'Delivered':needStatuses[s]??s;
export const transitions:Record<NeedStatus,NeedStatus[]>={pending:['preparing','unavailable'],preparing:['ready_for_pickup','for_delivery','unavailable'],ready_for_pickup:['provided','unavailable'],for_delivery:['provided','unavailable'],provided:[],unavailable:[],cancelled:[]};
export type NeedItem={item_id?:number;fulfilled_quantity?:number|null;item_name:string;category:string;quantity:number;unit:string};
export type NeedRecord={fulfillment_tracking?:boolean;assigned_staff_id?:string|null;assigned_staff_name?:string|null;staff_assigned_at?:string|null;staff_assignment_events?:StaffAssignmentEvent[];fulfillment_events?:FulfillmentEvent[];staff_priority?:OperationalPriority|null;priority_reviewed_at?:string|null;priority_review_reason?:string|null;priority_reviews?:PriorityReview[];recipient_scope?:"legacy_group"|"household"|"member";recipient_person_id?:string|null;recipient_name?:string|null;recipient_relationship?:string|null;request_id:number;owner_id:string;version:number;status:NeedStatus;priority:string;full_name:string;group_size:number;space_code?:string;space_name?:string;shelter_name?:string;assignment_id?:number;response?:string;current_assignment?:{assignment_id?:number;space_code?:string;space_name?:string;shelter_name?:string}|null;items:NeedItem[];notes?:string;created_at:string;provided_at?:string;provided_by_name?:string;events?:{from_status?:NeedStatus;to_status:NeedStatus;created_at:string;actor_name?:string;response?:string}[]};
export function validNeedRecipient(r:NeedRecord){
 if(r.recipient_scope==='member')return typeof r.recipient_person_id==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(r.recipient_person_id)&&typeof r.recipient_name==='string'&&!!r.recipient_name.trim()&&typeof r.recipient_relationship==='string'&&!!r.recipient_relationship.trim();
 return (r.recipient_scope==null||r.recipient_scope==='legacy_group'||r.recipient_scope==='household')&&r.recipient_person_id==null&&r.recipient_name==null&&r.recipient_relationship==null;
}
export function needRecipientLabel(r:NeedRecord){
 return r.recipient_scope==='member'?((r.recipient_name??'Unconfirmed recipient')+' ('+(r.recipient_relationship??'Not recorded')+')'):r.recipient_scope==='household'?'Entire household':'Legacy group request (recipient not specified)';
}
export const operationalPriorities={normal:'Normal',high:'High',urgent:'Urgent'} as const;
export type OperationalPriority=keyof typeof operationalPriorities;
export type PriorityReview={review_id:number;previous_priority:OperationalPriority|null;reviewed_priority:OperationalPriority;requester_priority:'normal'|'urgent';reason:string;reviewer_name:string;reviewed_at:string;request_version:number};
const isOperationalPriority=(v:unknown):v is OperationalPriority=>typeof v==='string'&&Object.hasOwn(operationalPriorities,v);
const isReportedPriority=(v:unknown)=>v==='normal'||v==='urgent';
export function validNeedPriority(r:NeedRecord){
 if(!isReportedPriority(r.priority))return false;
 const history=r.priority_reviews;
 if(history!=null&&(!Array.isArray(history)||history.some((p,i)=>!p||!Number.isSafeInteger(p.review_id)||p.review_id<1||!isOperationalPriority(p.reviewed_priority)||(p.previous_priority!==null&&!isOperationalPriority(p.previous_priority))||p.requester_priority!==r.priority||typeof p.reason!=='string'||!p.reason.trim()||p.reason.length>500||typeof p.reviewer_name!=='string'||!Number.isFinite(Date.parse(p.reviewed_at))||!Number.isInteger(p.request_version)||p.request_version>r.version||(i>0&&p.request_version<=history[i-1].request_version))))return false;
 if(r.staff_priority==null)return r.priority_reviewed_at==null&&r.priority_review_reason==null&&(!history||history.length===0);
 const last=history?.at(-1);
 return isOperationalPriority(r.staff_priority)&&typeof r.priority_review_reason==='string'&&!!r.priority_review_reason.trim()&&r.priority_review_reason.length<=500&&typeof r.priority_reviewed_at==='string'&&Number.isFinite(Date.parse(r.priority_reviewed_at))&&!!last&&last.reviewed_priority===r.staff_priority&&last.reason===r.priority_review_reason&&last.reviewed_at===r.priority_reviewed_at;
}
export function effectiveNeedPriority(r:NeedRecord):OperationalPriority{return r.staff_priority??(r.priority==='urgent'?'urgent':'normal')}
export function needPriorityRank(r:NeedRecord){return {normal:0,high:1,urgent:2}[effectiveNeedPriority(r)]}
export async function reviewNeedPriority(r:NeedRecord,priority:OperationalPriority,reason:string):Promise<NeedRecord>{
 const note=reason.trim();
 if(!['pending','preparing','ready_for_pickup','for_delivery'].includes(r.status)||!isOperationalPriority(priority)||!note||note.length>500||(r.staff_priority===priority&&r.priority_review_reason===note))throw Error('Select an operational priority and a new review reason for an active request.');
 const uid=await owner();
 const d=await rpc('review_scansafe_need_priority',{p_request_id:r.request_id,p_expected_version:r.version,p_staff_priority:priority,p_reason:note});
 if(await owner()!==uid||!d||d.request_id!==r.request_id||d.owner_id!==r.owner_id||d.version!==r.version+1||d.status!==r.status||d.priority!==r.priority||d.staff_priority!==priority||d.priority_review_reason!==note||!validNeedPriority(d)||!validNeedRecipient(d)||d.recipient_scope!==r.recipient_scope||d.recipient_person_id!==r.recipient_person_id||d.recipient_name!==r.recipient_name||d.recipient_relationship!==r.recipient_relationship||d.priority_reviews?.at(-1)?.request_version!==d.version)throw Error('Priority review not confirmed. Refresh before retrying.');
 return d;
}

export type NeedStaffOptions={viewer_id:string;can_assign:boolean;personnel:{id:string;name:string;role:'admin'|'staff'}[]};
export type StaffAssignmentEvent={event_id:number;previous_staff_id:string|null;previous_staff_name:string|null;staff_id:string;staff_name:string;actor_name:string;reason:string;created_at:string;request_version:number};
export type FulfillmentEvent={fulfillment_id:number;item_id:number;quantity:number;method:'pickup'|'delivery';actor_name:string;note:string;created_at:string;request_version:number};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const validId=(x:unknown)=>typeof x==='number'&&Number.isSafeInteger(x)&&x>0;
const amount=(x:unknown)=>typeof x==='number'&&Number.isFinite(x)&&x>0&&x<=10000&&Math.abs(x*100-Math.round(x*100))<1e-6;
const openNeed=(s:NeedStatus)=>['pending','preparing','ready_for_pickup','for_delivery'].includes(s);
export const remainingNeed=(i:NeedItem)=>Math.round((i.quantity-(i.fulfilled_quantity??0))*100)/100;
export function validNeedTracking(r:NeedRecord){
 if(r.fulfillment_tracking===undefined)return r.assigned_staff_id==null&&!r.fulfillment_events?.length&&!r.staff_assignment_events?.length;
 if(typeof r.fulfillment_tracking!=='boolean'||!Array.isArray(r.items)||!Array.isArray(r.fulfillment_events)||!Array.isArray(r.staff_assignment_events))return false;
 const assignments=r.staff_assignment_events,events=r.fulfillment_events,last=assignments.at(-1);
 if(r.assigned_staff_id==null){if(r.assigned_staff_name!=null||r.staff_assigned_at!=null||assignments.length)return false}
 else if(!uuid.test(r.assigned_staff_id)||typeof r.assigned_staff_name!=='string'||!r.assigned_staff_name.trim()||!last||last.staff_id!==r.assigned_staff_id||last.staff_name!==r.assigned_staff_name||last.created_at!==r.staff_assigned_at)return false;
 if(assignments.some((a,i)=>!a||!validId(a.event_id)||!uuid.test(a.staff_id)||typeof a.staff_name!=='string'||typeof a.actor_name!=='string'||typeof a.reason!=='string'||!a.reason.trim()||!Number.isFinite(Date.parse(a.created_at))||!validId(a.request_version)||a.request_version>r.version||(i>0&&a.request_version<=assignments[i-1].request_version)))return false;
 if(!r.fulfillment_tracking)return !events.length&&!assignments.length&&r.items.every(i=>i.fulfilled_quantity==null);
 if(!r.items.length||r.items.some(i=>!validId(i.item_id)||!amount(i.quantity)||typeof i.fulfilled_quantity!=='number'||i.fulfilled_quantity<0||i.fulfilled_quantity>i.quantity)||new Set(r.items.map(i=>i.item_id)).size!==r.items.length)return false;
 if(events.some((f,i)=>!f||!validId(f.fulfillment_id)||!r.items.some(x=>x.item_id===f.item_id)||!amount(f.quantity)||!['pickup','delivery'].includes(f.method)||typeof f.actor_name!=='string'||typeof f.note!=='string'||!f.note.trim()||!Number.isFinite(Date.parse(f.created_at))||!validId(f.request_version)||f.request_version>r.version||(i>0&&f.request_version<=events[i-1].request_version)))return false;
 if(r.items.some(i=>Math.round(events.filter(f=>f.item_id===i.item_id).reduce((n,f)=>n+f.quantity,0)*100)!==Math.round(i.fulfilled_quantity!*100)))return false;
 return r.status!=='provided'||r.items.every(i=>remainingNeed(i)===0);
}
export async function readNeedStaffOptions():Promise<NeedStaffOptions>{
 const uid=await owner(),d=await rpc('get_scansafe_need_staff_options');
 if(await owner()!==uid||d.viewer_id!==uid||typeof d.can_assign!=='boolean'||!Array.isArray(d.personnel)||d.personnel.some((p:NeedStaffOptions['personnel'][number])=>!p||!uuid.test(p.id)||typeof p.name!=='string'||!p.name.trim()||!['admin','staff'].includes(p.role))||new Set(d.personnel.map((p:NeedStaffOptions['personnel'][number])=>p.id)).size!==d.personnel.length)throw Error('Personnel directory not confirmed.');
 return d;
}
export function canProcessNeed(r:NeedRecord,d:NeedStaffOptions|null|undefined){return !r.fulfillment_tracking||!!(d&&r.assigned_staff_id&&d.personnel.some(p=>p.id===r.assigned_staff_id)&&(d.can_assign||d.viewer_id===r.assigned_staff_id))}
function sameNeed(r:NeedRecord,d:NeedRecord){return d&&d.request_id===r.request_id&&d.owner_id===r.owner_id&&d.version===r.version+1&&d.priority===r.priority&&d.staff_priority===r.staff_priority&&d.recipient_scope===r.recipient_scope&&d.recipient_person_id===r.recipient_person_id&&d.recipient_name===r.recipient_name&&validNeedRecipient(d)&&validNeedPriority(d)&&validNeedTracking(d)}
export async function assignNeedStaff(r:NeedRecord,staffId:string,reason:string):Promise<NeedRecord>{
 if(!openNeed(r.status)||!uuid.test(staffId)||staffId===r.assigned_staff_id||!reason.trim()||reason.trim().length>500)throw Error('Select new responsible personnel and enter a reason.');
 const d=await readNeedStaffOptions();if(!d.can_assign||!d.personnel.some(p=>p.id===staffId))throw Error('Administrator and valid personnel required.');
 const result=await rpc('assign_scansafe_need_staff',{p_request_id:r.request_id,p_expected_version:r.version,p_staff_id:staffId,p_reason:reason.trim()});
 if(await owner()!==d.viewer_id||!sameNeed(r,result)||result.status!==r.status||result.assigned_staff_id!==staffId||result.staff_assignment_events?.at(-1)?.request_version!==result.version||result.staff_assignment_events?.at(-1)?.reason!==reason.trim())throw Error('Staff assignment not confirmed. Refresh before retrying.');
 return result;
}
export async function recordNeedFulfillment(r:NeedRecord,itemId:number,quantity:number,note:string,confirmed:boolean):Promise<NeedRecord>{
 const item=r.items.find(i=>i.item_id===itemId);
 if(!r.fulfillment_tracking||!['ready_for_pickup','for_delivery'].includes(r.status)||!item||!amount(quantity)||quantity>remainingNeed(item)||!confirmed||!note.trim()||note.trim().length>500)throw Error('Confirm actual handover and enter a valid remaining quantity and note.');
 const uid=await owner(),d=await rpc('record_scansafe_need_fulfillment',{p_request_id:r.request_id,p_expected_version:r.version,p_item_id:itemId,p_quantity:quantity,p_note:note.trim(),p_confirmed:true});
 const event=d?.fulfillment_events?.at(-1);
 const complete=r.items.every(i=>remainingNeed(i)===(i.item_id===itemId?quantity:0));
 if(await owner()!==uid||!sameNeed(r,d)||d.assigned_staff_id!==r.assigned_staff_id||d.status!==(complete?'provided':r.status)||event?.item_id!==itemId||event.quantity!==quantity||event.note!==note.trim()||event.request_version!==d.version||event.method!==(r.status==='ready_for_pickup'?'pickup':'delivery')||d.items.length!==r.items.length||r.items.some(i=>{const x=d.items.find((v:NeedItem)=>v.item_id===i.item_id);return !x||x.quantity!==i.quantity||Math.round(x.fulfilled_quantity*100)!==Math.round(((i.fulfilled_quantity??0)+(i.item_id===itemId?quantity:0))*100)}))throw Error('Fulfillment not confirmed. Refresh before retrying.');
 return d;
}

export type NeedData={owner_id:string;mode:string;eligible:boolean;requests:NeedRecord[];stats:Record<string,number>};
async function rpc(name:string,args:Record<string,unknown>={}){
 const {data,error}=await backend().rpc(name,args);
 if(error||data==null)throw new Error('Server response unavailable or not confirmed. Refresh before retrying. '+(error?.message??''));
 return data;
}
async function owner(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw new Error('Sign in again.');return data.session.user.id}
export async function readNeeds():Promise<NeedData>{
 const uid=await owner(),data=await rpc('get_scansafe_need_requests');
 if(await owner()!==uid||data.owner_id!==uid||data.mode!=='staff'||typeof data.eligible!=='boolean'||!Array.isArray(data.requests)||!data.stats||typeof data.stats!=='object'||data.requests.some((r:NeedRecord)=>!validNeedTracking(r)||!validNeedPriority(r)||!validNeedRecipient(r)||!Object.hasOwn(needStatuses,r.status)||!Array.isArray(r.items)||!Number.isInteger(r.version)||r.version<1||!Number.isSafeInteger(Number(r.request_id))||Number(r.request_id)<=0||typeof r.owner_id!=='string'||typeof r.full_name!=='string'||r.items.some(i=>!i||typeof i.item_name!=='string'||typeof i.category!=='string'||!Number.isFinite(Number(i.quantity)))))throw new Error('Incomplete or mismatched needs response.');
 return data;
}
export async function updateNeed(r:NeedRecord,status:NeedStatus,response:string){
 const note=response.trim();
 if((r.fulfillment_tracking&&status==='provided'&&status!==r.status)||r.status==='cancelled'||![r.status,...transitions[r.status]].includes(status)||note.length>1000||(status==='unavailable'&&!note)||(status===r.status&&note===(r.response??'').trim()))throw new Error('Select a permitted status or enter a reply; unavailable requires a reason.');
 const data=await rpc('update_scansafe_need_request',{p_request_id:r.request_id,p_status:status,p_response:note,p_expected_version:r.version});
 if(String(data.request_id)!==String(r.request_id)||data.owner_id!==r.owner_id||!validNeedRecipient(data)||data.recipient_scope!==r.recipient_scope||data.recipient_person_id!==r.recipient_person_id||data.recipient_name!==r.recipient_name||data.recipient_relationship!==r.recipient_relationship||data.status!==status||data.assigned_staff_id!==r.assigned_staff_id||data.staff_priority!==r.staff_priority||data.priority_review_reason!==r.priority_review_reason||!Number.isInteger(data.version)||data.version<=r.version)throw new Error('Update could not be confirmed. Refresh the request before retrying.');
 return data;
}
export type Summary={groups:number;people:number;evacuees:number;pending_requests:number;occupied:number;capacity:number;spaces:number;discrepancies:number;cancelled_requests?:number};
export type Operation={operation_id:number;name:string;status:string;opened_at?:string;started_at?:string;closed_at?:string;close_reason?:string;summary?:Summary;stays?:{group_id:number;full_name:string;group_size:number;status:string;admitted_at?:string;released_at?:string;assignments?:{space_name?:string;space_code?:string;assignment_status?:string;assigned_at?:string;completed_at?:string}[];requests?:{request_id:number;status:string}[]}[]};
export type Operations={owner_id:string;mode:string;summary:Summary;current_operation:Operation|null;history:Operation[];readmission_groups:{group_id:number;full_name?:string;group_size:number}[]};
export type ClosePreview={operation_id:number;name:string;revision:string|number;summary:Summary};
const keys=['groups','people','evacuees','pending_requests','occupied','capacity','spaces','discrepancies'] as const;
function validSummary(s:Summary){return !!s&&keys.every(k=>s[k]!=null&&Number.isFinite(Number(s[k]))&&Number(s[k])>=0)}
function validOperation(o:Operation,status:string){return !!o&&Number.isSafeInteger(Number(o.operation_id))&&Number(o.operation_id)>0&&typeof o.name==='string'&&!!o.name.trim()&&o.status===status}
export async function readOperations():Promise<Operations>{
 const uid=await owner(),data=await rpc('get_scansafe_operations');
 if(await owner()!==uid||data.owner_id!==uid||data.mode!=='admin'||!validSummary(data.summary)||!Array.isArray(data.history)||!Array.isArray(data.readmission_groups)||(data.current_operation!=null&&!validOperation(data.current_operation,'active')))throw new Error('Incomplete or mismatched administrator operation data.');
 return data;
}
export async function previewClose(id:number):Promise<ClosePreview>{
 const d=await rpc('preview_close_scansafe_operation',{p_operation_id:id});
 if(Number(d.operation_id)!==Number(id)||d.revision==null||!validSummary(d.summary)||!d.name)throw new Error('Incomplete close review.');
 return d;
}
export async function startOperation(name:string,token:string){
 name=name.trim();if(!name||name.length>120||!token)throw new Error('Enter an operation name and valid request token.');
 const d=await rpc('start_scansafe_operation',{p_name:name,p_client_token:token});
 if(!validOperation(d,'active')||d.name!==name)throw new Error('Start could not be confirmed. Refresh.');
 return d;
}
export async function closeOperation(p:ClosePreview,reason:string,departed:boolean,confirmation:string,cancel:boolean){
 reason=reason.trim();
 if(!validSummary(p.summary)||p.revision==null||!departed||confirmation!=='CLOSE'||!reason||reason.length>1000||(p.summary.pending_requests>0&&!cancel))throw new Error('Complete the closure review and all required confirmations.');
 const d=await rpc('close_scansafe_operation',{p_operation_id:p.operation_id,p_expected_revision:p.revision,p_confirm_text:confirmation,p_reason:reason,p_cancel_pending:p.summary.pending_requests>0&&cancel});
 if(!validOperation(d,'closed')||Number(d.operation_id)!==Number(p.operation_id))throw new Error('Closure could not be confirmed. Refresh before retrying.');
 return d;
}
export async function reconcile(){const d=await rpc('reconcile_scansafe_occupancy');if(d.reconciled!==true)throw new Error('Recalculation not confirmed.');return d}
export async function readmitGroup(group:number,operation:number,reason:string){
 reason=reason.trim();if(!reason||reason.length>1000||!group||!operation)throw new Error('Select a returning group and provide a reason.');
 const d=await rpc('readmit_scansafe_group',{p_group_id:group,p_reason:reason});
 if(d.readmitted!==true||Number(d.group_id)!==group||Number(d.operation_id)!==operation)throw new Error('Readmission could not be confirmed. Refresh before retrying.');
 return d;
}






