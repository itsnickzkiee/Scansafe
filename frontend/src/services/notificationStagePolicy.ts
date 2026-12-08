// Stage-only gate. Never permits ScanSafe production project, even with a flag.
export function notificationStageAllowed(flag:unknown,api:string|undefined,expected:string|undefined,dev:boolean,native:boolean){
 if(flag!=='true'||!api||!expected||(!dev&&!native))return false;
 try{const a=new URL(api),b=new URL(expected);if(a.origin!==b.origin||a.pathname!=='/'||b.pathname!=='/'||a.search||b.search||a.hash||b.hash||a.username||b.username||a.password||b.password)return false;
 if(a.hostname==='qsqcicxryimijulkcgkq.supabase.co')return false;
 if(['localhost','127.0.0.1','[::1]'].includes(a.hostname))return dev&&['http:','https:'].includes(a.protocol);
 return a.protocol==='https:'&&/^[a-z0-9]{20}\.supabase\.co$/.test(a.hostname);
 }catch{return false}
}
export type DeliveryJob={job_id:number;notification_id:number;channel:'sms'|'push';status:string;provider_id:string|null;expires_at:string};
const id=(n:unknown):n is number=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0;
const time=(s:unknown)=>typeof s==='string'&&Number.isFinite(Date.parse(s));
const smsStatuses=['queued','processing','provider_queued','provider_pending','network_sent','failed','refunded','uncertain','cancelled','expired'];
const pushStatuses=['queued','processing','provider_accepted','uncertain','cancelled','expired'];
export function parseDeliveryDashboard(d:any,owner:string,channel:'sms'|'push'):DeliveryJob[]{
 if(!d||d.viewer_id!==owner||!Array.isArray(d.jobs)||d.jobs.length>100)throw Error('Notification dashboard not confirmed.');
 const rows=d.jobs.map((j:any)=>{const job_id=channel==='sms'?j?.sms_id:j?.push_id;
 if(!id(job_id)||!id(j.notification_id)||!time(j.expires_at)||!(channel==='sms'?smsStatuses:pushStatuses).includes(j.status)||(j.provider_id!==null&&(typeof j.provider_id!=='string'||!(channel==='sms'?/^(?:[0-9]{1,30}|[a-fA-F0-9]{24})$/:/^projects\/[a-zA-Z0-9_-]+\/messages\/[^\s\x00-\x1f\x7f]{1,400}$/).test(j.provider_id))))throw Error('Invalid delivery job.');
 return {job_id,notification_id:j.notification_id,channel,status:j.status,provider_id:j.provider_id,expires_at:j.expires_at};});
 if(new Set(rows.map((r:DeliveryJob)=>r.job_id)).size!==rows.length)throw Error('Duplicate delivery jobs.');
 return rows;
}
export function dispatchAllowed(rows:DeliveryJob[],job:DeliveryJob,confirmed:boolean,now=Date.now()){
 return confirmed&&job.status==='queued'&&Date.parse(job.expires_at)>now&&rows.some(r=>r.channel===job.channel&&r.job_id===job.job_id&&r.notification_id===job.notification_id&&r.status==='queued'&&r.expires_at===job.expires_at);
}
