const CACHE='scansafe-react-offline-v2';
const fallback=new URL('offline.html',self.registration.scope).href;
const manual=new URL('manual-contingency.html',self.registration.scope).href;
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll([fallback,manual]))));
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('scansafe-react-offline-')&&k!==CACHE).map(k=>caches.delete(k))))));
// Only two static blank information documents are cached; no authenticated pages or resident data.
self.addEventListener('fetch',event=>{
 if(event.request.method!=='GET'||event.request.mode!=='navigate'||new URL(event.request.url).origin!==self.location.origin)return;
 event.respondWith(fetch(event.request).catch(()=>caches.match(event.request.url===manual?manual:fallback).then(r=>r||Response.error())));
});
