import {backend} from './supabase';
export type Occupant={assignment_id:number;space_id:number;group_id:number;full_name:string;group_size?:number;arrival_time?:string|null;current_status?:string;map_status?:string};
async function all<T>(table:string,columns:string,order:string,active=false){const rows:T[]=[];for(let i=0;;i+=1000){let q=backend().from(table).select(columns).order(order).range(i,i+999);if(active)q=q.eq('assignment_status','active');const {data,error}=await q;if(error)throw Error('Map records unavailable.');rows.push(...(data??[]) as unknown as T[]);if(!data||data.length<1000)return rows}}
export async function readMapOccupants():Promise<Occupant[]>{
 const sb=backend();const result=await sb.rpc('get_scansafe_active_map_occupants');
 if(!result.error){if(!Array.isArray(result.data))throw Error('Unexpected occupant response.');return result.data}
 if(!['PGRST202','42883'].includes(result.error.code))throw Error('Current occupants unavailable.');
 const assignments=await all<{assignment_id:number;space_id:number;group_id:number;occupant_count:number}>('accommodation_assignments','assignment_id,space_id,group_id,occupant_count','assignment_id',true);
 const metadata=await all<{group_id:number;full_name:string;current_status:string}>('evacuees','group_id,full_name,current_status','evacuee_id').catch(()=>[]);
 const m=new Map<string,typeof metadata[number]>();for(const row of metadata)if(!m.has(String(row.group_id)))m.set(String(row.group_id),row);
 return assignments.map(a=>({...a,group_size:a.occupant_count,full_name:m.get(String(a.group_id))?.full_name??'Group '+a.group_id,current_status:m.get(String(a.group_id))?.current_status}));
}
export function checkedIn(o:Occupant){return !!o.arrival_time||o.map_status==='checked_in'||o.current_status==='checked_in'}

