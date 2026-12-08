import {Capacitor, type PluginListenerHandle} from '@capacitor/core';
import {PushNotifications} from '@capacitor/push-notifications';
import {notificationStageEnabled,assertNotificationOwner,setPushConsent} from './notificationStage';
let activeOwner:string|null=null,rotation:PluginListenerHandle|null=null;
let epoch=0,requestedOwner:string|null=null,cancelPending:(()=>void)|null=null;
let tail:Promise<unknown>=Promise.resolve();
export const nativePushStageEnabled=()=>notificationStageEnabled()&&Capacitor.isNativePlatform()&&Capacitor.getPlatform()==='android';
function serial<T>(work:()=>Promise<T>):Promise<T>{const result=tail.then(work,work);tail=result.catch(()=>{});return result}
function invalidate(){epoch++;cancelPending?.();cancelPending=null;requestedOwner=null;activeOwner=null;return epoch}
function current(owner:string,ticket:number){if(epoch!==ticket||requestedOwner!==owner)throw Error('Device enrollment cancelled because account or preference changed.')}
async function removeRotation(){const h=rotation;rotation=null;if(h)await h.remove()}
async function unregisterLocal(){await removeRotation();await PushNotifications.unregister();await PushNotifications.removeAllDeliveredNotifications()}
async function revoke(owner:string){let remote=false,local=false;try{await setPushConsent(owner,false,null,false);remote=true}catch{}try{await unregisterLocal();local=true}catch{}if(!remote||!local)throw Error('Device revocation not fully confirmed. Retry online and check Android notification settings.')}
export async function enrollPush(owner:string,confirmed:boolean){
 if(!nativePushStageEnabled()||!confirmed||!owner)throw Error('Explicit staged Android enrollment required.');
 const ticket=invalidate();requestedOwner=owner;
 return serial(async()=>{
 let registration:PluginListenerHandle|null=null,errorListener:PluginListenerHandle|null=null,timer:number|undefined;let registered=false;
 try{
  current(owner,ticket);await assertNotificationOwner(owner);current(owner,ticket);await removeRotation();
  let permission=await PushNotifications.checkPermissions();current(owner,ticket);
  if(permission.receive==='prompt'||permission.receive==='prompt-with-rationale')permission=await PushNotifications.requestPermissions();
  current(owner,ticket);if(permission.receive!=='granted')throw Error('Android notification permission not granted.');
  await assertNotificationOwner(owner);current(owner,ticket);
  let resolveToken:(token:string)=>void=()=>{},rejectToken:(error:Error)=>void=()=>{};
  const pending=new Promise<string>((resolve,reject)=>{resolveToken=resolve;rejectToken=reject;});void pending.catch(()=>{});
  cancelPending=()=>rejectToken(Error('Device enrollment cancelled.'));
  registration=await PushNotifications.addListener('registration',t=>resolveToken(t.value));current(owner,ticket);
  errorListener=await PushNotifications.addListener('registrationError',()=>rejectToken(Error('Device registration failed.')));current(owner,ticket);
  timer=window.setTimeout(()=>rejectToken(Error('Device registration timed out.')),20000);
  registered=true;
  await PushNotifications.register();
  const token=await pending;current(owner,ticket);await assertNotificationOwner(owner);current(owner,ticket);
  await setPushConsent(owner,true,token,true);current(owner,ticket);
  rotation=await PushNotifications.addListener('registration',t=>{
   if(activeOwner!==owner||epoch!==ticket)return;
   void serial(async()=>{if(activeOwner!==owner||epoch!==ticket)return;try{await assertNotificationOwner(owner);current(owner,ticket);await setPushConsent(owner,true,t.value,true)}catch{if(epoch===ticket){invalidate();try{await revoke(owner)}catch{/* unconfirmed cleanup; user must review */}}}}).catch(()=>{});
  });current(owner,ticket);activeOwner=owner;
 }catch(e){
  if(registered){try{await revoke(owner)}catch{/* cleanup not confirmed */}}
  if(epoch===ticket)invalidate();
  throw Error(e instanceof Error?e.message:'Registration not confirmed.');
 }finally{if(timer!==undefined)window.clearTimeout(timer);if(epoch===ticket)cancelPending=null;try{await registration?.remove()}finally{await errorListener?.remove()}}
 });
}
export async function disablePush(owner:string){
 if(!nativePushStageEnabled())throw Error('Staged device unavailable.');
 invalidate();
 return serial(()=>revoke(owner));
}
export async function revokePushBeforeExit(owner:string){
 if(!nativePushStageEnabled())return;
 await disablePush(owner);
}
// Called outside the auth callback: never run auth RPCs inside Supabase's auth lock.
// Account changes invalidate pending registrations and token updates immediately.
// The old account may already have lost authorization; do not claim remote revocation.
export async function observePushAccount(owner:string|null){
 if(!nativePushStageEnabled())return;
 const prior=requestedOwner??activeOwner;
 if(!prior||prior===owner)return;
 invalidate();
 return serial(async()=>{try{await revoke(prior)}catch{throw Error('Previous device enrollment cleanup not fully confirmed. Review Android notification settings.')}});
}
