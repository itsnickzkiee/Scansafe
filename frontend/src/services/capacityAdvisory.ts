import {backend} from './supabase';
export type AdvisorySpace={space_id:number;shelter_id:number;space_code:string;space_name:string;capacity:number;reserved:number};
export type Advisory={viewer_id:string;advisory_percent:number;version:number;active_count:number;spaces:AdvisorySpace[]};
const int=(v:unknown,min=0,max=Number.MAX_SAFE_INTEGER)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=min&&v<=max;
export async function readCapacityAdvisory():Promise<Advisory>{
 const sb=backend(),start=await sb.auth.getSession(),uid=start.data.session?.user.id;if(start.error||!uid)throw Error('Sign in again.');
 const {data:d,error}=await sb.rpc('get_scansafe_capacity_advisory');const end=await sb.auth.getSession();
 if(error||end.error||end.data.session?.user.id!==uid||!d||d.viewer_id!==uid||!int(d.advisory_percent,50,99)||!int(d.version,1)||!int(d.active_count)||!Array.isArray(d.spaces)||d.spaces.length>d.active_count||d.spaces.some((s:AdvisorySpace)=>!s||!int(s.space_id,1)||!int(s.shelter_id,1)||typeof s.space_code!=='string'||typeof s.space_name!=='string'||!int(s.capacity,1)||!int(s.reserved,0,s.capacity)||s.reserved*100<s.capacity*d.advisory_percent)||new Set(d.spaces.map((s:AdvisorySpace)=>s.space_id)).size!==d.spaces.length)throw Error('Shared capacity advisory unavailable.');
 return d;
}

