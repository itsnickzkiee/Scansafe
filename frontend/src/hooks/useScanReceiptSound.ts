import {useCallback,useEffect,useRef,useState} from 'react';
import {loadPreferences,savePreferences} from '../services/preferences';

// A user gesture unlocks audio; polling/camera callbacks can then play a short tone.
export function useScanReceiptSound(owner?:string){
 const context=useRef<AudioContext|null>(null),[ready,Ready]=useState(false);
 const play=useCallback(()=>{
  const a=context.current;if(!owner||!loadPreferences(owner).scanSound||!a||a.state!=='running')return;
  try{const o=a.createOscillator(),g=a.createGain(),t=a.currentTime;o.type='sine';o.frequency.value=740;g.gain.setValueAtTime(.045,t);g.gain.exponentialRampToValueAtTime(.001,t+.14);o.connect(g);g.connect(a.destination);o.start(t);o.stop(t+.15)}catch{/* audio is optional */}
 },[owner]);
 const unlock=useCallback(async()=>{
  if(!owner||!loadPreferences(owner).scanSound)return;
  try{const a=context.current??(context.current=new AudioContext());await a.resume();if(context.current===a)Ready(a.state==='running')}catch{Ready(false)}
 },[owner]);
 useEffect(()=>{
  if(!owner)return;
  const gesture=()=>{if(context.current?.state!=='running')void unlock()};
  document.addEventListener('pointerdown',gesture);document.addEventListener('keydown',gesture);
  return()=>{document.removeEventListener('pointerdown',gesture);document.removeEventListener('keydown',gesture);const a=context.current;context.current=null;if(a)void a.close().catch(()=>{})};
 },[owner,unlock]);
 async function enable(){if(!owner)return;try{const p=loadPreferences(owner);if(!p.scanSound)savePreferences(owner,{...p,scanSound:true});await unlock();play()}catch{/* browser storage/audio may be unavailable */}}
 return {ready,enable,play};
}
