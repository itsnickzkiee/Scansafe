import {useCallback,useEffect,useRef,useState} from 'react';
// Refresh only after the previous read finishes. Never replace failed data with fake zeros.
export function useMapRead<T>(loader:()=>Promise<T>,interval=5000){
 const [data,D]=useState<T|null>(null),[error,E]=useState(''),[loading,L]=useState(true),[updated,U]=useState<number|null>(null);
 const trigger=useRef<()=>void>(()=>{});
 const refresh=useCallback(()=>trigger.current(),[]);
 useEffect(()=>{
  let active=true,busy=false,queued=false;
  const read=async()=>{if(!active)return;if(busy){queued=true;return}busy=true;L(true);try{const value=await loader();if(active){D(value);E('');U(Date.now())}}catch(e){if(active){E(e instanceof Error?e.message:'Live map request failed.')}}finally{busy=false;if(active){L(false);if(queued){queued=false;void read()}}}};
  trigger.current=()=>void read();void read();
  const tick=()=>{if(!document.hidden)void read()};
  const t=interval>0?window.setInterval(tick,interval):undefined;if(interval>0){window.addEventListener("focus",tick);document.addEventListener("visibilitychange",tick)}
  return()=>{active=false;window.clearInterval(t);window.removeEventListener("focus",tick);document.removeEventListener("visibilitychange",tick);trigger.current=()=>{}};
 },[loader,interval]);
 return {data,error,loading,refresh,updated};
}



