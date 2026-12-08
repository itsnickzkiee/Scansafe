import {backend,type LiveSpace} from './supabase';
export function mapErrorCode(value:unknown){return typeof value==='string'&&/^[A-Z0-9]{4,12}$/.test(value)?value:'unknown'}
const missing=(code:unknown)=>['PGRST202','42883'].includes(String(code));
function verifiedSpaces(data:unknown):LiveSpace[]{
 if(!Array.isArray(data)||data.some(s=>!s||s.space_id==null||s.shelter_id==null||typeof s.space_code!=='string'||typeof s.space_name!=='string'||typeof s.is_primary!=='boolean'||typeof s.status!=='string'||s.capacity==null||s.current_occupancy==null||!Number.isFinite(Number(s.capacity))||!Number.isFinite(Number(s.current_occupancy))||Number(s.capacity)<0||Number(s.current_occupancy)<0))throw Error('Incomplete map availability response.');
 return data;
}
// Staff-only snapshot exists in the deployed database and enforces is_staff().
// Keep the separate evacuee reader unchanged; never expose staff snapshot to evacuees.
export async function readMapSpaces():Promise<LiveSpace[]>{
 const sb=backend();
 const snapshot=await sb.rpc('scansafe_admin_dashboard_snapshot');
 if(!snapshot.error)return verifiedSpaces(snapshot.data?.spaces);
 if(!missing(snapshot.error.code))throw Error('Staff map snapshot could not be loaded ('+mapErrorCode(snapshot.error.code)+').');
 const shared=await sb.rpc('get_scansafe_map_availability');
 if(!shared.error)return verifiedSpaces(shared.data);
 throw Error('Staff map snapshot ('+mapErrorCode(snapshot.error.code)+'); shared map ('+mapErrorCode(shared.error.code)+').');
}

