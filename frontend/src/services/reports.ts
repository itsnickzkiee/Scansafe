import type {AttendanceCapacity} from './attendanceCapacity';
import {backend} from './supabase';
export type ReportRow={evacuee_id:number;registration_code:string;full_name:string;age:number|null;gender:string;group_size:number;approval_status:string;current_status:string;space_code?:string;shelter_name?:string;registered_at:string};
export type Shelter={shelter_id:number;shelter_name:string;capacity:number;occupied:number};
export type Summary={total_evacuees:number;approved_evacuees:number;pending_evacuees:number;active_shelters:number;total_capacity:number;current_occupancy:number;demographics:Record<string,number>;shelters:Shelter[];verification_trend:{day:string;label:string;count:number}[]};
export type Need={staff_priority?:string|null;recipient_scope?:string;assigned_staff_name?:string|null;fulfillment_tracking?:boolean;request_id:number;status:string;priority:string;created_at:string;updated_at:string};
export type Stay={episode_id?:string;record_source?:string;stay_id:number;operation_name?:string;full_name:string;group_size:number;status:string;time_in:string;departure_time?:string;duration_seconds?:number;space_name?:string;space_code?:string;shelter_name?:string};
export type Audit={audit_id:number;created_at:string;actor_name:string;event_type:string;target_type:string;target_id:string;details?:Record<string,unknown>};
export type ExportRecord={filters_verified?:boolean;shelter_filter?:string|null;snapshot_only?:boolean;report_id:number;report_name:string;report_type:string;format:string;date_range:string;generated_at:string;generated_by_name:string};
async function rpc<T>(name:string,args:Record<string,unknown>={}):Promise<T>{const {data,error}=await backend().rpc(name,args);if(error||data==null)throw Error('Unable to load '+name.replaceAll('_',' ')+' ('+(error?.code??'invalid response')+').');return data as T}
async function list<T>(name:string,args:Record<string,unknown>={}):Promise<T[]>{const data=await rpc<unknown>(name,args);if(!Array.isArray(data))throw Error('Unexpected report response.');return data as T[]}
async function table<T>(name:string,columns:string,order:string):Promise<T[]>{const rows:T[]=[];for(let start=0;;start+=1000){const {data,error}=await backend().from(name).select(columns).order(order).range(start,start+999);if(error)throw Error(name+' unavailable.');rows.push(...(data??[]) as unknown as T[]);if(!data||data.length<1000)return rows}}
async function reportRows(){const rows:ReportRow[]=[];for(let start=0;;start+=1000){const {data,error}=await backend().rpc('get_scansafe_evacuee_report_rows').order('evacuee_id').range(start,start+999);if(error||!Array.isArray(data))throw Error('Evacuee report records unavailable.');rows.push(...data);if(data.length<1000)return rows}}
export async function readReports(){
 const [summary,rows,needs,stays,scans]=await Promise.allSettled([rpc<Summary>('get_scansafe_report_summary'),reportRows(),table<Need>('need_requests','request_id,status,priority,staff_priority,recipient_scope,assigned_staff_name,fulfillment_tracking,created_at,updated_at','request_id'),list<Stay>('get_scansafe_report_stay_episodes',{p_limit:2000}),list<{scan_id:number;scan_result:string;scanned_at:string}>('get_recent_scan_history',{p_limit:50})]);
 const warnings:string[]=[];
 const val=<T,>(r:PromiseSettledResult<T>,name:string)=>{if(r.status==='fulfilled')return r.value;warnings.push(name+' unavailable: '+(r.reason instanceof Error?r.reason.message:'Request failed.'));return null};
 const s=val(summary,'Current summary');
 if(s&&(!Array.isArray(s.shelters)||!Array.isArray(s.verification_trend)||!s.demographics))throw Error('Incomplete summary response.');
  type ReportSpace={space_id:number;space_code:string;space_name:string;shelter_id:number;capacity:number;current_occupancy:number;status:string};let spaces:ReportSpace[]|null=null;
 try{const snap=await rpc<{spaces:ReportSpace[]}>('scansafe_admin_dashboard_snapshot');if(!Array.isArray(snap.spaces)||snap.spaces.some(x=>!x||typeof x.space_code!=='string'||!Number.isFinite(x.capacity)||!Number.isFinite(x.current_occupancy)))throw Error('Incomplete space records.');spaces=snap.spaces.filter(x=>x.status!=='inactive')}catch{warnings.push('Space utilization unavailable.')}
 return {summary:s,rows:val(rows,'Evacuee report'),needs:val(needs,'Needs report'),stays:val(stays,'Stay history'),scans:val(scans,'Scan history (latest 50)'),spaces,warnings};
}
export const readAudit=()=>list<Audit>('get_scansafe_admin_audit',{p_limit:1500});
export const readExports=()=>list<ExportRecord>('get_recent_report_exports',{p_limit:10});
export async function logExport(report:string,format:'csv'|'pdf'){const d=await rpc<number>('log_scansafe_report_export',{p_report_type:report,p_format:format});if(!Number.isSafeInteger(Number(d))||Number(d)<1)throw Error('Export logging not confirmed.')}
export function inRange(value:string|undefined,from:string,to:string){
 if(!from&&!to)return true;
 if(!value)return false;const t=Date.parse(value);if(!Number.isFinite(t))return false;
 // Barangay reporting calendar is Asia/Manila, not the browser timezone.
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Manila',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date(t));
 const key=['year','month','day'].map(k=>day.find(p=>p.type===k)?.value).join('-');
 return (!from||key>=from)&&(!to||key<=to);
}
export function csvCell(value:unknown){let text=String(value??'');if(/^[\s]*[=+\-@\t\r]/.test(text))text="'"+text;return '"'+text.replaceAll('"','""')+'"'}
export function makeCsv(headers:string[],rows:unknown[][]){return '\uFEFF'+[headers,...rows].map(r=>r.map(csvCell).join(',')).join('\r\n')}
export function downloadCsv(name:string,headers:string[],rows:unknown[][]){const u=URL.createObjectURL(new Blob([makeCsv(headers,rows)],{type:'text/csv;charset=utf-8'}));const a=document.createElement('a');a.href=u;a.download=name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(u),1000)}




export type AttendanceEvent={visit_id:number;person_id:string;event_at:string;kind:'arrival'|'departure';group_id:number;operation_id:number;representative:string;member_name:string;relationship:string};
export type AttendanceReport={viewer_id:string;date_start:string|null;date_end:string|null;timezone:'Asia/Manila';arrival_events:number;departure_events:number;distinct_arrived_people:number;days:{event_day:string;arrivals:number;departures:number}[];current_capacity:AttendanceCapacity;events?:AttendanceEvent[];detail_limit?:number;snapshot_at?:string};
const nonnegative=(v:unknown)=>typeof v==='number'&&Number.isSafeInteger(v)&&v>=0;
const validDate=(v:string)=>/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v+'T00:00:00Z'))&&new Date(v+'T00:00:00Z').toISOString().slice(0,10)===v;
export async function readAttendanceReport(from:string,to:string,detail=false):Promise<AttendanceReport>{
 if((from&&!validDate(from))||(to&&!validDate(to))||(from&&to&&from>to))throw Error('Invalid report dates.');
 const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;
 if(before.error||!uid)throw Error('Sign in again.');
 const d=await rpc<AttendanceReport>(detail?'get_scansafe_attendance_report_detail':'get_scansafe_attendance_report',{p_start:from||null,p_end:to||null});const after=await sb.auth.getSession();
 const c=d?.current_capacity;
 if(after.error||after.data.session?.user.id!==uid||d?.viewer_id!==uid||d.date_start!==(from||null)||d.date_end!==(to||null)||d.timezone!=='Asia/Manila'||!nonnegative(d.arrival_events)||!nonnegative(d.departure_events)||!nonnegative(d.distinct_arrived_people)||d.distinct_arrived_people>d.arrival_events||!Array.isArray(d.days)||d.days.some((x,i)=>!validDate(x.event_day)||(from&&x.event_day<from)||(to&&x.event_day>to)||!nonnegative(x.arrivals)||!nonnegative(x.departures)||(i>0&&x.event_day<=d.days[i-1].event_day))||d.days.reduce((n,x)=>n+x.arrivals,0)!==d.arrival_events||d.days.reduce((n,x)=>n+x.departures,0)!==d.departure_events||c?.viewer_id!==uid||!Array.isArray(c.spaces)||!nonnegative(c.reserved_capacity)||!nonnegative(c.confirmed_present)||!nonnegative(c.unknown_reserved_slots)||c.spaces.some(s=>!nonnegative(s.space_id)||typeof s.space_name!=='string'||!nonnegative(s.reserved_capacity)||!nonnegative(s.confirmed_present)||!nonnegative(s.unknown_reserved_slots)||typeof s.reservation_mismatch!=='boolean'||!nonnegative(s.capacity)||(!s.reservation_mismatch&&(s.reserved_capacity>s.capacity||s.confirmed_present+s.unknown_reserved_slots>s.reserved_capacity)))||new Set(c.spaces.map(s=>s.space_id)).size!==c.spaces.length||c.spaces.reduce((n,s)=>n+s.reserved_capacity,0)!==c.reserved_capacity||c.spaces.reduce((n,s)=>n+s.confirmed_present,0)!==c.confirmed_present||c.spaces.reduce((n,s)=>n+s.unknown_reserved_slots,0)!==c.unknown_reserved_slots)throw Error('Attendance report could not be confirmed.');
 if(detail){
  const events=d.events,limit=d.detail_limit,total=d.arrival_events+d.departure_events;
  const positive=(v:unknown)=>nonnegative(v)&&Number(v)>0;
  if(limit!==1000||!d.snapshot_at||!Number.isFinite(Date.parse(d.snapshot_at))||!Array.isArray(events)||events.length!==Math.min(total,limit)||events.some(e=>!e||!positive(e.visit_id)||!positive(e.group_id)||!positive(e.operation_id)||!['arrival','departure'].includes(e.kind)||typeof e.person_id!=='string'||!e.person_id||typeof e.representative!=='string'||typeof e.member_name!=='string'||typeof e.relationship!=='string'||!Number.isFinite(Date.parse(e.event_at))||!inRange(e.event_at,from,to))||new Set(events.map(e=>e.visit_id+':'+e.kind)).size!==events.length)throw Error('Individual attendance details could not be confirmed.');
  const dayKey=(s:string)=>{const p=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Manila',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date(s));return ['year','month','day'].map(k=>p.find(x=>x.type===k)?.value).join('-')};
  const byDay=new Map<string,{arrivals:number;departures:number}>();
  for(const e of events){const k=dayKey(e.event_at),n=byDay.get(k)??{arrivals:0,departures:0};n[e.kind==='arrival'?'arrivals':'departures']++;byDay.set(k,n)}
  if([...byDay].some(([k,n])=>!d.days.some(x=>x.event_day===k&&n.arrivals<=x.arrivals&&n.departures<=x.departures))||(total<=limit&&new Set(events.filter(e=>e.kind==='arrival').map(e=>e.person_id)).size!==d.distinct_arrived_people))throw Error('Individual event totals do not match attendance summary.');
 }
 return d;
}
export const attendanceExportHeaders=['Section','Metric / household','Member / value','Relationship','Operation','Date / recorded time (Asia/Manila)','Arrival events','Departure events','Event type','Member reference'];
export function attendanceExportRows(d:AttendanceReport):unknown[][]{
 const rows:unknown[][]=[['Report context','Period start',d.date_start??'All earlier dates'],['Report context','Period end',d.date_end??'All later dates'],['Report context','Snapshot timestamp',d.snapshot_at??'Not recorded'],['Summary','Recorded arrival events',d.arrival_events],['Summary','Recorded departure events',d.departure_events],['Summary','Distinct people arriving',d.distinct_arrived_people],['Report context','Detailed events included',d.events?.length??0],['Report context','Total matching events',d.arrival_events+d.departure_events],['Report context','Detail coverage',(d.events?.length??0)<d.arrival_events+d.departure_events?'Latest 1000 only; narrow date filters for more detail':'All matching events']];
 for(const x of d.days)rows.push(['Daily counts','','','','',x.event_day,x.arrivals,x.departures]);
 for(const e of d.events??[])rows.push(['Individual event',e.representative+' / Household #'+e.group_id,e.member_name,e.relationship,e.operation_id,new Date(e.event_at).toLocaleString('en-PH',{timeZone:'Asia/Manila',year:'numeric',month:'short',day:'numeric',hour:'numeric',minute:'2-digit',second:'2-digit'}),'','',e.kind==='arrival'?'Check-in / re-entry':'Recorded departure',e.person_id.slice(0,8)]);
 return rows.map(row=>Array.from({length:attendanceExportHeaders.length},(_,i)=>row[i]??''));
}
export async function logExportFilters(report:string,format:'csv'|'pdf',from:string,to:string,shelter:string,snapshot:boolean){
 if((from&&!validDate(from))||(to&&!validDate(to))||(from&&to&&from>to)||(snapshot&&(from||to)))throw Error('Invalid report filters.');
 const d=await rpc<number>('log_scansafe_report_export_v2',{p_report_type:report,p_format:format,p_start:from||null,p_end:to||null,p_shelter:shelter||null,p_snapshot:snapshot});
 if(!Number.isSafeInteger(Number(d))||Number(d)<1)throw Error('Export logging not confirmed.');
}


export type MetricBand={label:string;n:number};
export type AdvancedReport={viewer_id:string;date_start:string|null;date_end:string|null;timezone:'Asia/Manila';snapshot_at:string;demographics:{approved_groups:number;verified_groups:number;declared_people:number;verified_people:number;people_with_assistance:number;age_bands:MetricBand[];genders:MetricBand[];assistance:MetricBand[]};allocation:Record<string,number>;stock:{shelter_name:string;category:string;item_name:string;unit:string;quantity:number;low_threshold:number}[];movements:{shelter_name:string;category:string;item_name:string;unit:string;received:number;handed_over:number;adjustment:number}[];handovers:{category:string;item_name:string;unit:string;events:number;quantity:number}[];incidents:{category:string;status:string;n:number}[];communications:Record<string,number>};
const labelOK=(s:unknown)=>typeof s==='string'&&!!s.trim();
const quantityOK=(v:unknown)=>typeof v==='number'&&Number.isFinite(v)&&v>=0;
const allocationKeys=['assignment_records','distinct_households','reserved_slot_events','flagged_overrides','transferred_records','split_proposals','active_capacity','active_reserved'];
const communicationKeys=['publications','message_records','intended','opened','acknowledged','ack_required'];
export async function readAdvancedReport(from:string,to:string):Promise<AdvancedReport>{
 if((from&&!validDate(from))||(to&&!validDate(to))||(from&&to&&from>to))throw Error('Invalid report dates.');
 const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;if(before.error||!uid)throw Error('Sign in again.');
 const d=await rpc<AdvancedReport>('get_scansafe_advanced_report',{p_start:from||null,p_end:to||null}),after=await sb.auth.getSession(),m=d?.demographics,a=d?.allocation,c=d?.communications;
 const bands=(b:MetricBand[]|undefined)=>Array.isArray(b)&&b.every(x=>x&&labelOK(x.label)&&nonnegative(x.n))&&new Set(b.map(x=>x.label)).size===b.length;
 const sum=(b:MetricBand[])=>b.reduce((n,x)=>n+x.n,0);
 const item=(x:{category:string;item_name:string;unit:string})=>x&&labelOK(x.category)&&labelOK(x.item_name)&&labelOK(x.unit);
 if(after.error||after.data.session?.user.id!==uid||d?.viewer_id!==uid||d.date_start!==(from||null)||d.date_end!==(to||null)||d.timezone!=='Asia/Manila'||!Number.isFinite(Date.parse(d.snapshot_at))||!m||![m.approved_groups,m.verified_groups,m.declared_people,m.verified_people,m.people_with_assistance].every(nonnegative)||m.verified_groups>m.approved_groups||m.verified_people>m.declared_people||m.people_with_assistance>m.verified_people||!bands(m.age_bands)||!bands(m.genders)||!bands(m.assistance)||sum(m.age_bands)!==m.verified_people||sum(m.genders)!==m.verified_people||m.assistance.some(x=>x.n>m.people_with_assistance)||!a||!allocationKeys.every(k=>nonnegative(a[k]))||a.distinct_households>a.assignment_records||a.flagged_overrides>a.assignment_records||a.transferred_records>a.assignment_records||!c||!communicationKeys.every(k=>nonnegative(c[k]))||c.opened>c.intended||c.ack_required>c.intended||c.acknowledged>c.opened||c.acknowledged>c.ack_required||!Array.isArray(d.stock)||d.stock.some(x=>!item(x)||!labelOK(x.shelter_name)||!quantityOK(x.quantity)||!quantityOK(x.low_threshold))||!Array.isArray(d.movements)||d.movements.some(x=>!item(x)||!labelOK(x.shelter_name)||!quantityOK(x.received)||!quantityOK(x.handed_over)||!Number.isFinite(x.adjustment))||!Array.isArray(d.handovers)||d.handovers.some(x=>!item(x)||!nonnegative(x.events)||!quantityOK(x.quantity))||!Array.isArray(d.incidents)||d.incidents.some(x=>!x||!labelOK(x.category)||!['reported','referred','resolved'].includes(x.status)||!nonnegative(x.n)))throw Error('Operational report could not be confirmed.');
 return d;
}
export function advancedReportRows(d:AdvancedReport):(string|number)[][]{
 const m=d.demographics,a=d.allocation,c=d.communications;
 const rows:(string|number)[][]=[['Context','Snapshot timestamp',d.snapshot_at,'timestamp'],['Context','Period start',d.date_start??'All earlier dates','Asia/Manila'],['Context','Period end',d.date_end??'All later dates','Asia/Manila'],['Current demographics','Approved households',m.approved_groups,'households'],['Current demographics','Verified households',m.verified_groups,'households'],['Current demographics','Declared people',m.declared_people,'people'],['Current demographics','Verified people',m.verified_people,'people'],['Current demographics','People not individually verified',m.declared_people-m.verified_people,'people'],['Current demographics','People with recorded assistance categories',m.people_with_assistance,'people']];
 for(const [section,bands] of [['Recorded age bands (registration/verification)',m.age_bands],['Recorded gender',m.genders],['Assistance categories (overlapping)',m.assistance]] as const)for(const b of bands)rows.push([section,b.label,b.n,'verified people']);
 for(const k of allocationKeys)rows.push([k==='active_capacity'||k==='active_reserved'?'Current accommodation':'Assignment record cohort',k.replaceAll('_',' '),a[k],k.includes('capacity')||k.includes('reserved')?'slots':'records']);
 for(const x of d.stock){const label=x.shelter_name+' / '+x.category+' / '+x.item_name;rows.push(['Current stock',label,x.quantity,x.unit],['Current low-stock threshold',label,x.low_threshold,x.unit])}
 for(const x of d.movements){const label=x.shelter_name+' / '+x.category+' / '+x.item_name;rows.push(['Period receipts',label,x.received,x.unit],['Period stock handovers',label,x.handed_over,x.unit],['Period count adjustments',label,x.adjustment,x.unit])}
 for(const x of d.handovers){const label=x.category+' / '+x.item_name;rows.push(['Period fulfillment',label,x.quantity,x.unit],['Period fulfillment events',label,x.events,'events'])}
 for(const x of d.incidents)rows.push(['Incident creation cohort (current status)',x.category+' / '+x.status,x.n,'incidents']);
 for(const k of communicationKeys)rows.push(['Publication cohort / period messages',k.replaceAll('_',' '),c[k],k==='publications'?'publications':k==='message_records'?'messages':'recipient-publication records']);
 return rows;
}

