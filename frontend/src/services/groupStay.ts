import {backend} from './supabase';
export type StayInfo={group_id?:number;stay_status?:string;display_status?:string;arrival_time?:string|null;departure_time?:string|null;stay_duration_seconds?:number|null;space_name?:string|null;shelter_name?:string|null;readmission_ready?:boolean;cooldown_until?:string|null;cooldown_remaining_seconds?:number;previous_stay?:{arrival_time?:string|null;departure_time?:string|null;space_name?:string|null;release_reason?:string|null;stay_duration_seconds?:number|null}|null};
export async function readGroupStay(group:number):Promise<StayInfo>{
 if(!Number.isSafeInteger(group)||group<=0)throw Error('Invalid group ID.');
 const {data,error}=await backend().rpc('get_scansafe_staff_group_stay',{p_group_id:group});
 if(error)throw Error('Shelter stay unavailable ('+(error.code??'unknown')+').');
 if(!data||typeof data!=='object'||Array.isArray(data)||(data.group_id!=null&&Number(data.group_id)!==group))throw Error('Stay response does not match the selected group.');
 return data;
}

