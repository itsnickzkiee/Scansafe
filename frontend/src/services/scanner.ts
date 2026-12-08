import {backend} from './supabase';
export type ScanResult={valid:boolean;result?:string;message?:string;scan_state?:string;assignment_state?:string;assignment_message?:string;full_name?:string;age?:number;gender?:string;needs_summary?:string;approval_status?:string;qr_value?:string;stay_duration_seconds?:number;readmission_confirmed?:boolean;evacuee_id?:number;group_id?:number;group_size?:number;space_code?:string;space_name?:string;shelter_name?:string;arrival_time?:string;departure_time?:string;cooldown_remaining_seconds?:number;previous_space?:string;assignment?:{space_name?:string;space_code?:string;shelter_name?:string}|null};
export type ScanLog={scan_id:number;scanned_at:string;scan_result:string;qr_value:string;full_name?:string;space_code?:string};
export async function scanCode(raw:string):Promise<ScanResult>{
 const code=raw.trim();if(!code)throw new Error('Enter or scan a barcode.');
 const {data,error}=await backend().rpc('scan_and_assign_evacuee',{p_barcode_value:code});
 if(error)throw new Error('Scan could not be confirmed. Refresh the record before retrying. '+error.message);
 if(typeof data?.valid!=='boolean')throw new Error('Unexpected scan response. Check the recorded stay before retrying.');
 return data;
}
export async function readmission(raw:string,previous:ScanResult):Promise<ScanResult>{
 if(previous.valid!==true||previous.scan_state!=='ready_for_readmission')throw new Error('Readmission eligibility has not been confirmed.');
 const code=raw.trim();if(!code)throw new Error('Barcode is missing.');
 const {data,error}=await backend().rpc('confirm_scansafe_readmission',{p_barcode_value:code});
 if(error||data?.valid!==true||data.readmission_confirmed!==true||(previous.group_id!=null&&Number(data.group_id)!==Number(previous.group_id)))throw new Error('Readmission could not be confirmed. Check the recorded stay before retrying.');
 return data;
}
export async function readScanHistory():Promise<ScanLog[]>{
 const {data,error}=await backend().rpc('get_recent_scan_history',{p_limit:10});
 if(error||!Array.isArray(data))throw new Error('Scan history is unavailable.');
 return data;
}
export function scanTitle(r:ScanResult){
 if(!r.valid)return 'Barcode not verified';
 switch(r.scan_state){
 case 'checked_in':return 'Checked in';
 case 'already_checked_in':return 'Already checked in';
 case 'ready_for_readmission':return 'Ready for readmission';
 case 'recently_released':return 'Readmission cooldown active';
 case 'released':return 'Released';
 default:return 'Verified - review assignment status';
 }
}


export function scanTone(r:ScanResult):'success'|'warning'|'error'|'neutral'{
 if(!r.valid)return 'error';
 if(r.scan_state==='checked_in')return 'success';
 if(r.scan_state==='ready_for_readmission'||r.scan_state==='already_checked_in'||r.scan_state==='recently_released'||r.scan_state==='released')return 'warning';
 return 'neutral';
}

