import {backend} from './supabase';
import type {HouseholdLookup} from './householdAttendance';

export type ScannerAllocation={kind:'whole'|'no_whole_space';groupId:number;reviewToken:string;spaceName?:string;spaceCode?:string;reason:string;requiresAccessibility:boolean};
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}

export async function readScannerAllocation(packet:HouseholdLookup):Promise<ScannerAllocation>{
 if(!packet.valid||packet.mode!=='members'||packet.reserved_capacity!==0||!Number.isSafeInteger(packet.group_id)||!Number.isSafeInteger(packet.group_size)||!packet.review_token)throw Error('Unassigned verified household required.');
 const uid=await viewer();if(uid!==packet.viewer_id)throw Error('Account changed.');
 const {data:d,error}=await backend().rpc('gbeaa_recommend_space',{p_group_id:packet.group_id});
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error('GBEAA recommendation unavailable. No assignment has been made.');
 if(!d||d.algorithm!=='GBEAA'||d.group_id!==packet.group_id||d.group_size!==packet.group_size||typeof d.recommended!=='boolean'||typeof d.reason!=='string'||!d.reason.trim())throw Error('GBEAA recommendation could not be confirmed.');
 if(typeof d.requires_accessibility!=='boolean')throw Error(d.recommended?'Accessibility requirement could not be confirmed.':d.reason+' Rescan before proceeding.');
 if(d.recommended&&(!Number.isSafeInteger(d.space_id)||d.space_id<1||typeof d.space_name!=='string'||typeof d.space_code!=='string'||!Number.isSafeInteger(d.available_before)||d.available_before<packet.group_size!||(d.requires_accessibility&&d.accessible!==true)))throw Error('Recommended space could not be confirmed.');
 if(!d.recommended&&d.candidate_count!==0)throw Error('No-space result could not be confirmed. Rescan before proceeding.');
 return {kind:d.recommended?'whole':'no_whole_space',groupId:packet.group_id!,reviewToken:packet.review_token,spaceName:d.recommended?d.space_name:undefined,spaceCode:d.recommended?d.space_code:undefined,reason:d.reason,requiresAccessibility:d.requires_accessibility};
}

export function scannerArrivalAllowed(packet:HouseholdLookup|null,allocation:ScannerAllocation|null){
 if(!packet?.valid||packet.mode!=='members')return false;
 if(packet.reserved_capacity===packet.group_size&&Number.isSafeInteger(packet.group_size)&&packet.group_size!>0)return true;
 return packet.reserved_capacity===0&&allocation?.kind==='whole'&&allocation.groupId===packet.group_id&&allocation.reviewToken===packet.review_token;
}

