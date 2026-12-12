import {backend,type LiveSpace} from './supabase';
export type EligibleGroup={group_id:number;full_name:string;group_size:number;needs_summary?:string;current_status:string;approval_status:string;barcodes?:{status:string}[]|{status:string}};
export type AllocationMode='legacy'|'production'|'blocked'|'staging';
export type Recommendation={algorithm?:string;recommendation_method?:string;solver_version?:string;operation_id?:number;recommended:boolean;group_id:number;group_size?:number;space_id?:number;space_code?:string;space_name?:string;requires_accessibility?:boolean;reason?:string};
export type ManualReview={space:LiveSpace;recommendation:Recommendation;reason:string;confirmed:boolean};
const positive=(n:unknown)=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0;
export async function eligibleGroups():Promise<EligibleGroup[]>{
 const {data,error}=await backend().rpc('get_scansafe_allocation_eligible_groups');
 if(error||!Array.isArray(data)||data.some((r:EligibleGroup)=>!r||!positive(r.group_id)||!positive(r.group_size)||typeof r.full_name!=='string'||r.approval_status!=='approved'||typeof r.current_status!=='string'||r.current_status==='released')||new Set(data.map((r:EligibleGroup)=>r.group_id)).size!==data.length)throw Error('Unable to confirm eligible groups.');
 return data;
}
export async function recommend(group:number,allocationMode:AllocationMode='legacy'):Promise<Recommendation>{
 if(allocationMode!=='legacy'&&allocationMode!=='production')throw Error('Allocation connection unavailable.');
 const {data,error}=await backend().rpc(allocationMode==='production'?'ilp_recommend_space':'gbeaa_recommend_space',{p_group_id:group});
 if(error||typeof data?.recommended!=='boolean'||Number(data.group_id)!==group||data.recommended&&(!positive(data.space_id)||!positive(data.group_size)||typeof data.requires_accessibility!=='boolean'))throw new Error('Recommendation unavailable. No assignment has been made.');
 if(allocationMode==='production'&&(data.algorithm!=='ILP'||data.recommendation_method!=='exact_single_household_objective'||data.solver_version!=='14C.2'||data.reservations_changed!==false))throw Error('ILP recommendation could not be confirmed.');
 return data;
}
export async function assign(group:number,mode:'auto'|'manual',review?:ManualReview,allocationMode:AllocationMode='legacy',autoReview?:Recommendation){
 if(allocationMode!=='legacy'&&allocationMode!=='production')throw Error('Allocation connection unavailable.');
 if(allocationMode==='production'&&mode==='auto'&&(!autoReview?.recommended||autoReview.algorithm!=='ILP'||autoReview.group_id!==group||!positive(autoReview.operation_id)||!positive(autoReview.space_id)||!positive(autoReview.group_size)))throw Error('Explicit reviewed ILP reservation required.');
 const eligible=(await eligibleGroups()).find(r=>r.group_id===group);if(!eligible)throw new Error('This group is no longer eligible. Refresh.');
 const rec=await recommend(group,allocationMode);
 if(!rec.recommended)throw new Error(rec.reason||'No eligible accommodation was recommended.');
 if(allocationMode==='production'&&mode==='auto'){
  if(!autoReview||rec.operation_id!==autoReview.operation_id||rec.space_id!==autoReview.space_id||rec.group_size!==autoReview.group_size||rec.group_size!==eligible.group_size||rec.requires_accessibility!==autoReview.requires_accessibility)throw Error('Recommendation changed. Review again.');
  return reserveReviewed(rec);
 }
 let result;
 if(mode==='manual'){
  if(!review||!review.confirmed||!review.reason.trim()||review.reason.trim().length>500)throw Error('Explicit manual override review and reason required.');
  const {space,recommendation}=review;
  if(!recommendation.recommended||recommendation.group_id!==group||recommendation.space_id!==rec.space_id||recommendation.group_size!==rec.group_size||recommendation.requires_accessibility!==rec.requires_accessibility)throw Error('Recommendation changed. Review again.');
  if(!positive(space.space_id)||!positive(space.capacity)||!Number.isSafeInteger(space.current_occupancy)||space.current_occupancy<0||space.status==='inactive'||!space.is_primary||space.capacity-space.current_occupancy<eligible.group_size)throw Error('Selected space is unavailable or lacks capacity.');
  if(rec.requires_accessibility!==false&&rec.space_id!==space.space_id)throw Error('For accessibility requirements, use the server-recommended space.');
  result=await backend().rpc('assign_scansafe_reviewed_manual',{p_group:group,p_space:space.space_id,p_expected_recommendation:recommendation.space_id,p_expected_capacity:space.capacity,p_expected_reserved:space.current_occupancy,p_reason:review.reason.trim(),p_confirmed:true});
 }else result=await backend().rpc('assign_group_gbeaa',{p_group_id:group});
 const {data,error}=result;
 if(error||!data)throw new Error('Assignment could not be confirmed. Refresh occupancy before retrying. '+(error?.message??''));
 if(data.assigned!==true||Number(data.group_id)!==group||!positive(data.assignment_id)||mode==='manual'&&(data.override_flag!==true||data.space_id!==review?.space.space_id||data.recommended_space_id!==review?.recommendation.space_id))throw new Error(data.reason||'Assignment was not completed.');
 return data;
}

async function reserveReviewed(rec:Recommendation){
 const group=rec.group_id,op=rec.operation_id,space=rec.space_id,size=rec.group_size;
 if(!positive(group)||!positive(op)||!positive(space)||!positive(size)||rec.algorithm!=='ILP')throw Error('Reviewed ILP reservation required.');
 const sb=backend(),initial=await sb.auth.getSession(),session=initial.data.session;
 if(initial.error||!session?.user.id||!session.access_token||session.access_token.length>8185||!/^[A-Za-z0-9._~-]+$/.test(session.access_token))throw Error('Sign in again.');
 const uid=session.user.id;
 if(location.origin!=='https://scansafe-evacuation-system.vercel.app')throw Error('Secure production allocation endpoint required.');
 const endpoint=location.origin+'/v1/ilp/reservation';
 const abort=new AbortController(),timer=setTimeout(()=>abort.abort(),12000);
 try{
  const response=await fetch(endpoint,{method:'POST',headers:{Authorization:'Bearer '+session.access_token,'Content-Type':'application/json',Accept:'application/json'},body:JSON.stringify({groupId:group,operationId:op,spaceId:space,groupSize:size}),signal:abort.signal,credentials:'omit',cache:'no-store',redirect:'error',referrerPolicy:'no-referrer'});
  if(response.redirected||response.url&&response.url!==endpoint||!response.headers.get('content-type')?.toLowerCase().startsWith('application/json'))throw Error('Reservation response not confirmed.');
  const raw=await response.text();if(raw.length>16384)throw Error('Reservation response not confirmed.');
  const d=JSON.parse(raw);
  if(response.status!==200||d?.ok!==true||d.code!=='RESERVATION_CONFIRMED'||d.algorithm!=='ILP'||d.purpose!=='reservation_only'||d.assigned!==true||d.group_id!==group||d.operation_id!==op||d.space_id!==space||d.reserved_capacity!==size||d.recorded_count!==0||!positive(d.assignment_id))throw Error('Reservation not confirmed. Refresh occupancy before retrying.');
  const current=await sb.auth.getSession();if(current.error||current.data.session?.user.id!==uid)throw Error('Account changed. Refresh occupancy.');
  const refreshed=await readReleaseReview(group);
  if(refreshed.viewer_id!==uid||refreshed.assignment_id!==d.assignment_id||refreshed.operation_id!==op||refreshed.space_id!==space||refreshed.reserved_slots!==size)throw Error('Reservation changed. Refresh occupancy.');
  return d;
 }catch{throw Error('ILP reservation could not be confirmed. Refresh occupancy before retrying. No automatic fallback.')}
 finally{clearTimeout(timer)}
}

export type ReleaseReview={viewer_id:string;group_id:number;assignment_id:number;operation_id:number;space_id:number;space_code:string;space_name:string;reserved_slots:number};
export async function readReleaseReview(group:number):Promise<ReleaseReview>{
 if(!positive(group))throw Error('Invalid group.');
 const sb=backend(),session=await sb.auth.getSession(),uid=session.data.session?.user.id;
 if(session.error||!uid)throw Error('Sign in again.');
 const {data,error}=await sb.rpc('get_scansafe_release_review',{p_group_id:group});
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==uid)throw Error('Account changed. Reopen the record.');
 if(error||data?.viewer_id!==uid||data.group_id!==group||!positive(data.assignment_id)||!positive(data.operation_id)||!positive(data.space_id)||!positive(data.reserved_slots)||typeof data.space_code!=='string'||!data.space_code||typeof data.space_name!=='string')throw Error('A current active assignment could not be confirmed. Refresh the record.');
 return data;
}
export async function releaseGroup(review:ReleaseReview,reason:string){
 const note=reason.trim();
 if(!review||!positive(review.group_id)||!positive(review.assignment_id)||!positive(review.operation_id)||!note||note.length>500)throw Error('A reviewed assignment and release reason are required.');
 const sb=backend(),session=await sb.auth.getSession();
 if(session.error||!review.viewer_id||session.data.session?.user.id!==review.viewer_id)throw Error('Account changed. Reopen the record.');
 const {data,error}=await sb.rpc('release_scansafe_reviewed',{p_group_id:review.group_id,p_expected_assignment:review.assignment_id,p_expected_operation:review.operation_id,p_reason:note});
 const after=await sb.auth.getSession();
 if(after.error||after.data.session?.user.id!==review.viewer_id)throw Error('Account changed. Refresh to verify departure.');
 if(error?.code==='40001')throw Error('Assignment changed. Review departure again.');
 if(error||data?.released!==true||data.viewer_id!==review.viewer_id||data.group_id!==review.group_id||data.assignment_id!==review.assignment_id||data.operation_id!==review.operation_id)throw Error('Release could not be confirmed. Refresh the record before retrying.');
 return data;
}
