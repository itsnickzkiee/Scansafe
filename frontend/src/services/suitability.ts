import {backend} from './supabase';
import {assistance} from './household';
export type Suitability={viewer_id:string;group_id:number;roster_state:'legacy'|'verified'|'reconciliation_required';requires_accessibility:boolean;assistance_counts:Record<string,number>};
export async function readSuitability(groupId:number):Promise<Suitability>{
 if(!Number.isSafeInteger(groupId)||groupId<1)throw Error('Invalid household.');
 const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;
 if(before.error||!uid)throw Error('Sign in again.');
 const {data:d,error}=await sb.rpc('get_scansafe_group_suitability',{p_group_id:groupId});
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed.');
 if(error)throw Error('Household suitability unavailable.');
 if(d?.viewer_id!==uid||d.group_id!==groupId||!['legacy','verified','reconciliation_required'].includes(d.roster_state)||typeof d.requires_accessibility!=='boolean'||!d.assistance_counts||typeof d.assistance_counts!=='object'||Array.isArray(d.assistance_counts)||Object.entries(d.assistance_counts).some(([k,v])=>!assistance.includes(k as typeof assistance[number])||typeof v!=='number'||!Number.isSafeInteger(v)||v<1||v>50))throw Error('Household suitability response could not be confirmed.');
 return d;
}

