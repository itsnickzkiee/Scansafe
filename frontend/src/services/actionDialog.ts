export type DialogTone='info'|'success'|'warning'|'danger';
export type DialogOptions={title?:string;confirmLabel?:string;cancelLabel?:string;tone?:DialogTone};
export type DialogRequest={id:number;kind:'confirm'|'notice';message:string;title:string;confirmLabel:string;cancelLabel:string;tone:DialogTone};
type Pending={request:DialogRequest;resolve:(accepted:boolean)=>void};
let current:Pending|null=null,sequence=0;
const listeners=new Set<()=>void>();
const notices:Pending[]=[];
function emit(){for(const fn of listeners)fn()}
export function subscribeDialog(fn:()=>void){listeners.add(fn);return()=>{listeners.delete(fn)}}
export function getDialogSnapshot(){return current?.request??null}
export function describeConfirmation(message:string):Required<DialogOptions>{
 const text=message.trim();
 if(/^sign out\b/i.test(text))return {title:'Sign out?',confirmLabel:'Sign out',cancelLabel:'Cancel',tone:'danger'};
 if(/^approve\b/i.test(text))return {title:'Approve registration?',confirmLabel:'Approve',cancelLabel:'Cancel',tone:'success'};
 if(/^reject\b/i.test(text))return {title:'Reject registration?',confirmLabel:'Reject',cancelLabel:'Cancel',tone:'warning'};
 if(/^publish\b/i.test(text))return {title:'Publish announcement?',confirmLabel:'Publish',cancelLabel:'Cancel',tone:'info'};
 if(/^dispatch\b/i.test(text))return {title:'Dispatch SMS?',confirmLabel:'Dispatch',cancelLabel:'Cancel',tone:'warning'};
 if(/^(?:delete|remove|discard|clear|end|suspend|release|archive)\b/i.test(text))return {title:'Confirm this change',confirmLabel:text.match(/^(\w+)/)![1],cancelLabel:'Cancel',tone:'danger'};
 if(/^(?:assign|transfer|readmit|reserve|start)\b/i.test(text))return {title:'Confirm action',confirmLabel:'Confirm',cancelLabel:'Cancel',tone:'warning'};
 if(/^mark\b/i.test(text))return {title:'Mark as read?',confirmLabel:'Mark as read',cancelLabel:'Cancel',tone:'info'};
 return {title:'Confirm action',confirmLabel:'Confirm',cancelLabel:'Cancel',tone:'info'};
}
function request(kind:DialogRequest['kind'],message:string,options:DialogOptions={}):Promise<boolean>{
 // A second transaction cannot bypass a confirmation already awaiting a decision.
 if(!listeners.size||kind==='confirm'&&current)return Promise.resolve(false);
 const defaults=kind==='confirm'?describeConfirmation(message):{title:'ScanSafe notice',confirmLabel:'OK',cancelLabel:'Cancel',tone:'warning' as const};
 return new Promise(resolve=>{
  const pending={request:{id:++sequence,kind,message,...defaults,...options},resolve};
  if(current){notices.push(pending);return}
  current=pending;emit();
 });
}
export function confirmAction(message:string,options?:DialogOptions){return request('confirm',message,options)}
export async function showNotice(message:string,options?:DialogOptions){await request('notice',message,options)}
export function settleDialog(id:number,accepted:boolean){
 if(!current||current.request.id!==id)return;
 const previous=current;current=notices.shift()??null;emit();previous.resolve(accepted);
}
export function cancelPendingDialogs(){
 const previous=current;current=null;const queued=notices.splice(0);emit();previous?.resolve(false);queued.forEach(p=>p.resolve(false));
}
