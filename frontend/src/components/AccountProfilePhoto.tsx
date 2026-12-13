import {useEffect,useState,useCallback} from 'react';
import {backend} from '../services/supabase';
import {readReview} from '../services/registrations';
import {useMapRead} from '../hooks/useMapRead';
import './account-profile-photo.css';

// Every upload gets a fresh object path. Never show a previous path for a new record.
export function usePrivatePhoto(path:string|undefined){
 const [image,I]=useState<{path:string;url:string}|null>(null);
 useEffect(()=>{
  let active=true,running=false;
  I(null);
  if(!path)return;
  const read=async()=>{
   if(!active||running)return;
   running=true;
   try{
    const sb=backend(),before=await sb.auth.getSession(),uid=before.data.session?.user.id;
    if(before.error||!uid)return;
    const {data,error}=await sb.storage.from('scansafe-account-media').createSignedUrl(path,300);
    const after=await sb.auth.getSession();
    if(active&&!after.error&&after.data.session?.user.id===uid&&!error&&data?.signedUrl)I({path,url:data.signedUrl});
   }catch{/* private preview unavailable */}
   finally{running=false}
  };
  void read();const t=window.setInterval(()=>void read(),240000);
  return()=>{active=false;window.clearInterval(t)};
 },[path]);
 return {url:image?.path===path?image?.url:undefined,clear:()=>I(null)};
}

export function AccountProfilePhoto({name,path,className=''}:{name:string;path?:string;className?:string}){
 const {url,clear}=usePrivatePhoto(path);
 const initials=name.trim().split(/\s+/).slice(0,2).map(v=>v[0]?.toUpperCase()).join('')||'?';
 return <span className={'account-profile-photo '+className}>{url?<img key={url} src={url} alt={name+' profile photo'} referrerPolicy="no-referrer" onError={clear}/>:<span aria-label={name}>{initials}</span>}</span>;
}
export function StaffProfilePhoto({id,name,className='',large=false}:{id:number;name:string;className?:string;large?:boolean}){
 const load=useCallback(()=>readReview(id),[id]);
 const state=useMapRead(load,5000);
 const path=!state.error&&Number(state.data?.evacuee?.evacuee_id)===id?state.data?.profile_photo?.path:undefined;
 return <AccountProfilePhoto name={name} path={path} className={className+(large?' account-photo-large':'')}/>;
}
