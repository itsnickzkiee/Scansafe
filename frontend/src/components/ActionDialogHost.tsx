import {useEffect,useLayoutEffect,useRef,useSyncExternalStore} from 'react';
import {createPortal} from 'react-dom';
import {AlertTriangle,CheckCircle2,Info,LogOut,ShieldAlert,X} from 'lucide-react';
import {cancelPendingDialogs,getDialogSnapshot,settleDialog,subscribeDialog} from '../services/actionDialog';
import './action-dialog.css';

export function ActionDialogHost(){
 const request=useSyncExternalStore(subscribeDialog,getDialogSnapshot,getDialogSnapshot);
 const ref=useRef<HTMLDialogElement>(null),cancelRef=useRef<HTMLButtonElement>(null),okRef=useRef<HTMLButtonElement>(null);
 useEffect(()=>{const cancel=()=>cancelPendingDialogs();window.addEventListener('hashchange',cancel);window.addEventListener('pagehide',cancel);return()=>{window.removeEventListener('hashchange',cancel);window.removeEventListener('pagehide',cancel);cancel()}},[]);
 useLayoutEffect(()=>{
  const el=ref.current;if(!request||!el)return;
  try{if(!el.open)el.showModal();(request.kind==='confirm'?cancelRef.current:okRef.current)?.focus()}
  catch{settleDialog(request.id,false)}
  return()=>{if(el.open)el.close()};
 },[request?.id]);
 if(!request)return null;
 const Icon=request.confirmLabel==='Sign out'?LogOut:request.tone==='danger'?ShieldAlert:request.tone==='warning'?AlertTriangle:request.tone==='success'?CheckCircle2:Info;
 function finish(accepted:boolean){if(ref.current?.open)ref.current.close();settleDialog(request!.id,accepted)}
 return createPortal(<dialog ref={ref} className={'ss-action-dialog ss-action-'+request.tone} aria-labelledby="ss-action-title" aria-describedby="ss-action-message" onCancel={e=>{e.preventDefault();finish(false)}} onClick={e=>{if(e.target===ref.current)finish(false)}}><div className="ss-action-content">
 <button type="button" className="ss-action-close" aria-label="Close dialog" onClick={()=>finish(false)}><X size={20}/></button>
 <span className="ss-action-icon"><Icon size={30} strokeWidth={1.8}/></span>
 <h2 id="ss-action-title">{request.title}</h2><p id="ss-action-message">{request.message}</p>
 <div className={'ss-action-buttons'+(request.kind==='notice'?' ss-action-single':'')}>
 {request.kind==='confirm'&&<button ref={cancelRef} type="button" className="ss-action-cancel" onClick={()=>finish(false)}>{request.cancelLabel}</button>}
 <button ref={okRef} type="button" className="ss-action-confirm" onClick={()=>finish(true)}>{request.confirmLabel}</button>
 </div></div></dialog>,document.body);
}
