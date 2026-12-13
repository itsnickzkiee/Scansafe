import {useCallback,useEffect,useRef,useState} from 'react';
import {subscribeSync,type SyncScope} from '../services/syncSignals';
// Serialized reads, event invalidation, visible-tab fallback and reconnect recovery.
export function useMapRead<T>(loader:()=>Promise<T>,interval=5000,enabled=true,scope?:SyncScope,quiet=false){
 const [data,D]=useState<T|null>(null),[error,E]=useState(''),[loading,L]=useState(true),[updated,U]=useState<number|null>(null),[refreshing,F]=useState(false);
 const trigger=useRef<()=>void>(()=>{});
 const refresh=useCallback(()=>trigger.current(),[]);
 useEffect(()=>{
  if(!enabled){L(false);F(false);return}
  let active=true,busy=false,queued=false,lastStart=-Infinity,first=true,delay:ReturnType<typeof setTimeout>|undefined;
  const read=async(manual=false)=>{if(!active)return;if(busy){if(manual)queued=true;return}busy=true;lastStart=Date.now();F(true);if(first||manual||!quiet)L(true);try{const value=await loader();if(active){D(value);E('');U(Date.now())}}catch(e){if(active){E(e instanceof Error?e.message:'Live data request failed.');if(quiet)D(null)}}finally{first=false;busy=false;if(active){L(false);F(false);if(queued){queued=false;void read()}}}};
  trigger.current=()=>void read(true);void read();
  const tick=()=>{if(!document.hidden&&navigator.onLine!==false&&Date.now()-lastStart>=Math.min(interval||500,500))void read()};
  const invalidate=()=>{if(document.hidden||navigator.onLine===false)return;if(busy){queued=true;return}if(delay!==undefined)return;delay=setTimeout(()=>{delay=undefined;if(active&&!document.hidden)void read()},Math.max(0,500-(Date.now()-lastStart)))};
  const t=interval>0?window.setInterval(tick,interval):undefined;
  const recover=()=>{if(!document.hidden&&navigator.onLine!==false)invalidate()};
  if(interval>0||scope){window.addEventListener('focus',recover);window.addEventListener('online',recover);document.addEventListener('visibilitychange',recover)}
  const unsub=scope?subscribeSync(scope,invalidate):()=>{};
  return()=>{active=false;window.clearInterval(t);if(delay!==undefined)clearTimeout(delay);unsub();window.removeEventListener('focus',recover);window.removeEventListener('online',recover);document.removeEventListener('visibilitychange',recover);trigger.current=()=>{}};
 },[loader,interval,enabled,scope,quiet]);
 return {data,error,loading,refresh,updated,refreshing};
}
