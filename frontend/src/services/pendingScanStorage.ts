// Phase 10E: bounded same-tab pending lookup store. No attendance payloads or resident profiles.
import {capturePending,removePending,MAX_PENDING,type PendingScan} from './pendingScans';
export const QUEUE_KEY='scansafe.pending-lookups.v1';
export const QUEUE_TTL=8*60*60*1000;
export type QueueRow=PendingScan & {failed?:true};
export type Queue={version:1;owner:string;operation:number;verifiedAt:number;rows:QueueRow[]};
type Store=Pick<Storage,'getItem'|'setItem'|'removeItem'>;
const positive=(n:unknown):n is number=>typeof n==='number'&&Number.isSafeInteger(n)&&n>0;
const fresh=(t:number,now:number)=>Number.isFinite(t)&&t<=now&&now-t<QUEUE_TTL;
export function purgeQueue(store:Store){store.removeItem(QUEUE_KEY)}
export function readQueue(store:Store,owner:string,now=Date.now()):Queue|null{
 const raw=store.getItem(QUEUE_KEY);if(!raw)return null;
 try{
  const d=JSON.parse(raw) as Queue;
  if(!d||d.version!==1||!owner||d.owner!==owner||!positive(d.operation)||!fresh(d.verifiedAt,now)||!Array.isArray(d.rows)||d.rows.length>MAX_PENDING)throw Error('Invalid context');
  let rows:QueueRow[]=[];
  for(const r of d.rows){
   if(!r||typeof r.code!=='string'||typeof r.capturedAt!=='string'||(r.failed!==undefined&&r.failed!==true)||!Number.isFinite(Date.parse(r.capturedAt)))throw Error('Invalid row');
   if(r.code!==r.code.trim()||!r.code||r.code.length>200||/[\x00-\x1f\x7f]/.test(r.code))throw Error('Invalid code');
   if(!fresh(Date.parse(r.capturedAt),now))continue;
   if(rows.some(x=>x.code===r.code))throw Error('Duplicate row');
   rows.push({code:r.code,capturedAt:r.capturedAt,...(r.failed?{failed:true as const}:{})});
  }
  const clean:Queue={version:1,owner,operation:d.operation,verifiedAt:d.verifiedAt,rows};
  if(JSON.stringify(clean)!==raw)store.setItem(QUEUE_KEY,JSON.stringify(clean));
  return clean;
 }catch{purgeQueue(store);return null}
}
export function saveQueue(store:Store,q:Queue){store.setItem(QUEUE_KEY,JSON.stringify(q));return q}
export function bindQueue(store:Store,owner:string,operation:number,now=Date.now()){
 if(!owner||!positive(operation))throw Error('No active operation confirmed.');
 const q=readQueue(store,owner,now);
 if(q&&q.operation!==operation&&q.rows.length)return {queue:q,conflict:true};
 return {queue:saveQueue(store,{version:1,owner,operation,verifiedAt:now,rows:q?.operation===operation?q.rows:[]}),conflict:false};
}
export function appendQueue(store:Store,owner:string,raw:string,now=Date.now()){
 const q=readQueue(store,owner,now);if(!q)throw Error('Verify an active operation online before offline capture.');
 const rows=capturePending(q.rows,raw,new Date(now).toISOString()) as QueueRow[];
 return {queue:rows===q.rows?q:saveQueue(store,{...q,rows}),duplicate:rows===q.rows};
}
export function finishQueue(store:Store,owner:string,operation:number,code:string,failed=false,now=Date.now()){
 const q=readQueue(store,owner,now);
 if(!q||q.operation!==operation)throw Error('Pending capture context changed. Review again.');
 const rows=failed?q.rows.map(r=>r.code===code?{...r,failed:true as const}:r):removePending(q.rows,code) as QueueRow[];
 return saveQueue(store,{...q,rows});
}
export function discardQueue(store:Store,owner:string,code:string,now=Date.now()){
 const q=readQueue(store,owner,now);return q?saveQueue(store,{...q,rows:removePending(q.rows,code) as QueueRow[]}):null;
}
export function clearBrowserQueue(){try{purgeQueue(window.sessionStorage)}catch{/* storage inaccessible; no queue can be loaded */}}
export function isolateBrowserQueue(owner:string|null){try{if(owner)readQueue(window.sessionStorage,owner);else purgeQueue(window.sessionStorage)}catch{clearBrowserQueue()}}
