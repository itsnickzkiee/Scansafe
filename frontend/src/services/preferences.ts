export type Preferences={emergencyHighlight:boolean;scanSound:boolean;dashboardRefresh:boolean};
export const defaults:Preferences={emergencyHighlight:true,scanSound:true,dashboardRefresh:true};
export function parsePreferences(raw:string|null):Preferences{
 try{const d=JSON.parse(raw??'null');if(!d||typeof d!=='object')return {...defaults};return {emergencyHighlight:typeof d.emergencyHighlight==='boolean'?d.emergencyHighlight:defaults.emergencyHighlight,scanSound:typeof d.scanSound==='boolean'?d.scanSound:defaults.scanSound,dashboardRefresh:typeof d.dashboardRefresh==='boolean'?d.dashboardRefresh:defaults.dashboardRefresh}}catch{return {...defaults}}
}
const key=(owner:string)=>'scansafe.react.preferences.v1.'+owner;
export function loadPreferences(owner:string):Preferences{try{return parsePreferences(localStorage.getItem(key(owner)))}catch{return {...defaults}}}
export function savePreferences(owner:string,prefs:Preferences){if(!owner)throw Error('Sign in first.');localStorage.setItem(key(owner),JSON.stringify(prefs));window.dispatchEvent(new Event('scansafe-preferences-changed'))}
export function prepareScanSound(enabled:boolean):()=>void{
 if(!enabled)return ()=>{};
 try{
 const audio=new AudioContext();void audio.resume().catch(()=>{});
 let used=false;
 const timer=window.setTimeout(()=>{if(!used){used=true;void audio.close().catch(()=>{})}},60000);
 return ()=>{if(used)return;used=true;window.clearTimeout(timer);try{const tone=audio.createOscillator(),gain=audio.createGain();tone.type='sine';tone.frequency.value=740;gain.gain.setValueAtTime(0.045,audio.currentTime);gain.gain.exponentialRampToValueAtTime(0.001,audio.currentTime+0.14);tone.connect(gain);gain.connect(audio.destination);tone.start();tone.stop(audio.currentTime+0.15);tone.onended=()=>{void audio.close().catch(()=>{})}}catch{void audio.close().catch(()=>{})}};
 }catch{return ()=>{}}
}

