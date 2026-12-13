export const soundPresets={classic:{label:'Classic beep',frequency:740,type:'sine'},soft:{label:'Soft chime',frequency:523,type:'sine'},bright:{label:'Bright ping',frequency:1046,type:'sine'},digital:{label:'Digital tick',frequency:660,type:'triangle'}} as const;
export type SoundPreset=keyof typeof soundPresets;
const validTone=(v:unknown):v is SoundPreset=>typeof v==='string'&&Object.hasOwn(soundPresets,v);
export type Preferences={emergencyHighlight:boolean;scanSound:boolean;dashboardRefresh:boolean;scanTone:SoundPreset;noticeSound:boolean;noticeTone:SoundPreset};
export const defaults:Preferences={emergencyHighlight:true,scanSound:true,dashboardRefresh:true,scanTone:'classic',noticeSound:false,noticeTone:'soft'};
export function parsePreferences(raw:string|null):Preferences{
 try{const d=JSON.parse(raw??'null');if(!d||typeof d!=='object')return {...defaults};return {emergencyHighlight:typeof d.emergencyHighlight==='boolean'?d.emergencyHighlight:defaults.emergencyHighlight,scanSound:typeof d.scanSound==='boolean'?d.scanSound:defaults.scanSound,dashboardRefresh:typeof d.dashboardRefresh==='boolean'?d.dashboardRefresh:defaults.dashboardRefresh,scanTone:validTone(d.scanTone)?d.scanTone:defaults.scanTone,noticeSound:typeof d.noticeSound==='boolean'?d.noticeSound:defaults.noticeSound,noticeTone:validTone(d.noticeTone)?d.noticeTone:defaults.noticeTone}}catch{return {...defaults}}
}
const key=(owner:string)=>'scansafe.react.preferences.v1.'+owner;
export function loadPreferences(owner:string):Preferences{try{return parsePreferences(localStorage.getItem(key(owner)))}catch{return {...defaults}}}
export function savePreferences(owner:string,prefs:Preferences){if(!owner)throw Error('Sign in first.');localStorage.setItem(key(owner),JSON.stringify(prefs));window.dispatchEvent(new Event('scansafe-preferences-changed'))}
export function prepareScanSound(enabled:boolean,preset:SoundPreset='classic'):()=>void{
 if(!enabled)return ()=>{};
 try{
 const audio=new AudioContext();void audio.resume().catch(()=>{});
 let used=false;
 const timer=window.setTimeout(()=>{if(!used){used=true;void audio.close().catch(()=>{})}},60000);
 return ()=>{if(used)return;used=true;window.clearTimeout(timer);try{const tone=audio.createOscillator(),gain=audio.createGain();tone.type=soundPresets[preset].type;tone.frequency.value=soundPresets[preset].frequency;gain.gain.setValueAtTime(0.045,audio.currentTime);gain.gain.exponentialRampToValueAtTime(0.001,audio.currentTime+0.14);tone.connect(gain);gain.connect(audio.destination);tone.start();tone.stop(audio.currentTime+0.15);tone.onended=()=>{void audio.close().catch(()=>{})}}catch{void audio.close().catch(()=>{})}};
 }catch{return ()=>{}}
}

