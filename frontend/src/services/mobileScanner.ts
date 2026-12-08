import {backend} from './supabase';
export type ScannerCapture={id:string;name:string|null;valid:boolean;captured_at:string;barcode?:string};
export type ScannerReply={status:string;session_id?:string;code?:string;token?:string;pair_expires?:string;expires_at?:string;rows?:ScannerCapture[];id?:string;name?:string;valid?:boolean;captured_at?:string};
export async function mobileScanner(owner:string,action:string,args:{session?:string;token?:string;code?:string;request?:string}={}):Promise<ScannerReply>{
 const sb=backend();const verify=async()=>{const {data,error}=await sb.auth.getSession();if(error||data.session?.user.id!==owner)throw Error('Account changed. Sign in again.')};await verify();
 const {data,error}=await sb.rpc('scansafe_mobile_scanner',{p_action:action,p_session:args.session??null,p_token:args.token??null,p_code:args.code??null,p_request:args.request??null});await verify();
 if(error||!data||typeof data.status!=='string')throw Error('Mobile scanner unavailable. Verify the connection before retrying.');
 return data;
}
export const scannerTime=(v:string)=>new Date(v).toLocaleString('en-PH',{timeZone:'Asia/Manila',dateStyle:'medium',timeStyle:'short'});
