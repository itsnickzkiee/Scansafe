import type {HouseholdLookup} from './householdAttendance';
import {makeILPRequest,submitILPArrival,type ILPTransport} from './ilpArrival';

export type ILPMode='legacy'|'blocked'|'staging'|'production';
export type AttendanceAction='arrival'|'departure'|'reentry';
type Session={userId:string;token:string};
type Config={productionRequested?:string;dev:boolean;requested:string|undefined;stagingRef:string|undefined;supabaseUrl:string|undefined;origin:string};
const liveRef='qsqcicxryimijulkcgkq';

export function resolveILPMode(c:Config):ILPMode{
  // Production is enabled only by coordinated release configuration.
 if(c.productionRequested==='true'){
  return !c.dev&&c.supabaseUrl==='https://'+liveRef+'.supabase.co'&&c.origin==='https://scansafe-evacuation-system.vercel.app'?'production':'blocked';
 }
 // The release candidate must never fall back to GBEAA on production.
 if(c.supabaseUrl==='https://'+liveRef+'.supabase.co'||c.origin==='https://scansafe-evacuation-system.vercel.app')return 'blocked';
 if(!c.dev||c.requested!=='true')return 'legacy';
 if(!c.stagingRef||!/^[a-z0-9]{20}$/.test(c.stagingRef)||c.stagingRef===liveRef||c.supabaseUrl!=='https://'+c.stagingRef+'.supabase.co')return 'blocked';
 try{const u=new URL(c.origin);if(u.protocol!=='https:'||u.origin!==c.origin||u.hostname.endsWith('.supabase.co')||u.hostname==='scansafe-evacuation-system.vercel.app')return 'blocked'}catch{return 'blocked'}
 return 'staging';
}
export function usesILPReview(mode:ILPMode,packet:HouseholdLookup|null){
 return mode!=='legacy'&&packet?.valid===true&&packet.mode==='members'&&packet.reserved_capacity===0;
}
export function scannerCanRecord(mode:ILPMode,packet:HouseholdLookup|null,legacyAllowed:boolean,action:AttendanceAction){
 if(mode==='legacy')return legacyAllowed;
 if(mode==='blocked'||!packet?.valid||packet.mode!=='members')return false;
 if(Number.isSafeInteger(packet.group_size)&&packet.group_size!>0&&packet.reserved_capacity===packet.group_size)return true;
 if((mode!=='staging'&&mode!=='production')||action!=='arrival'||packet.reserved_capacity!==0)return false;
 try{const person=packet.members?.find(m=>!m.arrived_at);if(!person)return false;makeILPRequest('fixture',packet,[person.person_id]);return true}catch{return false}
}
export function makeAuthenticatedTransport(owner:string,session:()=>Promise<Session>,send:typeof fetch,origin:string):ILPTransport{
 const endpoint=new URL('/v1/ilp/arrival',origin);
 if(endpoint.protocol!=='https:'||endpoint.origin!==origin)throw Error('Secure same-origin allocation endpoint required.');
 return async request=>{
  const first=await session();
  if(first.userId!==owner||!first.token||first.token.length>8185||!/^[A-Za-z0-9._~-]+$/.test(first.token))throw Error('Session changed.');
  const abort=new AbortController();
  const timer=setTimeout(()=>abort.abort(),12000);
  try{
   const response=await send(endpoint.href,{method:'POST',headers:{Authorization:'Bearer '+first.token,'Content-Type':'application/json',Accept:'application/json'},body:JSON.stringify(request),signal:abort.signal,credentials:'omit',cache:'no-store',redirect:'error',referrerPolicy:'no-referrer'});
   if(response.redirected||response.url&&response.url!==endpoint.href)throw Error('Unexpected response origin.');
   if(!response.headers.get('content-type')?.toLowerCase().startsWith('application/json'))throw Error('Invalid response.');
   const raw=await response.text();if(raw.length>16384)throw Error('Invalid response size.');
   const current=await session();if(current.userId!==owner)throw Error('Session changed.');
   return {status:response.status,body:JSON.parse(raw)};
  }finally{clearTimeout(timer)}
 };
}
type Dependencies={legacy:(code:string,packet:HouseholdLookup,ids:string[],action:AttendanceAction,reason:string)=>Promise<HouseholdLookup>;transport:()=>ILPTransport;lookup:(code:string)=>Promise<HouseholdLookup>};
export async function routeScannerAttendance(mode:ILPMode,code:string,packet:HouseholdLookup,ids:string[],action:AttendanceAction,reason:string,deps:Dependencies){
 if(mode==='legacy')return deps.legacy(code,packet,ids,action,reason);
 if(!scannerCanRecord(mode,packet,false,action))throw Error('ILP allocation unavailable. Refresh the household; no automatic fallback.');
 if(packet.reserved_capacity===packet.group_size)return deps.legacy(code,packet,ids,action,reason);
 // This path never calls the legacy writer even after a failure.
 const outcome=await submitILPArrival(code,packet,ids,deps.transport(),deps.lookup,true);
 if(outcome.kind!=='confirmed')throw Error(outcome.message);
 return {...outcome.packet,confirmed:true,action:'arrival',recorded_count:ids.length};
}