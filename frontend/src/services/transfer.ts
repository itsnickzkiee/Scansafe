import {backend} from './supabase';
export type Destination={space_id:number;space_code:string;space_name:string;capacity:number;current_occupancy:number;accessible:boolean;is_primary:boolean;status:string};
export type TransferPreview={viewer_id:string;group_id:number;assignmentId:number;size:number;source:Destination;destinations:Destination[];requiresAccessibility:boolean};
async function viewer(){const {data,error}=await backend().auth.getSession();if(error||!data.session?.user.id)throw Error('Sign in again.');return data.session.user.id}
const count=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
const validSpace=(s:Destination)=>s&&count(s.space_id)&&typeof s.space_code==='string'&&typeof s.space_name==='string'&&count(s.capacity)&&count(s.current_occupancy)&&s.current_occupancy<=s.capacity&&typeof s.accessible==='boolean'&&typeof s.is_primary==='boolean'&&typeof s.status==='string';
export async function readTransfer(group:number):Promise<TransferPreview>{
 if(!Number.isSafeInteger(group)||group<1)throw Error('Invalid group.');
 const uid=await viewer(),{data:d,error}=await backend().rpc('get_scansafe_transfer_options',{p_group_id:group});
 if(await viewer()!==uid)throw Error('Account changed.');
 if(error)throw Error(error.message??'Transfer options unavailable.');
 if(d?.viewer_id!==uid||d.group_id!==group||!count(d.assignmentId)||!count(d.size)||d.size<1||!validSpace(d.source)||typeof d.requiresAccessibility!=='boolean'||!Array.isArray(d.destinations)||d.destinations.some((s:Destination)=>!validSpace(s)||s.space_id===d.source.space_id||s.status==='inactive'||s.capacity-s.current_occupancy<d.size||(d.requiresAccessibility&&!s.accessible))||new Set(d.destinations.map((s:Destination)=>s.space_id)).size!==d.destinations.length)throw Error('Transfer options could not be confirmed.');
 return d;
}
export async function transferGroup(group:number,expectedAssignment:number,destination:number,reason:string){
 if(!reason.trim()||reason.trim().length>500)throw Error('Transfer reason required (1-500 characters).');
 const p=await readTransfer(group);
 if(p.assignmentId!==expectedAssignment)throw Error('Assignment changed since review. Reload transfer options.');
 const target=p.destinations.find(s=>s.space_id===destination);
 if(!target)throw Error('Destination is no longer eligible. Reload transfer options.');
 if(await viewer()!==p.viewer_id)throw Error('Account changed.');
 const {data,error}=await backend().rpc('transfer_scansafe_household',{p_group_id:group,p_expected_assignment:expectedAssignment,p_destination_id:destination,p_reason:reason.trim()});
 if(await viewer()!==p.viewer_id)throw Error('Account changed.');
 if(error||data?.transferred!==true||data.viewer_id!==p.viewer_id||data.group_id!==group||data.old_assignment_id!==expectedAssignment||!count(data.assignment_id)||data.assignment_id===expectedAssignment||data.space_id!==destination||data.reserved_slots!==p.size)throw Error('Transfer could not be confirmed. Refresh the record before retrying.');
 return data;
}

