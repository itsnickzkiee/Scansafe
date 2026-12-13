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
 const space={space_id:1,space_code:'A1',space_name:'Hallway A1',capacity:10,current_occupancy:2,is_primary:true,status:'active',shelter_id:1,accessible:true};
 const ev={evacuee_id:1,auth_user_id:uid,group_id:1,full_name:'Fixture Evacuee',registration_code:'TEST-01',group_size:2,age:35,gender:'Male',approval_status:'approved',current_status:'checked_in',registered_at:'2026-12-01T00:00:00Z',email:user.email,barangay:'Abangan Norte',city:'Marilao'};
 const summary={groups:1,people:2,evacuees:1,pending_requests:0,occupied:2,capacity:10,spaces:1,discrepancies:0};
 const account={evacuee:ev,barcode:{barcode_value:'FIXTURE-001',status:'active'},assignment:{assignment_id:1,space_id:1,group_id:1,assignment_status:'active'},space,shelter:{shelter_name:'Fixture Shelter'}};
 const maps={get_scansafe_registration_details:{evacuee:ev,group:{group_size:2},needs:[],valid_id:null,profile_photo:null},get_scansafe_registration_review_history:[],get_my_profile:{id:uid,role,full_name:'Fixture '+role},scansafe_admin_dashboard_snapshot:{stats:{pending_registrations:0,approved_evacuees:1,total_evacuees:1,total_capacity:10,current_occupancy:2,available_spaces:1,occupancy_percent:20},evacuees:[ev],spaces:[space],activity:[{event_type:"registration_submitted",title:"Registration submitted",description:"Fixture activity",created_at:"2026-12-05T00:00:00Z"}],warnings:[]},get_scansafe_notification_center:{owner_id:uid,items:[],unread_count:0,total_count:0},get_scansafe_operations:{owner_id:uid,mode:'admin',summary,current_operation:null,history:[],readmission_groups:[]},get_scansafe_need_requests:{owner_id:uid,mode:role==='evacuee'?'evacuee':'staff',eligible:false,requests:role==='evacuee'?[]:[{request_id:77,owner_id:"fixture-evacuee",version:2,status:"pending",priority:"urgent",full_name:"Fixture Requester",group_size:2,assignment_id:1,space_code:"A1",space_name:"Hallway A1",current_assignment:{assignment_id:1,space_code:"A1",space_name:"Hallway A1"},items:[{item_name:"Water",category:"water",quantity:2,unit:"bottles"}],notes:"Fixture request",response:"Existing reply",created_at:"2026-12-05T00:00:00Z",events:[]}],stats:{}},get_staff_message_contacts_v4:[{user_id:"fixture-evacuee",full_name:"Fixture Contact",unread_count:0}],get_staff_thread:[],get_scansafe_conversation_state:{cleared_at:null},staff_send_scansafe_message_v2:{receiver_id:"fixture-evacuee",message_id:44,sent_at:"2026-12-05T00:00:00Z"},get_recent_scan_history:[],scan_and_assign_evacuee:{valid:true,scan_state:"checked_in",full_name:"Fixture Evacuee",group_size:2,space_code:"A1"},get_scansafe_report_summary:{total_evacuees:1,approved_evacuees:1,pending_evacuees:0,active_shelters:1,total_capacity:10,current_occupancy:2,demographics:{},shelters:[{shelter_id:1,shelter_name:'Fixture Shelter',capacity:10,occupied:2}],verification_trend:[]},get_scansafe_evacuee_report_rows:[ev],get_scansafe_stay_history:[],get_scansafe_admin_audit:[],get_recent_report_exports:[],get_my_scansafe_account:account,get_my_scansafe_media:{owner_id:uid,evacuee_id:1,profile_photo:null,valid_id:null},get_scansafe_staff_group_stay:{group_id:1,stay_status:"assigned",display_status:"accommodated",arrival_time:"2026-12-05T00:00:00Z",space_name:"Hallway A1",shelter_name:"Fixture Shelter",previous_stay:{space_name:"Hallway A2",departure_time:"2026-12-01T00:00:00Z",release_reason:"Fixture departure"}},get_my_scansafe_stay:{group_id:1,stay_status:'checked_in'},get_scansafe_map_availability:[space],get_scansafe_active_map_occupants:[{assignment_id:1,space_id:1,group_id:1,full_name:"Fixture Occupant",group_size:2,map_status:"checked_in"}],get_my_admin_thread:[],get_my_scansafe_message_contact:{user_id:'fixture-staff',full_name:'Fixture Staff'}};
 window.fixtureSetMapOccupancy=(n)=>{space.current_occupancy=n};
 window.fixtureScanCalls=0;
 let cameraOptions, cameraActive=false;
 window.ScanSafeScannerCamera={
 init(o){cameraOptions=o;return this},
 async start(){cameraActive=true;cameraOptions.onStatus({state:"scanning",message:"Fixture camera ready"});return true},
 async stop(){cameraActive=false;cameraOptions?.onStatus({state:"idle",message:"Fixture camera stopped"});return true},
 inspect(){return {active:cameraActive,state:cameraActive?"scanning":"idle"}}
 };
 window.fixtureDecode=async(value)=>{if(!cameraActive)return;cameraActive=false;cameraOptions.onStatus({state:"processing",message:"Fixture captured"});await cameraOptions.onDecode(value);cameraOptions.onStatus({state:"captured",message:"Fixture scan complete"})};
 window.fetch=async(input,init)=>{
  const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
  if(url.origin===location.origin)return original(input,init);
  const method=(init?.method||(input instanceof Request?input.method:'GET')).toUpperCase();
  const rpc=url.pathname.match(/\/rest\/v1\/rpc\/([^/]+)/);
  if(rpc){if(rpc[1]==="update_scansafe_need_request"){const args=JSON.parse(init?.body||"{}");const row=maps.get_scansafe_need_requests.requests[0];if(args.p_request_id!==77||args.p_expected_version!==row.version)return new Response(JSON.stringify({code:"40001",message:"Fixture version mismatch"}),{status:409});row.status=args.p_status;row.response=args.p_response;row.version++;return new Response(JSON.stringify(row),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="scan_and_assign_evacuee")window.fixtureScanCalls++;if(!Object.hasOwn(maps,rpc[1]))return new Response(JSON.stringify({code:'PGRST202',message:'Fixture endpoint not implemented'}),{status:404});return new Response(JSON.stringify(maps[rpc[1]]),{status:200,headers:{'Content-Type':'application/json'}})}
  if(url.pathname==='/auth/v1/user')return new Response(JSON.stringify(user),{status:200,headers:{'Content-Type':'application/json'}});
  const table=url.pathname.match(/\/rest\/v1\/([^/]+)$/);
  if(table){const rows={profiles:[{id:uid,full_name:'Fixture '+role,role}],evacuees:[ev],accommodation_spaces:[space],shelters:[{shelter_id:1,shelter_name:'Fixture Shelter',status:'active'}],accommodation_assignments:[],need_requests:[],scan_logs:[],barcodes:[]}[table[1]]||[];return new Response(method==='HEAD'?null:JSON.stringify(rows),{status:200,headers:{'Content-Type':'application/json','Content-Range':rows.length?'0-'+(rows.length-1)+'/'+rows.length:'*/0'}})}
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
 await check('guest','/','Login to ScanSafe');
 await check('guest','/register','Create evacuee account');
 for(const [p,t] of [['dashboard','Pending Registration Requests'],['registrations','Registration queue'],['evacuees','Evacuee directory'],['scanner','Recent database scan history'],['accommodation','Capacity overview'],['needs','Request queue'],['operations','Current evacuation'],['messages','Chats'],['notifications','Notification center'],['reports','Evacuee Analytics'],['users','User administration'],['settings','System preferences'],['diagnostics','Connection diagnostics']])await check('admin','/app/'+p,t);
 await check('staff','/app/settings','Pending Registration Requests');
 await check('evacuee','/evacuee','Evacuee portal');
 for(const t of ['My Information','Barcode','Accommodation','Needs Requests','Messages','Notifications','Stay History']){
  await evaluate('Array.from(document.querySelectorAll("button")).find(b=>b.textContent.trim()==='+JSON.stringify(t)+')?.click()');await sleep(500);
  const state=await evaluate('({text:document.body?.innerText||"",error:document.documentElement.dataset.auditError||""})');
  const expected={'My Information':'Personal registration','Barcode':'Personal barcode','Accommodation':'Assigned accommodation','Needs Requests':'Request assistance','Messages':'Fixture Staff','Notifications':'Notification center','Stay History':'Latest shelter stay'}[t];
  const ok=state?.text.includes(expected)&&!state.text.includes('Unable to open this module')&&!state.text.includes('ScanSafe could not open');console.log((ok?'PASS':'FAIL')+' evacuee tab '+t+(ok?'':' | '+JSON.stringify(state).slice(0,180)));ok?passed++:failed++;
 }
  const interaction=async(name,action,expected)=>{
  await evaluate(action);let state;
  for(let i=0;i<25;i++){await sleep(200);state=await evaluate('document.body?.innerText||""');if(state.includes(expected))break}
  const ok=state.includes(expected)&&!state.includes('Unable to open this module')&&!state.includes('ScanSafe could not open');
  console.log((ok?'PASS':'FAIL')+' control '+name+(ok?'':' | expected '+expected));ok?passed++:failed++;
 };
 await check('admin','/app/dashboard','Pending Registration Requests');
 const dashboard=await evaluate('(()=>{const el=document.querySelector(".dashboard-workspace");return !!el&&el.innerText.includes("Recent Activity")&&el.innerText.includes("Accommodation Overview")&&el.innerText.includes("Alerts & Attention")&&el.innerText.includes("No pending registrations.")&&el.innerText.includes("Fixture activity")&&el.innerText.includes("Auto refresh every 15s")&&Array.from(el.querySelectorAll(".dashboard-kpi strong")).map(e=>e.textContent).join(",")==="0,1,2,1"})()');
 console.log((dashboard?'PASS':'FAIL')+' dashboard snapshot KPIs and legacy panels');dashboard?passed++:failed++;
 await check('admin','/app/evacuees','Evacuee directory');
 await interaction('evacuee detail drawer',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('View details'))?.click()`,'Evacuee information');
 await interaction('staff stay RPC details',`void 0`,'Previous stay');
 await interaction('directory opens registration review',`Array.from(document.querySelectorAll('dialog button')).find(b=>b.textContent.includes('Open registration details'))?.click()`,'Registration information');
 await evaluate('document.querySelector("dialog .icon-btn")?.click()');
 await sleep(200);
 await evaluate('document.querySelector("dialog .icon-btn")?.click()');
 await sleep(200);
 await check('admin','/app/registrations','Registration queue');
 await interaction('registration review opens',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('Review details'))?.click()`,'Registration information');
 await interaction('approved review shows barcode status',`void 0`,'Barcode status');
 await evaluate('document.querySelector("dialog .icon-btn")?.click()');
 await sleep(300);
 await interaction('registration status filter',`(()=>{const s=document.querySelector('select[aria-label="Filter status"]');if(s){s.value='Approved';s.dispatchEvent(new Event('change',{bubbles:true}))}})()`,'Fixture Evacuee');
 await send('Emulation.setDeviceMetricsOverride',{width:1366,height:768,deviceScaleFactor:1,mobile:false});
 await check('admin','/app/accommodation','Capacity overview');
 await sleep(450);
 const geometry=await evaluate('(()=>{const a=document.querySelector(".map-primary-column"),b=document.querySelector(".map-info-column"),g=document.querySelector(".map-workspace-grid");const x=a.getBoundingClientRect(),y=b.getBoundingClientRect(),z=g.getBoundingClientRect();return {mapWidth:Math.round(x.width),detailsWidth:Math.round(y.width),gap:Math.round(y.left-x.right),sameTop:Math.abs(x.top-y.top)<4,detailsBackground:getComputedStyle(b).backgroundColor,gridWidth:Math.round(z.width),ok:x.width>y.width*1.7&&y.width>=310&&y.left>x.right&&Math.abs(x.top-y.top)<4&&y.right<=z.right+1&&b.tagName==="DIV"}})()');
 console.log((geometry.ok?'PASS':'FAIL')+' desktop map geometry '+JSON.stringify(geometry));geometry.ok?passed++:failed++;
 await evaluate('window.fixtureSetMapOccupancy(3)');
 let refreshed=false;
 for(let n=0;n<35;n++){await sleep(250);refreshed=await evaluate('document.querySelectorAll(".accommodation-workspace .stat-number")[1]?.textContent==="3"');if(refreshed)break}
 console.log((refreshed?'PASS':'FAIL')+' map occupancy updates automatically without refresh click');refreshed?passed++:failed++;
 await interaction('map selection A1',`document.querySelector('button[title="A1"]')?.click()`,'Hallway A1');
 await check('admin','/app/needs','Request queue');
 await interaction('needs request opens',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('Review'))?.click()`,'Requested supplies');
 const needsDraft=await evaluate('document.querySelector("dialog textarea")?.value==="Existing reply"&&document.querySelector("dialog select")?.value==="pending"');
 console.log((needsDraft?'PASS':'FAIL')+' existing reply and status prefilled');needsDraft?passed++:failed++;
 await evaluate('(()=>{const s=document.querySelector("dialog select");s.value="preparing";s.dispatchEvent(new Event("change",{bubbles:true}))})()');
 await sleep(200);
 await interaction('needs status update',`Array.from(document.querySelectorAll('dialog button')).find(b=>b.textContent.includes('Save update'))?.click()`,'Update confirmed by server');
 await check('admin','/app/scanner','Recent database scan history');
 await interaction('camera start control',`document.querySelector(".scanner-start")?.click()`,'Fixture camera ready');
 await evaluate('window.fixtureDecode("FIXTURE-001")');
 await sleep(500);
 const cameraCheck=await evaluate('window.fixtureScanCalls===1&&document.querySelector(".scanner-result .scan-result-banner h2")?.textContent==="Checked in"&&document.querySelector(".scanner-start")?.textContent.includes("Scan next")');
 console.log((cameraCheck?'PASS':'FAIL')+' camera callback auto-submits exactly one simulated scan');cameraCheck?passed++:failed++;
 await check('admin','/app/scanner','Recent database scan history');
 await interaction('manual barcode submit',`(()=>{const i=document.querySelector('input[placeholder="Enter or scan existing barcode"]');if(i){Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'FIXTURE-001');i.dispatchEvent(new Event('input',{bubbles:true}));setTimeout(()=>Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('Verify & process scan'))?.click(),100)}})()`,'Checked in');
 await check('admin','/app/messages','Chats');
 await interaction('open conversation',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('Fixture Contact'))?.click()`,'Clear view');
 await interaction('send simulated message',`(()=>{const i=document.querySelector('textarea[placeholder="Type a message..."]');if(i){Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(i,'Fixture test message');i.dispatchEvent(new Event('input',{bubbles:true}));setTimeout(()=>document.querySelector('button[aria-label="Send message"]')?.click(),100)}})()`,'Message accepted by backend.');
 await check('admin','/app/reports','Evacuee Analytics');
 await interaction('reports shelter tab',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Shelter Analytics')?.click()`,'Current shelter capacity');
 await interaction('reports needs tab',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Needs Analytics')?.click()`,'Request status');
 await interaction('reports stay tab',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Stay History')?.click()`,'Latest 1,000 stays');
 await interaction('reports audit tab',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Audit Trail')?.click()`,'Audit trail (administrator)');
 await interaction('reports generated tab',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Generated Reports')?.click()`,'Recent generated reports');
 await check('admin','/app/settings','System preferences');
 await interaction('save browser preferences',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Save preferences')?.click()`,'Preferences saved for this account');
  await check('admin','/app/accommodation','Capacity overview');
 await interaction('selected space occupant list',`document.querySelector('button[data-space="A1"]')?.click()`,'Fixture Occupant');
 const mapCheck=await evaluate('document.querySelectorAll(".legacy-floor button[data-space]").length===7 && document.querySelector(".legacy-floor img").getAttribute("src").includes("floor-plan-light.png") && getComputedStyle(document.querySelector("button[data-space=A2]")).backgroundColor==="rgba(0, 0, 0, 0)"');
 console.log((mapCheck?'PASS':'FAIL')+' fixed map image and seven transparent hotspots');mapCheck?passed++:failed++;
 await interaction('unconfigured hotspot remains selectable',`document.querySelector('button[data-space="A2"]')?.click()`,'Live space data unavailable or ambiguous.');
 await check('admin','/app/messages','Chats');
 await interaction('compose recipient picker',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Compose')?.click()`,'New message');
 await interaction('compose selects recipient',`(()=>{Array.from(document.querySelectorAll('dialog button')).find(b=>b.textContent.includes('Fixture Contact'))?.click();setTimeout(()=>Array.from(document.querySelectorAll('dialog button')).find(b=>b.textContent.trim()==='Open conversation')?.click(),100)})()`,'Clear view');
 await evaluate(`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Supply Request')?.click()`);
 await sleep(250);
 const templateCheck=await evaluate('document.querySelector(".message-composer textarea")?.value.startsWith("Supply Request:")===true');
 console.log((templateCheck?'PASS':'FAIL')+' quick template inserts editable chat draft');templateCheck?passed++:failed++;
 await check('evacuee','/evacuee','Evacuee portal');
 await interaction('evacuee assigned map',`Array.from(document.querySelectorAll('button')).find(b=>b.textContent.trim()==='Accommodation')?.click()`,'Locate my space');
 const ownCheck=await evaluate('document.querySelector("button[data-space=A1]")?.classList.contains("own-space")===true');
 console.log((ownCheck?'PASS':'FAIL')+' assigned space highlighted');ownCheck?passed++:failed++;
  await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
 await sleep(400);
 const mobileReady=await evaluate('getComputedStyle(document.querySelector(".mobile-explore-static")).display!=="none"');
 console.log((mobileReady?'PASS':'FAIL')+' mobile explore control visible');mobileReady?passed++:failed++;
 await evaluate('document.querySelector(".mobile-explore-static")?.click()');await sleep(500);
 const opened=await evaluate('document.querySelector(".map-explore-dialog")?.open===true');
 console.log((opened?'PASS':'FAIL')+' mobile map opens in modal');opened?passed++:failed++;
 await evaluate('document.querySelector(".map-viewer-tools button:nth-of-type(2)")?.click()');await sleep(250);
 const zoomed=await evaluate('document.querySelector(".map-viewer-tools span")?.textContent==="150%"');
 console.log((zoomed?'PASS':'FAIL')+' zoom changes scale');zoomed?passed++:failed++;
 await evaluate('Array.from(document.querySelectorAll(".map-viewer-tools button")).find(b=>b.textContent.includes("Center on My Space"))?.click()');await sleep(300);
 const centered=await evaluate('document.querySelector(".map-viewer-tools span")?.textContent==="200%" && document.querySelector(".map-explore-dialog button[data-space=A1]")?.classList.contains("own-space")');
 console.log((centered?'PASS':'FAIL')+' center on assigned space');centered?passed++:failed++;
 await evaluate('Array.from(document.querySelectorAll(".map-explore-dialog header button")).find(b=>b.textContent.includes("Reset"))?.click()');await sleep(250);
 const reset=await evaluate('document.querySelector(".map-viewer-tools span")?.textContent==="100%"');
 console.log((reset?'PASS':'FAIL')+' reset map zoom');reset?passed++:failed++;
 await evaluate('document.querySelector(".map-done")?.click()');await sleep(250);
 const closed=await evaluate('!document.querySelector(".map-explore-dialog")');
 console.log((closed?'PASS':'FAIL')+' Done closes modal');closed?passed++:failed++;
 console.log('Browser fixture checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;
 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});

















