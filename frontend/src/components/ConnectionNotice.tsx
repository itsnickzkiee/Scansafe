import {useEffect,useState} from 'react';
// Network hint only: online does not prove backend reachability.
export function useOnlineHint(){const [online,O]=useState(()=>navigator.onLine!==false);useEffect(()=>{const update=()=>O(navigator.onLine!==false);window.addEventListener('online',update);window.addEventListener('offline',update);update();return()=>{window.removeEventListener('online',update);window.removeEventListener('offline',update)}},[]);return online}
export function ConnectionNotice(){const online=useOnlineHint();return online?null:<div className="notice" role="alert">Network unavailable. Live verification, requests and reservations require a server response. Seek direct shelter assistance for urgent concerns.</div>}

