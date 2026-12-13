import {backend} from './supabase';
export type MemberSmsContact={person_id:string;full_name:string;relationship:string;masked_number:string|null;enabled:boolean};
export type MemberSmsPacket={owner_id:string;evacuee_id:number;state:string;members:MemberSmsContact[]};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function verifyOwner(owner:string){const {data,error}=await backend().auth.getSession();if(error||!owner||data.session?.user.id!==owner)throw Error('Account changed. Sign in again.')}
export function validMemberSmsNumber(s:string){return /^09[0-9]{9}$/.test(s.trim())}
export function parseMemberSmsPacket(d:unknown,owner:string,id:number):MemberSmsPacket{
 const p=d as MemberSmsPacket;
 if(!p||p.owner_id!==owner||p.evacuee_id!==id||!['verified','awaiting_registration_approval','legacy_verification_required','reconciliation_required'].includes(p.state)||!Array.isArray(p.members)||(p.state!=='verified'&&p.members.length!==0)||p.members.some(m=>!m||!uuid.test(m.person_id)||typeof m.full_name!=='string'||typeof m.relationship!=='string'||typeof m.enabled!=='boolean'||(m.enabled?!/^\*{7}[0-9]{4}$/.test(m.masked_number??''):m.masked_number!==null))||new Set(p.members.map(m=>m.person_id)).size!==p.members.length)throw Error('Member SMS settings could not be confirmed.');
 return p;
}
export async function readMemberSmsContacts(owner:string,id:number){await verifyOwner(owner);const {data,error}=await backend().rpc('get_scansafe_member_sms_contacts');await verifyOwner(owner);if(error)throw Error('Member SMS settings unavailable.');return parseMemberSmsPacket(data,owner,id)}
export async function saveMemberSmsContact(owner:string,id:number,person:string,number:string,consent:boolean){if(!uuid.test(person)||(!consent&&number!=='')||(consent&&!validMemberSmsNumber(number)))throw Error('Enter a valid number and confirm consent.');await verifyOwner(owner);const {data,error}=await backend().rpc('set_scansafe_member_sms_contact',{p_person:person,p_number:number.trim(),p_consent:consent});await verifyOwner(owner);if(error)throw Error('SMS preference was not confirmed. Refresh before retrying.');const p=parseMemberSmsPacket(data,owner,id),m=p.members.find(x=>x.person_id===person);if(!m||m.enabled!==consent||(consent&&m.masked_number!=='*******'+number.trim().slice(-4)))throw Error('SMS preference receipt not confirmed.');return p}
