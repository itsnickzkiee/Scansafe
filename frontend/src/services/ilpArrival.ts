import type {HouseholdLookup} from './householdAttendance';

export type ILPRequest={barcode:string;reviewToken:string;personIds:string[]};
export type ILPTransport=(request:ILPRequest)=>Promise<{status:number;body:unknown}>;
export type ILPOutcome={kind:'confirmed';packet:HouseholdLookup;message:string}|{kind:'blocked'|'refresh';message:string};
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const review=/^[a-f0-9]{32}$/;
const positive=(n:unknown):n is number=>Number.isSafeInteger(n)&&Number(n)>0;
const record=(x:unknown):x is Record<string,unknown>=>!!x&&typeof x==='object'&&!Array.isArray(x);
const positiveId=(x:unknown):x is string=>typeof x==='string'&&/^[1-9][0-9]{0,18}$/.test(x);

export function makeILPRequest(barcode:string,packet:HouseholdLookup,ids:string[]):ILPRequest{
 const code=barcode.trim();
 if(!code||code.length>200||/[\u0000-\u001f]/.test(code)||!packet.valid||packet.mode!=='members'||packet.reserved_capacity!==0||!positive(packet.group_id)||!positive(packet.operation_id)||!positive(packet.group_size)||!packet.review_token||!review.test(packet.review_token)||!packet.viewer_id||packet.members?.length!==packet.group_size||packet.members.some(m=>!uuid.test(m.person_id)||m.arrived_at!==null||m.departed_at!=null)||new Set(packet.members.map(m=>m.person_id.toLowerCase())).size!==packet.group_size)throw Error('Verified unassigned household required. Refresh the review.');
 if(!ids.length||ids.length>50||new Set(ids.map(id=>id.toLowerCase())).size!==ids.length||ids.some(id=>!uuid.test(id)||!packet.members?.some(m=>m.person_id===id)))throw Error('Select only unique physically present household members.');
 return {barcode:code,reviewToken:packet.review_token,personIds:[...ids]};
}

const refresh=(message:string):Exclude<ILPOutcome,{kind:'confirmed'}>=>({kind:'refresh',message});
const blocked=(message:string):Exclude<ILPOutcome,{kind:'confirmed'}>=>({kind:'blocked',message});
const uncertain=()=>refresh('Arrival outcome not confirmed. Refresh the household record before another attempt. Do not submit again automatically.');

export async function submitILPArrival(barcode:string,packet:HouseholdLookup,ids:string[],transport:ILPTransport,lookup:(barcode:string)=>Promise<HouseholdLookup>,requireSpaceId=false):Promise<ILPOutcome>{
 let req:ILPRequest;
 try{req=makeILPRequest(barcode,packet,ids)}catch{return refresh('Review or selection is no longer valid. Refresh the household.')}
 try{
  const {status,body}=await transport(req);
  if(!record(body))return uncertain();
  if(status===200){
   if(body.ok!==true||body.code!=='ARRIVAL_CONFIRMED'||body.algorithm!=='ILP'||body.groupId!==String(packet.group_id)||!positiveId(body.spaceId)||body.reservedSlots!==packet.group_size||body.recordedCount!==ids.length||body.rescanRequired!==true)return uncertain();
   const fresh=await lookup(req.barcode);
   if(!fresh.valid||fresh.mode!=='members'||fresh.viewer_id!==packet.viewer_id||fresh.group_id!==packet.group_id||fresh.evacuee_id!==packet.evacuee_id||fresh.operation_id!==packet.operation_id||fresh.group_size!==packet.group_size||fresh.reserved_capacity!==packet.group_size||!fresh.review_token||!review.test(fresh.review_token)||fresh.review_token===packet.review_token||!fresh.space_name||!fresh.members||fresh.members.length!==packet.group_size||new Set(fresh.members.map(m=>m.person_id)).size!==packet.group_size||!packet.members?.every(m=>fresh.members?.some(n=>n.person_id===m.person_id))||ids.some(id=>!fresh.members?.some(m=>m.person_id===id&&!!m.arrived_at&&Number.isFinite(Date.parse(m.arrived_at))&&!m.departed_at)))return uncertain();
   if(requireSpaceId&&(!positive(fresh.space_id)||String(fresh.space_id)!==body.spaceId))return uncertain();
   return {kind:'confirmed',packet:fresh,message:'Selected arrivals confirmed. Whole-household reservation verified.'};
  }
  if(body.ok!==false||typeof body.code!=='string')return uncertain();
  // Show the server's reason so staff can report why allocation did not happen.
  const reason=/^[A-Z_]{1,40}$/.test(body.code)?' [HTTP '+status+' '+body.code+']':'';
  const outcome=rejected(status,body);
  return {...outcome,message:outcome.message+reason};
 }catch{return uncertain()}
}

function rejected(status:number,body:Record<string,unknown>):Exclude<ILPOutcome,{kind:'confirmed'}>{
  if(status===409&&body.code==='NO_WHOLE_SPACE'&&body.rescanRequired===false)return blocked('No suitable whole-household space. No arrival confirmed. Refer to authorized admin.');
  if(status===409&&body.code==='STALE_REVIEW')return refresh('Household or capacity changed. Refresh before confirming again.');
  if(status===409&&body.code==='REVIEW_REQUIRED')return refresh('Staff review required. Refresh the verified record.');
  if(status===401||status===403)return refresh('Access not confirmed. Sign in or request authorized staff review.');
  if(status===429&&body.code==='RATE_LIMITED'||status===503&&body.code==='BUSY')return refresh('Service busy. Refresh the household before another attempt.');
  if(status===503&&['OPTIMIZATION_UNAVAILABLE','DEADLINE','INVALID_PLAN','INVALID_SNAPSHOT','BACKEND_UNAVAILABLE','AUTH_UNAVAILABLE'].includes(String(body.code)))return refresh('Optimization not confirmed. No automatic fallback. Refresh the household.');
  return uncertain() as Exclude<ILPOutcome,{kind:'confirmed'}>;
}