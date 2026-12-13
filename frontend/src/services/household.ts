import {backend} from './supabase';
export const assistance=['mobility','medical','maternal','infant','senior','sensory','medication','other'] as const;
export const relationships=['Spouse','Child','Parent','Sibling','Grandparent','Grandchild','Guardian','Other'];
export const genders=['Male','Female','Other','Prefer not to say','Not recorded'];
export type Member={member_id?:number;ordinal:number;full_name:string;birth_date:string|null;gender:string;relationship:string;assistance_categories:string[];assistance_notes:string};
export type Contact={primary_contact:string;alternate_contact:string;emergency_name:string;emergency_contact:string;emergency_relationship:string};
export type Household={viewer_id:string;evacuee_id:number;group_id:number;declared_size:number;representative:{full_name:string;age:number|null;birth_date:string|null;gender:string|null};legacy_contact:string|null;legacy_emergency_contact:string|null;revision:number;submitted_at:string|null;submitted_size:number|null;status:'not_submitted'|'reported'|'needs_update';contact:Contact|null;members:Member[]};
async function session(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
function verify(d:Household,viewer:string,id:number):Household{
 if(!d||d.viewer_id!==viewer||Number(d.evacuee_id)!==id||!Number.isSafeInteger(Number(d.group_id))||!Number.isInteger(d.declared_size)||d.declared_size<1||d.declared_size>50||!Number.isInteger(d.revision)||d.revision<0||!['not_submitted','reported','needs_update'].includes(d.status)||!d.representative||typeof d.representative.full_name!=='string'||!Array.isArray(d.members)||d.members.some((m,i)=>!m||m.ordinal!==i+1||typeof m.full_name!=='string'||!Array.isArray(m.assistance_categories))||(d.status==='reported'&&(d.members.length!==d.declared_size||!d.contact||d.revision<1)))throw Error('Household response could not be verified.');
 return d;
}
export async function readHousehold(id:number,staff=false):Promise<Household>{
 const uid=await session();
 const {data,error}=await backend().rpc('get_scansafe_household',staff?{p_evacuee_id:id}:{});
 if(await session()!==uid)throw Error('Account changed. Sign in again.');
 if(error)throw Error('Household roster unavailable ('+(error.code??'unknown')+').');
 return verify(data,uid,id);
}
export function createDraft(d:Household){
 const members:Member[]=Array.from({length:d.declared_size},(_,i)=>{
 const existing=d.members[i];return {ordinal:i+1,full_name:i===0?d.representative.full_name:existing?.full_name??'',birth_date:i===0&&d.representative.birth_date?d.representative.birth_date:existing?.birth_date??null,gender:existing?.gender??(i===0&&genders.includes(d.representative.gender??'')?d.representative.gender!:'Not recorded'),relationship:i===0?'Representative':existing?.relationship??'',assistance_categories:[...(existing?.assistance_categories??[])],assistance_notes:existing?.assistance_notes??''};
 });
 const contact:Contact={primary_contact:d.contact?.primary_contact??d.legacy_contact??'',alternate_contact:d.contact?.alternate_contact??'',emergency_name:d.contact?.emergency_name??'',emergency_contact:d.contact?.emergency_contact??'',emergency_relationship:d.contact?.emergency_relationship??''};
 return {members,contact};
}
const phone=(x:string)=>/^09\d{9}$/.test(x.trim());
export function validateRoster(d:Pick<Household,"declared_size"|"representative">,members:Member[],contact:Contact){
 if(members.length!==d.declared_size)throw Error('Complete exactly the declared number of members.');
 const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Manila',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 members.forEach((m,i)=>{
 if(m.ordinal!==i+1||!m.full_name.trim()||m.full_name.trim().length>150||!/^[\p{L}\p{M}][\p{L}\p{M} .,'’\-]*$/u.test(m.full_name.trim())||(i===0?m.full_name!==d.representative.full_name||m.relationship!=='Representative':!relationships.includes(m.relationship))||!genders.includes(m.gender)||(i>0&&!m.birth_date)||(m.birth_date&&(!/^\d{4}-\d{2}-\d{2}$/.test(m.birth_date)||!Number.isFinite(Date.parse(m.birth_date))||new Date(m.birth_date).toISOString().slice(0,10)!==m.birth_date||m.birth_date>today||Number(m.birth_date.slice(0,4))<Number(today.slice(0,4))-121))||m.assistance_notes.trim().length>500||m.assistance_categories.some(c=>!assistance.includes(c as typeof assistance[number])))throw Error('Check member '+(i+1)+' details, birth date and relationship.');
 });
 if(!phone(contact.primary_contact)||contact.alternate_contact.trim()&&!phone(contact.alternate_contact))throw Error('Enter an 11-digit Philippine mobile number starting with 09. Alternate number is optional.');
 const emergency=[contact.emergency_name,contact.emergency_contact,contact.emergency_relationship].map(s=>s.trim());
 if(emergency.some(Boolean)&&(!emergency.every(Boolean)||!phone(emergency[1])||emergency[0].length>150||emergency[2].length>80))throw Error('Complete all emergency contact fields with a valid 11-digit mobile number, or select None.');
}
export async function submitRoster(d:Household,members:Member[],contact:Contact){
 validateRoster(d,members,contact);const uid=await session();if(uid!==d.viewer_id)throw Error('Account changed.');
 const {data,error}=await backend().rpc('submit_scansafe_household',{p_expected_revision:d.revision,p_members:members.map(m=>({full_name:m.full_name.trim(),birth_date:m.birth_date||null,gender:m.gender,relationship:m.relationship,assistance_categories:m.assistance_categories,assistance_notes:m.assistance_notes.trim()})),p_contact:Object.fromEntries(Object.entries(contact).map(([k,v])=>[k,v.trim()]))});
 if(await session()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.code==='40001'?'Roster changed on the server. Refresh before editing again.':'Roster submission could not be confirmed ('+(error.code??'unknown')+'). Reload before retrying.');
 const result=verify(data,uid,d.evacuee_id);if(result.revision!==d.revision+1||result.status!=='reported'||Number(result.group_id)!==Number(d.group_id)||result.declared_size!==d.declared_size)throw Error('Submission not confirmed. Reload before retrying.');
 return result;
}



