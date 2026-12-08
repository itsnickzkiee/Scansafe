import { useEffect,useState,useCallback } from 'react';
export function useLive<T>(load:()=>Promise<T>){
 const [data,setData]=useState<T|null>(null),[error,setError]=useState(''),[loading,setLoading]=useState(true),[version,setVersion]=useState(0);
 const refresh=useCallback(()=>setVersion(v=>v+1),[]);
 useEffect(()=>{let active=true;setLoading(true);setError('');load().then(result=>{if(active)setData(result)}).catch((e:unknown)=>{if(active){setData(null);setError(e instanceof Error?e.message:'Data could not be loaded.')}}).finally(()=>{if(active)setLoading(false)});return()=>{active=false};},[load,version]);
 return {data,error,loading,refresh};
}

