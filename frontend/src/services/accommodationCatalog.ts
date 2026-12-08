import {backend} from './supabase';
export const planKinds=['shelter','floor','space'] as const;
export const spaceTypes=['hallway','corridor','other','overflow_room'] as const;
export type PlanKind=typeof planKinds[number];
export type Plan={plan_id:number;kind:PlanKind;parent_id:number|null;live_shelter_id:number|null;code:string;name:string;location:string;capacity:number|null;space_type:typeof spaceTypes[number]|null;accessible:boolean|null;version:number;archived:boolean;updated_at:string};
export type LiveShelter={shelter_id:number;shelter_name:string;status:string;master_capacity:number;master_occupancy:number;live_capacity:number;live_reserved:number};
export type CatalogSpace={space_id:number;shelter_id:number;space_code:string;space_name:string;capacity:number;reserved:number;status:string;accessible:boolean;is_primary:boolean;space_type:string;active_assignments:number;managed_inactive:boolean;revision:number};
export type Catalog={viewer_id:string;plans:Plan[];shelters:LiveShelter[];spaces:CatalogSpace[];history:{event_id:number;plan_id:number|null;space_id:number|null;action:string;reason:string;created_at:string}[]};
export type DraftInput=Pick<Plan,'kind'|'parent_id'|'live_shelter_id'|'code'|'name'|'location'|'capacity'|'space_type'|'accessible'>;
const integer=(n:unknown,min=0,max=Number.MAX_SAFE_INTEGER)=>typeof n==='number'&&Number.isSafeInteger(n)&&n>=min&&n<=max;
const text=(v:unknown)=>typeof v==='string'&&!!v.trim();
const nullableId=(v:unknown)=>v===null||integer(v,1);
const date=(v:unknown)=>typeof v==='string'&&Number.isFinite(Date.parse(v));
const planOK=(p:Plan)=>!!p&&integer(p.plan_id,1)&&planKinds.includes(p.kind)&&nullableId(p.parent_id)&&nullableId(p.live_shelter_id)&&text(p.code)&&text(p.name)&&text(p.location)&&integer(p.version,1)&&typeof p.archived==='boolean'&&date(p.updated_at)&&(p.kind==='space'?integer(p.capacity,1,10000)&&spaceTypes.includes(p.space_type as typeof spaceTypes[number])&&typeof p.accessible==='boolean':p.capacity===null&&p.space_type===null&&p.accessible===null);
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
async function rpc(name:string,args:Record<string,unknown>={}){const {data,error}=await backend().rpc(name,args);if(error||!data)throw Error(error?.code==='40001'?'Configuration changed. Refresh first.':error?.message??'Configuration not confirmed.');return data}
export async function readCatalog():Promise<Catalog>{
 const uid=await viewer(),d=await rpc('get_scansafe_accommodation_catalog');
 if(await viewer()!==uid||d.viewer_id!==uid||!Array.isArray(d.plans)||d.plans.some((p:Plan)=>!planOK(p))||new Set(d.plans.map((p:Plan)=>p.plan_id)).size!==d.plans.length||!Array.isArray(d.shelters)||d.shelters.some((s:LiveShelter)=>!integer(s.shelter_id,1)||!text(s.shelter_name)||!text(s.status)||!integer(s.master_capacity)||!integer(s.master_occupancy)||!integer(s.live_capacity)||!integer(s.live_reserved))||!Array.isArray(d.spaces)||d.spaces.some((s:CatalogSpace)=>!integer(s.space_id,1)||!integer(s.shelter_id,1)||!text(s.space_code)||!text(s.space_name)||!integer(s.capacity,1)||!integer(s.reserved,0,s.capacity)||!['available','near_full','full','inactive'].includes(s.status)||typeof s.accessible!=='boolean'||typeof s.is_primary!=='boolean'||!text(s.space_type)||!integer(s.active_assignments)||!integer(s.revision)||typeof s.managed_inactive!=='boolean')||!Array.isArray(d.history)||d.history.some((h:Catalog['history'][number])=>!integer(h.event_id,1)||!nullableId(h.plan_id)||!nullableId(h.space_id)||!['create','edit','archive','deactivate','reactivate'].includes(h.action)||!text(h.reason)||!date(h.created_at)))throw Error('Accommodation catalog could not be verified.');
 return d;
}
export function validDraft(d:Catalog,input:DraftInput){
 if(!planKinds.includes(input.kind)||!/^[A-Z0-9][A-Z0-9_-]{0,29}$/.test(input.code.trim().toUpperCase())||!input.name.trim()||input.name.trim().length>150||!input.location.trim()||input.location.trim().length>250)return false;
 if(input.kind==='shelter'&&(input.parent_id!==null||input.live_shelter_id!==null))return false;
 if(input.kind==='floor'&&((input.parent_id===null)===(input.live_shelter_id===null)||input.parent_id!==null&&!d.plans.some(p=>p.plan_id===input.parent_id&&p.kind==='shelter'&&!p.archived)||input.live_shelter_id!==null&&!d.shelters.some(s=>s.shelter_id===input.live_shelter_id)))return false;
 if(input.kind==='space')return input.live_shelter_id===null&&d.plans.some(p=>p.plan_id===input.parent_id&&p.kind==='floor'&&!p.archived)&&integer(input.capacity,1,10000)&&spaceTypes.includes(input.space_type as typeof spaceTypes[number])&&typeof input.accessible==='boolean';
 return input.capacity===null&&input.space_type===null&&input.accessible===null;
}
export async function saveDraft(d:Catalog,old:Plan|null,input:DraftInput,reason:string,archive=false){
 const uid=await viewer();
 if(uid!==d.viewer_id||!reason.trim()||reason.trim().length>300||!validDraft(d,input)||old&&(!d.plans.some(p=>p.plan_id===old.plan_id&&p.version===old.version&&!p.archived)||old.kind!==input.kind||old.parent_id!==input.parent_id||old.live_shelter_id!==input.live_shelter_id)||archive&&(!old||d.plans.some(p=>p.parent_id===old.plan_id&&!p.archived)))throw Error('Review draft hierarchy, revision and reason.');
 const r=await rpc('save_scansafe_accommodation_plan',{p_id:old?.plan_id??null,p_version:old?.version??0,p_kind:input.kind,p_parent:input.parent_id,p_shelter:input.live_shelter_id,p_code:input.code.trim().toUpperCase(),p_name:input.name.trim(),p_location:input.location.trim(),p_capacity:input.capacity,p_type:input.space_type,p_accessible:input.accessible,p_reason:reason.trim(),p_archive:archive});
 if(await viewer()!==uid||r.viewer_id!==uid||!planOK(r.plan)||old&&r.plan.plan_id!==old.plan_id||r.plan.version!==(old?.version??0)+1||r.plan.archived!==archive||r.plan.kind!==input.kind||r.plan.parent_id!==input.parent_id||r.plan.live_shelter_id!==input.live_shelter_id||(!archive&&(r.plan.code!==input.code.trim().toUpperCase()||r.plan.name!==input.name.trim()||r.plan.location!==input.location.trim()||r.plan.capacity!==input.capacity||r.plan.space_type!==input.space_type||r.plan.accessible!==input.accessible)))throw Error('Draft update not confirmed. Refresh.');
 return r.plan as Plan;
}
export function canToggle(s:CatalogSpace){return s.reserved===0&&s.active_assignments===0&&(s.status!=='inactive'||s.managed_inactive)}
export async function toggleLiveSpace(d:Catalog,s:CatalogSpace,enable:boolean,reason:string,confirmed:boolean){
 const uid=await viewer();
 if(uid!==d.viewer_id||!confirmed||!reason.trim()||reason.trim().length>300||!canToggle(s)||enable!==(s.status==='inactive')||!d.spaces.some(x=>x.space_id===s.space_id&&x.revision===s.revision&&x.capacity===s.capacity&&x.status===s.status&&canToggle(x))||enable&&!d.shelters.some(x=>x.shelter_id===s.shelter_id&&x.status==='active'))throw Error('Only an eligible empty live space may change availability.');
 const r=await rpc('change_scansafe_space_availability',{p_space:s.space_id,p_revision:s.revision,p_capacity:s.capacity,p_status:s.status,p_enable:enable,p_reason:reason.trim(),p_confirmed:true});
 if(await viewer()!==uid||r.viewer_id!==uid||r.space_id!==s.space_id||r.status!==(enable?'available':'inactive')||!integer(r.revision,s.revision+1)||r.reserved!==0)throw Error('Availability change not confirmed. Refresh.');
 return r;
}

