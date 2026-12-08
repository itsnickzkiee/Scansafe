import {backend} from './supabase';
import type {VerificationPacket,VerificationChecks} from './registrations';
import {assistance} from './household';
export type ReconcilePerson={person_id:string;full_name:string;relationship:string};
export type ReconcileRequest={request_id:number;category:'identity'|'assistance';reason:string;roster_revision:number};
export type ReconcilePacket={viewer_id:string;evacuee_id:number;action:'legacy_verification'|'same_person_correction'|null;blocker:string|null;people:ReconcilePerson[];requests:ReconcileRequest[];history:{event_id:number;action:string;new_revision:number;reason:string;created_at:string}[]};
export type ReconcileInput={request_id:number|null;person_id:string|null;name:string|null;categories:string[]|null;notes:string|null;reason:string};
const id=(n:unknown)=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0;
const uuid=(s:unknown)=>typeof s==='string'&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
async function rpc(name:string,args:Record<string,unknown>){const {data,error}=await backend().rpc(name,args);if(error)throw Error(error.code==='40001'?'Record changed. Close and reopen review.':error.message??'Reconciliation not confirmed.');return data}
export async function readReconciliation(idValue:number):Promise<ReconcilePacket>{
 const uid=await viewer(),d=await rpc('get_scansafe_reconciliation',{p_evacuee_id:idValue});
 if(await viewer()!==uid||!d||d.viewer_id!==uid||d.evacuee_id!==idValue||![null,'legacy_verification','same_person_correction'].includes(d.action)||(d.blocker!==null&&typeof d.blocker!=='string')||(!d.action&&!d.blocker)||(d.action&&d.blocker)||!Array.isArray(d.people)||d.people.some((p:ReconcilePerson)=>!uuid(p.person_id)||typeof p.full_name!=='string'||typeof p.relationship!=='string')||new Set(d.people.map((p:ReconcilePerson)=>p.person_id)).size!==d.people.length||!Array.isArray(d.requests)||d.requests.some((r:ReconcileRequest)=>!id(r.request_id)||!['identity','assistance'].includes(r.category)||typeof r.reason!=='string'||(!Number.isSafeInteger(r.roster_revision)||r.roster_revision<0))||!Array.isArray(d.history))throw Error('Reconciliation response could not be verified.');
 return d;
}
export async function applyReconciliation(d:ReconcilePacket,p:VerificationPacket,checks:VerificationChecks,input:ReconcileInput){
 const uid=await viewer(),h=p.household;
 if(uid!==d.viewer_id||uid!==p.viewer_id||d.evacuee_id!==p.evacuee_id||!d.action||d.blocker||!h||!p.roster_ready||!p.id_ready||p.duplicate_count!==0||!checks.identity||!checks.address||!checks.household||!checks.assistance||!input.reason.trim()||input.reason.trim().length>500)throw Error('Complete the current review and all checks first.');
 if(d.action==='legacy_verification'){
  if([input.request_id,input.person_id,input.name,input.categories,input.notes].some(x=>x!==null)||d.requests.length)throw Error('Review outstanding requests before legacy verification.');
 }else{
  const r=d.requests.find(x=>x.request_id===input.request_id&&x.roster_revision===h.revision),index=d.people.findIndex(x=>x.person_id===input.person_id),person=d.people[index],member=h.members[index];
  if(!r||!person||!member||d.people.length!==h.declared_size||member.full_name!==person.full_name||member.relationship!==person.relationship)throw Error('Select a current request and matching verified individual.');
  if(r.category==='identity'){
   if(index===0||!input.name?.trim()||input.name.trim()===person.full_name||input.name.trim().length>150||input.categories!==null||input.notes!==null)throw Error('Only a non-representative name spelling correction is supported.');
  }else if(input.name!==null||!Array.isArray(input.categories)||input.categories.some(c=>!assistance.includes(c as typeof assistance[number]))||typeof input.notes!=='string'||input.notes.trim().length>500)throw Error('Check the assistance correction.');
 }
 const result=await rpc('apply_scansafe_roster_reconciliation',{p_evacuee_id:d.evacuee_id,p_token:p.review_token,p_checks:checks,p_request_id:input.request_id,p_person:input.person_id,p_name:input.name?.trim()??null,p_categories:input.categories,p_notes:input.notes?.trim()??null,p_reason:input.reason.trim()});
 if(await viewer()!==uid||result?.evacuee_id!==d.evacuee_id||result.action!==d.action||result.roster_revision!==h.revision+(d.action==='same_person_correction'?1:0)||result.verified_count!==h.declared_size||result.barcode_unchanged!==true)throw Error('Reconciliation outcome not confirmed. Reopen review.');
 return result;
}


