import {backend} from './supabase';
import {confirmArrivals,lookupHousehold,type HouseholdLookup} from './householdAttendance';
import {resolveILPMode,makeAuthenticatedTransport,routeScannerAttendance,type AttendanceAction} from './ilpScannerRouting';

export const scannerILPMode=resolveILPMode({productionRequested:import.meta.env.VITE_ILP_PRODUCTION_ENABLED,dev:import.meta.env.DEV,requested:import.meta.env.VITE_ILP_STAGING_ENABLED,stagingRef:import.meta.env.VITE_ILP_STAGING_REF,supabaseUrl:import.meta.env.VITE_SUPABASE_URL?.trim(),origin:location.origin});
async function session(){
 const {data,error}=await backend().auth.getSession();
 if(error||!data.session?.user.id||!data.session.access_token)throw Error('Sign in again.');
 return {userId:data.session.user.id,token:data.session.access_token};
}
export function recordScannerAttendance(code:string,packet:HouseholdLookup,ids:string[],action:AttendanceAction='arrival',reason=''){
 return routeScannerAttendance(scannerILPMode,code,packet,ids,action,reason,{
  attendance:confirmArrivals,lookup:lookupHousehold,transport:()=>makeAuthenticatedTransport(packet.viewer_id,session,window.fetch.bind(window),location.origin)
 });
}