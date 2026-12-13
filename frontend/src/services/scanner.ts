import {backend} from './supabase';
export type ScanLog={scan_id:number;scanned_at:string;scan_result:string;qr_value:string;full_name?:string;space_code?:string};
export async function readScanHistory():Promise<ScanLog[]>{
 const {data,error}=await backend().rpc('get_recent_scan_history',{p_limit:10});
 if(error||!Array.isArray(data))throw new Error('Scan history is unavailable.');
 return data;
}
