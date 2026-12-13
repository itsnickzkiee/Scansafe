import {useCallback,useEffect,useRef,useState} from 'react';
import {loadPreferences,savePreferences,soundPresets} from '../services/preferences';

// A user gesture unlocks audio; polling/camera callbacks can then play a short tone.
export function useScanReceiptSound(owner?:string,channel:'scan'|'notice'='scan'){
 const context=useRef<AudioContext|null>(null),[ready,Ready]=useState(false);
 const play=useCallback(()=>{
  const a=context.current;if(!owner||!a||a.state!=='running')return;const p=loadPreferences(owner);if(!(channel==='scan'?p.scanSound:p.noticeSound))return;const preset=soundPresets[channel==='scan'?p.scanTone:p.noticeTone];
  try{const o=a.createOscillator(),g=a.createGain(),t=a.currentTime;o.type=preset.type;o.frequency.value=preset.frequency;g.gain.setValueAtTime(.045,t);g.gain.exponentialRampToValueAtTime(.001,t+.14);o.connect(g);g.connect(a.destination);o.start(t);o.stop(t+.15)}catch{/* audio is optional */}
 },[owner,channel]);
 const unlock=useCallback(async()=>{
  if(!owner)return;const p=loadPreferences(owner);if(!(channel==='scan'?p.scanSound:p.noticeSound))return;
  try{const a=context.current??(context.current=new AudioContext());await a.resume();if(context.current===a)Ready(a.state==='running')}catch{Ready(false)}
 },[owner,channel]);
 useEffect(()=>{
  if(!owner)return;
  const gesture=()=>{if(context.current?.state!=='running')void unlock()};
  document.addEventListener('pointerdown',gesture);document.addEventListener('keydown',gesture);
  return()=>{document.removeEventListener('pointerdown',gesture);document.removeEventListener('keydown',gesture);const a=context.current;context.current=null;if(a)void a.close().catch(()=>{})};
 },[owner,unlock]);
 async function enable(){if(!owner)return;try{const p=loadPreferences(owner);if(channel==='scan'&&!p.scanSound)savePreferences(owner,{...p,scanSound:true});else if(channel==='notice'&&!p.noticeSound)savePreferences(owner,{...p,noticeSound:true});await unlock();play()}catch{/* browser storage/audio may be unavailable */}}
 return {ready,enable,play};
}
