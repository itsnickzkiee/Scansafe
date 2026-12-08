export type RegistrationStatus = 'Pending' | 'Approved' | 'Needs correction' | 'Rejected';
export type StayStatus = 'Approved' | 'Accommodated' | 'Released';
export type RequestStatus = 'Submitted' | 'Under review' | 'Preparing' | 'Ready for pickup / delivery' | 'Provided' | 'Unavailable';
export interface Evacuee { id:string; name:string; groupSize:number; status:StayStatus; coverage:string; space:string; barcode:string }
export interface Registration { id:string; name:string; groupSize:number; coverage:string; status:RegistrationStatus; note:string }
export interface Space { id:string; label:string; capacity:number; occupied:number }
export interface Need { id:string; name:string; items:string; space:string; urgent:boolean; status:RequestStatus; note:string }
export interface Personnel { id:string; name:string; role:string; status:string }
export const roles = ['Administrator','Registration Staff','Shelter Staff','Barcode Staff','Reports Viewer'] as const;
export const initialEvacuees:Evacuee[] = [
{id:'EV-007',name:'Sample A',groupSize:1,status:'Accommodated',coverage:'Requires verification',space:'A1',barcode:'DEMO-007'},
{id:'EV-006',name:'Sample B',groupSize:1,status:'Approved',coverage:'Requires verification',space:'Unassigned',barcode:'DEMO-006'},
...['Sample C','Sample D','Sample family'].map((name,i):Evacuee=>({id:`EV-00${5-i}`,name,groupSize:i===2?4:1,status:'Released',coverage:'Requires verification',space:'Unassigned',barcode:`DEMO-00${5-i}`}))];
export const initialRegistrations:Registration[]=[{id:'REQ-008',name:'Sample applicant',groupSize:2,coverage:'Requires verification',status:'Pending',note:''}];
export const initialSpaces:Space[]=Array.from({length:6},(_,i)=>({id:`A${i+1}`,label:`Hallway A${i+1}`,capacity:6,occupied:i===0?1:0}));
export const initialNeeds:Need[]=[{id:'N-002',name:'Sample A',items:'Rice, water',space:'A1',urgent:true,status:'Submitted',note:''},{id:'N-001',name:'Sample family',items:'Supplies',space:'No active assignment',urgent:false,status:'Provided',note:'Demo fulfillment'}];
export const initialPersonnel:Personnel[]=[{id:'P-001',name:'Demo Administrator',role:'Administrator',status:'Active'},{id:'P-002',name:'Demo Registration Staff',role:'Registration Staff',status:'Active'}];
export const requestStages:RequestStatus[]=['Submitted','Under review','Preparing','Ready for pickup / delivery','Provided','Unavailable'];
export function occupancyStatus(s:Space){if(s.capacity<=0)return 'Non-assignable'; const p=s.occupied/s.capacity*100;return p>=100?'Full':p>=90?'Critical capacity':p>70?'Near capacity':'Available';}
