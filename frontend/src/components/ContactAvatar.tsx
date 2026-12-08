import {useEffect,useState} from 'react';
import {backend} from '../services/supabase';
export function ContactAvatar({name,path,owner}:{name:string;path?:string;owner:string}){
 const [url,U]=useState('');
 useEffect(()=>{let active=true;U('');if(path&&path.startsWith(owner+'/'))backend().storage.from('scansafe-account-media').createSignedUrl(path,300).then(({data,error})=>{if(active&&!error&&data?.signedUrl)U(data.signedUrl)}).catch(()=>{});return()=>{active=false}},[path,owner]);
 return <span className="chat-avatar">{url?<img src={url} alt="" referrerPolicy="no-referrer" onError={()=>U('')}/>:name.trim().split(/\s+/).slice(0,2).map(s=>s[0]).join('').toUpperCase()||'?'}</span>
}

