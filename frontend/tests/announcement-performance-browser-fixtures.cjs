const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),http=require('node:http'),{spawn}=require('node:child_process');
const root=process.cwd(),dist=path.join(root,'dist');
const profile=fs.mkdtempSync(path.join(os.tmpdir(),'scansafe-browser-audit-'));
const chrome=path.join(process.env.ProgramFiles,'Google/Chrome/Application/chrome.exe');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
const bootstrap=()=>{
 const role=new URL(location.href).searchParams.get('role')||'guest';
 const uid='00000000-0000-4000-8000-000000000001';
 const user={id:uid,aud:'authenticated',role:'authenticated',email:'fixture@example.test',app_metadata:{provider:'email'},user_metadata:{role},created_at:'2026-01-01T00:00:00Z'};
 const enc=o=>btoa(JSON.stringify(o)).replaceAll('=','').replaceAll('+','-').replaceAll('/','_');
 const jwt=enc({alg:'HS256',typ:'JWT'})+'.'+enc({sub:uid,role:'authenticated',exp:Math.floor(Date.now()/1000)+3600})+'.fixture';
 if(role==='guest')localStorage.removeItem('scansafe-react-auth');
 else localStorage.setItem('scansafe-react-auth',JSON.stringify({access_token:jwt,refresh_token:'fixture',expires_at:Math.floor(Date.now()/1000)+3600,expires_in:3600,token_type:'bearer',user}));
 const original=window.fetch.bind(window);window.confirm=()=>true;new MutationObserver(()=>{const b=document.querySelector('.ss-action-dialog[open] .ss-action-confirm');if(b&&!b.disabled)b.click()}).observe(document.documentElement,{childList:true,subtree:true,attributes:true,attributeFilter:['open']});
 const calls={};window.fixtureCalls=calls;
 const note={notification_id:99,title:'Fixture bulletin',message:'Fixture notice',category:'announcement',notification_level:'info',created_at:'2026-12-05T00:00:00Z',is_read:true};
 const maps={get_my_profile:{id:uid,role,full_name:'Fixture '+role},current_user_role:role,is_staff:['admin','staff'].includes(role),get_scansafe_notification_center:{owner_id:uid,items:[note],unread_count:0,total_count:1,pending_ack_count:0},get_scansafe_announcement_tracking:{viewer_id:uid,publications:[{notification_id:99,title:note.title,audience:'evacuees',notification_level:'info',intended_count:1,opened_count:1,acknowledged_count:0,requires_ack:false}]},get_scansafe_announcement_sms_monitor:{owner_id:uid,dispatch_enabled:true,counts:{},jobs:[]},get_scansafe_announcement_push_monitor:{owner_id:uid,dispatch_enabled:false,enrolled_devices:0,counts:{},jobs:[]},get_scansafe_sms_dashboard:{viewer_id:uid,jobs:[],summary:{total:0,counts:{},as_of:'2026-12-08T05:30:00Z'}}};
 window.fetch=async(input,init)=>{
  const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
  if(url.origin===location.origin)return original(input,init);
  const method=(init?.method||(input instanceof Request?input.method:'GET')).toUpperCase();
  const rpc=url.pathname.match(/\/rest\/v1\/rpc\/([^/]+)/);
  if(rpc){const n=rpc[1];calls[n]=(calls[n]||0)+1;if(!Object.hasOwn(maps,n))return new Response(JSON.stringify({code:'PGRST202',message:'Fixture endpoint not implemented'}),{status:404});return new Response(JSON.stringify(maps[n]),{status:200,headers:{'Content-Type':'application/json'}})}
  if(url.pathname==='/auth/v1/user')return new Response(JSON.stringify(user),{status:200,headers:{'Content-Type':'application/json'}});
  const table=url.pathname.match(/\/rest\/v1\/([^/]+)$/);
  if(table){const rows=table[1]==='profiles'?[maps.get_my_profile]:[];return new Response(method==='HEAD'?null:JSON.stringify(rows),{status:200,headers:{'Content-Type':'application/json','Content-Range':rows.length?'0-'+(rows.length-1)+'/'+rows.length:'*/0'}})}
  return new Response('{}',{status:403});
 };
 window.addEventListener('error',e=>{document.documentElement.dataset.auditError=String(e.message||'resource error').slice(0,160)});
 window.addEventListener('unhandledrejection',e=>{document.documentElement.dataset.auditError=String(e.reason?.message||'rejection').slice(0,160)});
 // No actual service worker or network calls in this isolated test.
 if(navigator.serviceWorker)navigator.serviceWorker.register=()=>Promise.reject(new Error('disabled in fixture'));
};
const server=http.createServer((req,res)=>{
 const pathname=new URL(req.url,'http://localhost').pathname;
 const f=path.join(dist,pathname==='/'?'index.html':pathname);
 if(!f.startsWith(dist)||!fs.existsSync(f)||!fs.statSync(f).isFile()){res.writeHead(404);res.end();return}
 const ext=path.extname(f);res.setHeader('Content-Type',({'.html':'text/html','.js':'text/javascript','.css':'text/css','.png':'image/png','.jpg':'image/jpeg','.webmanifest':'application/manifest+json'})[ext]||'application/octet-stream');
 if(ext==='.html')res.end(fs.readFileSync(f,'utf8').replace('<head>','<head><script>('+bootstrap.toString()+')()</script>'));else fs.createReadStream(f).pipe(res);
});
(async()=>{
 await new Promise(r=>server.listen(0,'127.0.0.1',r));
 const port=server.address().port;
 const proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--disable-background-networking','--proxy-server=http://127.0.0.1:9','--proxy-bypass-list=127.0.0.1','--user-data-dir='+profile,'--remote-debugging-port=0','about:blank'],{stdio:'ignore'});
 try{
 const active=path.join(profile,'DevToolsActivePort');
 for(let i=0;i<100&&!fs.existsSync(active);i++)await sleep(150);
 if(!fs.existsSync(active))throw Error('Isolated Chrome CDP did not start');
 const dp=fs.readFileSync(active,'utf8').split(/\r?\n/)[0];
 const targets=await (await fetch('http://127.0.0.1:'+dp+'/json/list')).json();
 const socket=new WebSocket(targets.find(t=>t.type==='page').webSocketDebuggerUrl);
 await new Promise((r,j)=>{socket.onopen=r;socket.onerror=j});
 let id=0;const pending=new Map();
 socket.onmessage=e=>{const m=JSON.parse(e.data);if(m.id&&pending.has(m.id)){const [r,j]=pending.get(m.id);pending.delete(m.id);m.error?j(m.error):r(m.result)}};
 const send=(method,params={})=>new Promise((r,j)=>{const n=++id;pending.set(n,[r,j]);socket.send(JSON.stringify({id:n,method,params}));setTimeout(()=>{if(pending.delete(n))j(Error(method+' timeout'))},6000).unref()});
 const evaluate=async expression=>(await send('Runtime.evaluate',{expression,returnByValue:true})).result.value;
 let passed=0,failed=0;
 const check=async(role,route,expected)=>{
  await send('Page.navigate',{url:'http://127.0.0.1:'+port+'/?role='+role+'#'+route});
  let state;
  for(let i=0;i<35;i++){await sleep(200);state=await evaluate('({text:document.body?.innerText||"",hash:location.hash,error:document.documentElement.dataset.auditError||""})');if(state?.text.includes(expected)&&!state.text.includes('Loading your ScanSafe account'))break}
  const ok=state?.text.includes(expected)&&!state.text.includes('ScanSafe could not open')&&!state.text.includes('Unable to open this module');
  console.log((ok?'PASS':'FAIL')+' '+role+' '+route+' expected='+expected+(ok?'':' | '+JSON.stringify(state).slice(0,220)));ok?passed++:failed++;
 };
  const interaction=async(name,action,expected)=>{
  await evaluate(action);let state;
  for(let i=0;i<25;i++){await sleep(200);state=await evaluate('document.body?.innerText||""');if(state.includes(expected))break}
  const ok=state.includes(expected)&&!state.includes('Unable to open this module')&&!state.includes('ScanSafe could not open');
  console.log((ok?'PASS':'FAIL')+' control '+name+(ok?'':' | expected '+expected));ok?passed++:failed++;
 };
 await send('Emulation.setDeviceMetricsOverride',{width:1366,height:768,deviceScaleFactor:1,mobile:false});
 await check('admin','/app/announcements','Announcement SMS broadcast');
 const run=async(name,action,predicate)=>{await evaluate(action);let ok=false;for(let i=0;i<35;i++){await sleep(150);ok=await evaluate(predicate);if(ok)break}console.log((ok?'PASS':'FAIL')+' '+name);if(!ok){console.log(await evaluate('JSON.stringify({calls:window.fixtureCalls,width:innerWidth,scroll:document.documentElement.scrollWidth,text:document.body.innerText.slice(-1700)})'));throw Error('Stop after first failing check')}passed++};
 const tab=(label)=>'Array.from(document.querySelectorAll(".announcement-nav button")).find(b=>b.textContent.includes('+JSON.stringify(label)+')).click()';
 await sleep(6500);
 await run('compose polls one notice stream and no hidden monitors','void 0','window.fixtureCalls.get_scansafe_notification_center>=2&&window.fixtureCalls.get_scansafe_notification_center<=4&&!window.fixtureCalls.get_scansafe_announcement_tracking&&!window.fixtureCalls.get_scansafe_announcement_sms_monitor&&!window.fixtureCalls.get_scansafe_announcement_push_monitor&&!window.fixtureCalls.get_scansafe_sms_dashboard');
 await run('tracking loads only its own monitor',tab('Reach & acknowledgment'),'window.fixtureCalls.get_scansafe_announcement_tracking===1&&!window.fixtureCalls.get_scansafe_announcement_sms_monitor&&!window.fixtureCalls.get_scansafe_announcement_push_monitor');
 await run('delivery starts SMS and FCM monitor only',tab('Delivery status'),'window.fixtureCalls.get_scansafe_announcement_sms_monitor>=1&&window.fixtureCalls.get_scansafe_announcement_push_monitor>=1&&!window.fixtureCalls.get_scansafe_sms_dashboard');
 await evaluate('window.fixtureTrackingAtDelivery=window.fixtureCalls.get_scansafe_announcement_tracking');await sleep(3600);
 await run('hidden tracking does not continue polling','void 0','window.fixtureCalls.get_scansafe_announcement_tracking===window.fixtureTrackingAtDelivery');
 await run('operational SMS loads on expansion','Array.from(document.querySelectorAll("summary")).find(e=>e.textContent==="Other operational SMS").click()','window.fixtureCalls.get_scansafe_sms_dashboard>=1');
 await run('inbox reuses existing notification stream',tab('Inbox'),'document.querySelector(".announcement-section:not([hidden])").innerText.includes("Fixture bulletin")');
 await evaluate('window.fixtureDeliveryAtInbox=window.fixtureCalls.get_scansafe_announcement_sms_monitor;window.fixturePushAtInbox=window.fixtureCalls.get_scansafe_announcement_push_monitor');await sleep(5600);
 await run('hidden delivery monitors pause','void 0','window.fixtureCalls.get_scansafe_announcement_sms_monitor===window.fixtureDeliveryAtInbox&&window.fixtureCalls.get_scansafe_announcement_push_monitor===window.fixturePushAtInbox');
 for(const width of [1366,768,390,320]){
  await send('Emulation.setDeviceMetricsOverride',{width,height:844,deviceScaleFactor:1,mobile:width<768});await sleep(350);
  for(const label of ['Compose','Reach & acknowledgment','Delivery status','Inbox']){
   await run('announcement '+label+' fits '+width+'px',tab(label),'document.documentElement.scrollWidth<=window.innerWidth+1&&document.querySelector(".announcement-section:not([hidden])")?.getBoundingClientRect().right<=innerWidth+1');
  }
 }
 await check('admin','/app/notifications','Notification center');
 await run('notification route uses layout stream','void 0','document.querySelector(".notification-workspace")!==null');
 console.log('Browser fixture checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;
 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});
