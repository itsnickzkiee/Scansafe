import { createClient } from '@supabase/supabase-js';
import { trackedFetch } from './requestDiagnostics';
const url=import.meta.env.VITE_SUPABASE_URL?.trim();
const key=import.meta.env.VITE_SUPABASE_ANON_KEY?.trim();
export const supabase=url&&key?createClient(url,key,{global:{fetch:trackedFetch},auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:false,storageKey:'scansafe-react-auth'}}):null;
export function backend(){if(!supabase)throw new Error('Supabase connection is not configured.');return supabase;}
export type Profile={id:string;full_name:string;role:string};
export async function readProfile(id:string):Promise<Profile>{
 const sb=backend();
 const {data,error}=await sb.rpc('get_my_profile');
 if(error && !['PGRST202','42883'].includes(error.code))throw new Error('Unable to load your account profile.');
 const p=Array.isArray(data)?data[0]:data;
 if(p?.id===id && p.role)return p as Profile;
 if(p?.id&&p.id!==id)throw new Error('Profile ownership mismatch.');
 const fallback=await sb.from('profiles').select('id,full_name,role').eq('id',id).maybeSingle();
 if(fallback.error||!fallback.data||fallback.data.id!==id)throw new Error('No linked ScanSafe profile was found.');
 return fallback.data as Profile;
}
export type LiveSpace={space_id:number;space_code:string;space_name:string;space_type?:string;capacity:number;current_occupancy:number;is_primary:boolean;status:string;shelter_id:number};
export async function readSpaces():Promise<LiveSpace[]>{
 const rows:LiveSpace[]=[];
 for(let offset=0;;offset+=1000){
 const {data,error}=await backend().from('accommodation_spaces').select('space_id,space_code,space_name,space_type,capacity,current_occupancy,is_primary,status,shelter_id').order('space_id').range(offset,offset+999);
 if(error)throw new Error('Unable to load accommodation records'+(/^[A-Z0-9]{4,12}$/.test(error.code??'')?' ('+error.code+')':'')+'.');
 rows.push(...(data??[]) as LiveSpace[]);
 if(!data||data.length<1000)return rows;
 }
}
export async function readDashboard(){
 const sb=backend();
 const [pending,approved,spaces]=await Promise.allSettled([
 sb.from('evacuees').select('evacuee_id',{count:'exact',head:true}).eq('approval_status','pending'),
 sb.from('evacuees').select('evacuee_id',{count:'exact',head:true}).eq('approval_status','approved'),
 readSpaces()]);
 const warnings:string[]=[];
 const count=(r:typeof pending,label:string)=>{if(r.status==='fulfilled'&&!r.value.error&&typeof r.value.count==='number')return r.value.count;warnings.push(label+' unavailable.');return null};
 const p=count(pending,'Pending registrations'),a=count(approved,'Approved records');
 const active=spaces.status==='fulfilled'?spaces.value.filter(s=>s.status!=='inactive'):null;
 if(!active)warnings.push('Accommodation totals unavailable.');
 return {pending:p,approved:a,capacity:active?active.reduce((n,s)=>n+Number(s.capacity),0):null,occupied:active?active.reduce((n,s)=>n+Number(s.current_occupancy),0):null,available:active?active.filter(s=>s.is_primary&&Number(s.capacity)>Number(s.current_occupancy)).length:null,warnings};
}



