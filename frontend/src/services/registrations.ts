import { backend } from './supabase';

export type RecordRow = {
 evacuee_id:number; group_id?:number; registration_code:string; full_name:string;
 email?:string; age?:number; birth_date?:string|null; id_capture_required?:boolean; gender?:string; group_size?:number;
 address?:string; barangay?:string; city?:string; needs_summary?:string;
 approval_status:string; current_status:string; stay_status?:string;
 barcode_value?:string|null; assigned_space_name?:string|null; assigned_space_code?:string|null;
 registered_at?:string; arrival_time?:string|null; departure_time?:string|null;
 contact_number?:string; phone?:string; emergency_contact?:string;
 valid_id_type?:string; valid_id_number?:string; accessibility_required?:boolean;
};
type Media = { path:string; uploaded_at?:string }|null;
export type Review = {evacuee:RecordRow; group?:{group_size:number}; needs?:{need_type?:string;description?:string}[]; valid_id:Media; valid_id_back?:Media; id_capture_mode?:'separate'|'legacy'|'missing'; id_capture_requires_back?:boolean; profile_photo:Media};
export type History = {review_id:number;action:string;actor_name:string;issues?:string[];note?:string;revision?:number;created_at:string;snapshot?:Record<string,unknown>};
export const reviewIssues = {invalid_id:'Invalid ID',id_unreadable:'ID image unreadable',id_mismatch:'ID mismatch',missing_information:'Missing information',address_verification:'Address needs verification',other:'Other'} as const;
export type Issue=keyof typeof reviewIssues;
export function label(value:unknown){return value==null||value===''?'Not provided':String(value).replaceAll('_',' ').replace(/^./,c=>c.toUpperCase())}
export function coverage(r:RecordRow){return /\babangan (?:norte|sur)\b/i.test(r.barangay||r.address||'')&&/\bmarilao\b/i.test(r.city||r.address||'')?'Within coverage':'Requires verification'}
export function recordStatus(r:RecordRow){return r.approval_status==='approved'?label(r.current_status==='registered'?'approved':r.current_status):label(r.approval_status)}
export function isMissingRpc(error:{code?:string}){return ['PGRST202','42883'].includes(error.code||'')}
async function readAll<T>(table:string,columns:string,order:string):Promise<T[]>{
 const out:T[]=[];
 for(let start=0;;start+=1000){
 const {data,error}=await backend().from(table).select(columns).order(order).range(start,start+999);
 if(error)throw new Error('Unable to load '+table.replaceAll('_',' ')+'.');
 out.push(...(data??[]) as unknown as T[]);
 if(!data||data.length<1000)return out;
 }
}
export async function readDirectory():Promise<{rows:RecordRow[];warnings:string[]}>{
 const {data,error}=await backend().rpc('scansafe_admin_dashboard_snapshot');
 if(!error){
 if(!Array.isArray(data?.evacuees))throw new Error('Unexpected database snapshot response.');
 if(data.evacuees.some((r:RecordRow)=>!r||!Number.isSafeInteger(Number(r.evacuee_id))||typeof r.full_name!=="string"||typeof r.approval_status!=="string"))throw Error("Invalid registration snapshot records.");
 return {rows:data.evacuees.map((r:RecordRow)=>({...r,evacuee_id:Number(r.evacuee_id)})),warnings:Array.isArray(data.warnings)?data.warnings.map(String):[]};
 }
 if(!isMissingRpc(error))throw new Error('Unable to load the database snapshot.');
 const rows=await readAll<RecordRow>('evacuees','*','evacuee_id');
 const [barcodes,assignments,spaces]=await Promise.allSettled([
 readAll<{evacuee_id:number;barcode_value:string;status:string}>('barcodes','evacuee_id,barcode_value,status','evacuee_id'),
 readAll<{group_id:number;space_id:number;assignment_status:string}>('accommodation_assignments','group_id,space_id,assignment_status','group_id'),
 readAll<{space_id:number;space_code:string;space_name:string}>('accommodation_spaces','space_id,space_code,space_name','space_id')]);
 const warnings:string[]=[];
 if(barcodes.status==='rejected')warnings.push('Barcode records unavailable.');
 if(assignments.status==='rejected'||spaces.status==='rejected')warnings.push('Accommodation records unavailable.');
 const b=new Map(barcodes.status==='fulfilled'?barcodes.value.filter(x=>x.status==='active').map(x=>[String(x.evacuee_id),x.barcode_value]):[]);
 const a=new Map(assignments.status==='fulfilled'?assignments.value.filter(x=>x.assignment_status==='active').map(x=>[String(x.group_id),String(x.space_id)]):[]);
 const s=new Map(spaces.status==='fulfilled'?spaces.value.map(x=>[String(x.space_id),x]):[]);
 return {rows:rows.map(r=>{const space=s.get(a.get(String(r.group_id))??"");return {...r,barcode_value:r.approval_status==='approved'?b.get(String(r.evacuee_id))??null:null,assigned_space_name:space?.space_name,assigned_space_code:space?.space_code}}),warnings};
}
export async function readReview(id:number):Promise<Review>{
 const {data,error}=await backend().rpc('get_scansafe_registration_details',{p_evacuee_id:id});
 if(error)throw new Error('Complete registration review is unavailable ('+(error.code??'unknown')+'). Review actions disabled.');
 if(Number(data?.evacuee?.evacuee_id)!==id)throw new Error('Registration response does not match the selected record.');
 return data as Review;
}
export async function readHistory(id:number):Promise<History[]>{
 const {data,error}=await backend().rpc('get_scansafe_registration_review_history',{p_evacuee_id:id});
 if(error||!Array.isArray(data))throw new Error('Review history is unavailable ('+(error?.code??'invalid response')+').');
 return data;
}
export async function mediaPreview(path:string){
 const {data,error}=await backend().storage.from('scansafe-account-media').createSignedUrl(path,300);
 if(error||!data?.signedUrl)throw new Error('Image preview unavailable.');
 return data.signedUrl;
}
export async function decide(id:number,decision:'approve'|'reject',issues:Issue[],note:string){
 if(!Number.isSafeInteger(id)||id<=0)throw Error('Invalid registration ID.');
 if(decision==='reject'&&(!issues.length||issues.some(i=>!Object.hasOwn(reviewIssues,i))||(issues.includes('other')&&!note.trim())||note.length>1000))throw Error('Select valid correction reasons and add a note when required.');
 const fresh=await readReview(id);
 if(fresh.evacuee.approval_status!=='pending')throw new Error('Registration is no longer pending. Refresh before reviewing again.');
 const sb=backend();
 const result=decision==='approve'?await sb.rpc('approve_evacuee_registration',{p_evacuee_id:id}):await sb.rpc('reject_evacuee_registration_v2',{p_evacuee_id:id,p_issues:issues,p_note:note.trim()||null});
 if(result.error)throw new Error('Decision could not be confirmed: '+result.error.message+'. Refresh the record before retrying.');
 if(decision==='approve'){
  if(typeof result.data!=='string'||!result.data.trim())throw Error('Approval result could not confirm barcode issuance; reopen the refreshed record to verify barcode issuance.');
  return 'Approval saved; barcode returned by the backend.';
 }
 if(result.data?.rejected!==true||Number(result.data?.evacuee_id)!==id)throw Error('Rejection result could not be confirmed. Reopen the record before retrying.');
 return 'Registration rejected for correction; notification recorded by the backend.';
}




export type VerificationChecks={identity:boolean;address:boolean;household:boolean;assistance:boolean;possible_identity_reviewed?:boolean;possible_identity_reason?:string};
export type VerificationPacket={viewer_id:string;evacuee_id:number;review:Review;household:import('./household').Household|null;review_token:string;required:boolean;roster_ready:boolean;id_ready:boolean;duplicate_count:number;possible_identity_count?:number;id_number_format_valid?:boolean;last_verification:{reviewed_at:string;registration_revision:number;roster_revision:number}|null};
export async function readVerification(id:number):Promise<VerificationPacket>{
 const sb=backend(),s=await sb.auth.getSession(),uid=s.data.session?.user.id;
 if(s.error||!uid)throw Error('Sign in again.');
 const {data,error}=await sb.rpc('get_scansafe_registration_verification',{p_evacuee_id:id});
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed. Sign in again.');
 if(error)throw Error('Verification data unavailable ('+(error.code??'unknown')+').');
 if(data?.viewer_id!==uid||Number(data.evacuee_id)!==id||Number(data.review?.evacuee?.evacuee_id)!==id||typeof data.review_token!=='string'||! /^[a-f0-9]{32}$/.test(data.review_token)||typeof data.required!=='boolean'||typeof data.id_ready!=='boolean'||typeof data.roster_ready!=='boolean'||!Number.isSafeInteger(data.duplicate_count)||data.duplicate_count<0||(data.possible_identity_count!==undefined&&(!Number.isSafeInteger(data.possible_identity_count)||data.possible_identity_count<0))||(data.id_number_format_valid!==undefined&&typeof data.id_number_format_valid!=='boolean')|| (data.household&&(data.household.viewer_id!==uid||Number(data.household.evacuee_id)!==id||!Array.isArray(data.household.members)))||(data.roster_ready&&(!data.household||data.household.status!=='reported'||data.household.members.length!==data.household.declared_size||!data.household.contact))||(data.id_ready&&(!data.review.valid_id?.path||data.review.id_capture_requires_back===true&&!data.review.valid_id_back?.path)))throw Error('Verification response could not be confirmed.');
 return data as VerificationPacket;
}
export async function decideVerified(packet:VerificationPacket,action:'approve'|'reject',checks:VerificationChecks,issues:Issue[],note:string){
 if(packet.review.evacuee.approval_status!=='pending')throw Error('Registration is no longer pending.');
 if(action==='approve'&&(!packet.roster_ready||!packet.id_ready||packet.duplicate_count!==0||!checks.identity||!checks.address||!checks.household||!checks.assistance))throw Error('Complete all review checks and resolve missing information or duplicate ID.');
 if(action==='approve'&&((packet.review.evacuee.id_capture_required&&packet.id_number_format_valid!==true)||((packet.possible_identity_count??0)>0&&(!checks.possible_identity_reviewed||!checks.possible_identity_reason?.trim()||checks.possible_identity_reason.trim().length>500))))throw Error('Complete the identity number and possible matching identity review.');
 if(action==='reject'&&(!issues.length||issues.some(i=>!Object.hasOwn(reviewIssues,i))||(issues.includes('other')&&!note.trim())||note.length>1000))throw Error('Select valid correction reasons and add a note when required.');
 const sb=backend(),s=await sb.auth.getSession();
 if(s.error||s.data.session?.user.id!==packet.viewer_id)throw Error('Account changed.');
 const {data,error}=await sb.rpc('decide_scansafe_registration_v3',{p_evacuee_id:packet.evacuee_id,p_review_token:packet.review_token,p_action:action,p_checks:checks,p_issues:issues,p_note:note.trim()||null});
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==packet.viewer_id)throw Error('Account changed. Reopen the record.');
 if(error)throw Error(error.code==='40001'?'Registration details changed. Reopen review before deciding.':'Decision not confirmed: '+(error.message??'Request failed.'));
 if(Number(data?.evacuee_id)!==packet.evacuee_id||(action==='approve'?(data.approved!==true||data.barcode_issued!==true):data.rejected!==true))throw Error('Decision response not confirmed. Reopen review.');
 return action==='approve'?'Verified registration approved; barcode issuance confirmed by the backend.':'Correction request recorded by the backend.';
}
