import {useEffect,useRef,useState,useCallback} from 'react';
import {backend} from '../services/supabase';
import {subscribeSync} from '../services/syncSignals';
import type {RealtimeChannel} from '@supabase/supabase-js';
export function useMessageRealtime(owner:string,other:string|undefined,refresh:()=>void,enabled=true){
 const [typing,T]=useState(false),[connected,C]=useState(false);
 const channel=useRef<RealtimeChannel|null>(null),last=useRef(0),stop=useRef<ReturnType<typeof setTimeout>|null>(null),expire=useRef<ReturnType<typeof setTimeout>|null>(null);
 const callback=useRef(refresh);callback.current=refresh;
 useEffect(()=>{
 if(!owner)return;const sb=backend();let active=true;
 const tick=()=>{if(active&&!document.hidden)callback.current()};
 const c=sb.channel('scansafe-message-react-'+owner+'-'+crypto.randomUUID())
 .on('postgres_changes',{event:'INSERT',schema:'public',table:'messages',filter:'sender_id=eq.'+owner},tick)
 .on('postgres_changes',{event:'INSERT',schema:'public',table:'messages',filter:'receiver_id=eq.'+owner},tick)
 .on('postgres_changes',{event:'UPDATE',schema:'public',table:'messages',filter:'sender_id=eq.'+owner},tick)
 .subscribe(s=>{if(active)C(s==='SUBSCRIBED')});
 const unsub=subscribeSync('messages',tick);const t=window.setInterval(tick,4000);window.addEventListener('focus',tick);document.addEventListener('visibilitychange',tick);
 return()=>{active=false;unsub();window.clearInterval(t);window.removeEventListener('focus',tick);document.removeEventListener('visibilitychange',tick);void sb.removeChannel(c)};
 },[owner]);
 const broadcast=useCallback((value:boolean)=>{if(!channel.current||!other||!enabled)return;void channel.current.send({type:'broadcast',event:'typing',payload:{sender_id:owner,receiver_id:other,typing:value,at:Date.now()}}).catch(()=>{})},[owner,other,enabled]);
 useEffect(()=>{
 T(false);last.current=0;if(!owner||!other||!enabled)return;
 const sb=backend();let active=true;
 const c=sb.channel('scansafe-typing-'+[owner,other].sort().join('-'),{config:{broadcast:{self:false}}}).on('broadcast',{event:'typing'},({payload})=>{
 if(!active||String(payload?.sender_id)!==other||String(payload?.receiver_id)!==owner)return;
 T(payload?.typing===true);if(expire.current)clearTimeout(expire.current);expire.current=setTimeout(()=>{if(active)T(false)},3000);
 }).subscribe();channel.current=c;
 return()=>{active=false;broadcast(false);if(stop.current)clearTimeout(stop.current);if(expire.current)clearTimeout(expire.current);channel.current=null;void sb.removeChannel(c)};
 },[owner,other,enabled,broadcast]);
 const onTyping=(value:string)=>{if(stop.current)clearTimeout(stop.current);if(!value.trim()){broadcast(false);return}if(Date.now()-last.current>700){last.current=Date.now();broadcast(true)}stop.current=setTimeout(()=>broadcast(false),1800)};
 const stopTyping=()=>{if(stop.current)clearTimeout(stop.current);last.current=0;broadcast(false)};
 return {typing,connected,onTyping,stopTyping};
}


