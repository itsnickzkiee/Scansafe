import {backend} from './supabase';
export type SyncTopic='household'|'operations'|'needs'|'notices'|'messages'|'personnel'|'preferences'|'media';
export type SyncScope=SyncTopic|'all'|'household,operations'|'household,media'|'household,operations,needs'|'household,operations,needs,notices'|'household,operations,needs,personnel'|'operations,needs';
const known=new Set<string>(['household','operations','needs','notices','messages','personnel','preferences','media']);
const listeners=new Set<{scope:SyncScope;fn:()=>void}>();
export function subscribeSync(scope:SyncScope,fn:()=>void){const l={scope,fn};listeners.add(l);return()=>{listeners.delete(l)}}
export function notifySync(topic:SyncTopic|'all'){for(const l of listeners)if(topic==='all'||l.scope==='all'||l.scope.split(',').includes(topic))l.fn()}
export function connectSync(owner:string){
 if(!owner)return ()=>{};
 let active=true;const sb=backend(),pending=new Set<SyncTopic|'all'>();let timer:ReturnType<typeof setTimeout>|undefined;
 const queue=(topic:SyncTopic|'all')=>{if(!active)return;pending.add(topic);if(timer!==undefined)return;timer=setTimeout(()=>{timer=undefined;const topics=[...pending];pending.clear();if(!active)return;if(topics.includes('all'))notifySync('all');else topics.forEach(t=>notifySync(t))},200)};
 const receive=(event:{new:Record<string,unknown>})=>{const t=event.new?.topic;if(typeof t==='string'&&known.has(t))queue(t as SyncTopic)};
 const channel=sb.channel('scansafe-sync-'+owner+'-'+crypto.randomUUID())
 .on('postgres_changes',{event:'INSERT',schema:'public',table:'scansafe_sync_signals'},receive)
 .on('postgres_changes',{event:'UPDATE',schema:'public',table:'scansafe_sync_signals'},receive)
 .subscribe(status=>{if(status==='SUBSCRIBED')queue('all')});
 return()=>{active=false;if(timer!==undefined)clearTimeout(timer);pending.clear();void sb.removeChannel(channel)};
}
