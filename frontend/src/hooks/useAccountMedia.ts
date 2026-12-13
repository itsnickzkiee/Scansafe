import {useCallback,useEffect,useRef,useState} from 'react';
import {readMedia,type Media} from '../services/evacuee';

export function useAccountMedia(owner:string,evacueeId:number|undefined){
 const [snapshot,S]=useState<Media|null>(null),[error,E]=useState(''),[loading,L]=useState(true);
 const revision=useRef(0),trigger=useRef<()=>void>(()=>{});
 const refresh=useCallback(()=>trigger.current(),[]);
 const accept=useCallback((media:Media)=>{
  if(media.owner_id!==owner||media.evacuee_id!==evacueeId)return;
  revision.current++;S(media);E('');L(false);
 },[owner,evacueeId]);
 useEffect(()=>{
  let active=true,busy=false,queued=false;
  revision.current++;S(null);E('');L(true);
  const read=async()=>{
   if(!active||!evacueeId)return;
   if(busy){queued=true;return}
   busy=true;const started=revision.current;
   try{
    const media=await readMedia();
    if(media.owner_id!==owner||media.evacuee_id!==evacueeId)throw Error('Account media ownership mismatch.');
    if(active&&started===revision.current){S(media);E('')}
   }catch(e){if(active&&started===revision.current)E(e instanceof Error?e.message:'Account images unavailable.')}
   finally{busy=false;if(active){L(false);if(queued){queued=false;void read()}}}
  };
  trigger.current=()=>void read();void read();
  const tick=()=>{if(!document.hidden)void read()};
  const timer=window.setInterval(tick,5000);
  window.addEventListener('focus',tick);document.addEventListener('visibilitychange',tick);
  return()=>{active=false;revision.current++;trigger.current=()=>{};window.clearInterval(timer);window.removeEventListener('focus',tick);document.removeEventListener('visibilitychange',tick)};
 },[owner,evacueeId]);
 const data=snapshot?.owner_id===owner&&snapshot.evacuee_id===evacueeId?snapshot:null;
 return {data,error,loading,refresh,accept};
}
