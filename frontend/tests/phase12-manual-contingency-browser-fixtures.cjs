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
 const maps={get_scansafe_registration_details:{evacuee:ev,group:{group_size:2},needs:[],valid_id:null,profile_photo:null},get_scansafe_registration_review_history:[],get_my_profile:{id:uid,role,full_name:'Fixture '+role},scansafe_admin_dashboard_snapshot:{stats:{pending_registrations:0,approved_evacuees:1,total_evacuees:1,total_capacity:10,current_occupancy:2,available_spaces:1,occupancy_percent:20},evacuees:[ev],spaces:[space],activity:[{event_type:"registration_submitted",title:"Registration submitted",description:"Fixture activity",created_at:"2026-12-05T00:00:00Z"}],warnings:[]},get_scansafe_notification_center:{owner_id:uid,items:[{notification_id:99,title:"Fixture shelter update",message:"Fixture message detail",category:"announcement",notification_level:"info",created_at:"2026-12-05T00:00:00Z",is_read:false}],unread_count:1,total_count:1,has_more:false},get_scansafe_operations:{owner_id:uid,mode:"admin",summary,current_operation:{operation_id:3,name:"Fixture evacuation",status:"active",opened_at:"2026-12-05T00:00:00Z"},history:[],readmission_groups:[]},preview_close_scansafe_operation:{operation_id:3,name:"Fixture evacuation",revision:"fixture-revision",summary},get_scansafe_need_requests:{owner_id:uid,mode:role==='evacuee'?'evacuee':'staff',eligible:false,requests:role==='evacuee'?[]:[{request_id:77,owner_id:"fixture-evacuee",version:2,status:"pending",priority:"urgent",full_name:"Fixture Requester",group_size:2,assignment_id:1,space_code:"A1",space_name:"Hallway A1",current_assignment:{assignment_id:1,space_code:"A1",space_name:"Hallway A1"},items:[{item_name:"Water",category:"water",quantity:2,unit:"bottles"}],notes:"Fixture request",response:"Existing reply",created_at:"2026-12-05T00:00:00Z",events:[]}],stats:{}},get_staff_message_contacts_v4:[{user_id:"fixture-evacuee",full_name:"Fixture Contact",unread_count:0}],get_staff_thread:[],get_scansafe_conversation_state:{cleared_at:null},staff_send_scansafe_message_v2:{receiver_id:"fixture-evacuee"},get_recent_scan_history:[],scan_and_assign_evacuee:{valid:true,scan_state:"checked_in",full_name:"Fixture Evacuee",group_size:2,space_code:"A1"},get_scansafe_report_summary:{total_evacuees:1,approved_evacuees:1,pending_evacuees:0,active_shelters:1,total_capacity:10,current_occupancy:2,demographics:{},shelters:[{shelter_id:1,shelter_name:'Fixture Shelter',capacity:10,occupied:2}],verification_trend:[]},get_scansafe_evacuee_report_rows:[ev],get_scansafe_stay_history:[],get_scansafe_admin_audit:[],get_recent_report_exports:[],get_my_scansafe_account:account,get_my_scansafe_media:{owner_id:uid,evacuee_id:1,profile_photo:null,valid_id:null},get_scansafe_staff_group_stay:{group_id:1,stay_status:"assigned",display_status:"accommodated",arrival_time:"2026-12-05T00:00:00Z",space_name:"Hallway A1",shelter_name:"Fixture Shelter",previous_stay:{space_name:"Hallway A2",departure_time:"2026-12-01T00:00:00Z",release_reason:"Fixture departure"}},get_my_scansafe_stay:{group_id:1,stay_status:'checked_in'},get_scansafe_map_availability:[space],get_scansafe_active_map_occupants:[{assignment_id:1,space_id:1,group_id:1,full_name:"Fixture Occupant",group_size:2,map_status:"checked_in"}],get_my_admin_thread:[],get_my_scansafe_message_contact:{user_id:'fixture-staff',full_name:'Fixture Staff'}};
 const reservation={viewer_id:uid,operation_id:3,active_operation_count:1,split_writes_enabled:false,recorded_capacity:10,stored_reserved:2,whole_reserved:2,split_reserved:0,reserved_slots:2,households:1,whole_households:1,split_households:0,mismatched_spaces:0,invalid_rows:0,conflicting_groups:0,consistent:true,spaces:[{...space,space_type:'hallway',whole_slots:2,split_slots:0,reserved_slots:2,mismatch:false}]};
 maps.get_scansafe_reservation_snapshot=reservation;
 window.fixtureBreakLedger=()=>{reservation.consistent=false;reservation.invalid_rows=1};
 window.fixtureRestoreLedger=()=>{reservation.consistent=true;reservation.invalid_rows=0};
 window.fixtureFailDashboard=()=>{maps.scansafe_admin_dashboard_snapshot=null};

 const n=maps.get_scansafe_notification_center;
 n.items.push({notification_id:100,title:'Fixture urgent alert',message:'Fixture acknowledgment only',category:'emergency',notification_level:'urgent',created_at:'2026-12-05T01:00:00Z',is_read:false,requires_ack:true,acknowledged_at:null});
 n.unread_count=2;n.total_count=2;n.pending_ack_count=1;
 maps.get_my_scansafe_stay={group_id:1,operation_name:'Fixture operation',stay_status:'checked_in',arrival_time:'2026-12-05T02:00:00Z',stay_duration_seconds:5400,space_name:'Hallway A1',shelter_name:'Fixture Shelter',previous_stay:{history_id:1,operation_id:2,arrival_time:'2026-12-01T00:00:00Z',departure_time:'2026-12-01T02:00:00Z',stay_duration_seconds:7200,space_name:'Hallway A2',shelter_name:'Fixture Shelter',release_reason:'Fixture departure',status:'completed'}};
 window.fixtureNoticeReads=0;window.fixtureNoticeAcks=0;

 const staff='00000000-0000-4000-8000-000000000005';
 const supportContact={user_id:staff,full_name:'Fixture Shelter Staff'};
 maps.get_scansafe_support_contact={viewer_id:uid,can_manage:false,contact:supportContact,designated:null,last_duty_id:null,personnel:[]};
 maps.get_my_admin_thread=[{message_id:1,sender_id:staff,receiver_id:uid,sender_name:'Fixture Shelter Staff',message_text:'Fixture welcome',sent_at:'2026-12-05T08:00:00Z'},{message_id:2,sender_id:uid,receiver_id:staff,message_text:'Fixture received',sent_at:'2026-12-05T08:05:00Z',read_at:'2026-12-05T08:07:00Z'}];
 window.fixtureChatSends=0;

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
  if(rpc&&rpc[1]==='send_scansafe_support_message'){const args=JSON.parse(init?.body||'{}');if(args.p_receiver!==staff||!args.p_token||!args.p_message)return new Response(JSON.stringify({message:'Invalid fixture send'}),{status:400});window.fixtureChatSends++;const message={message_id:3,sender_id:uid,receiver_id:staff,message_text:args.p_message,sent_at:'2026-12-06T08:00:00Z'};maps.get_my_admin_thread.push(message);return new Response(JSON.stringify({owner_id:uid,receiver_id:staff,message_id:3,sent_at:message.sent_at}),{status:200,headers:{'Content-Type':'application/json'}})}

  if(rpc&&rpc[1]==='mark_scansafe_center_notification_read'){const args=JSON.parse(init?.body||'{}'),n=maps.get_scansafe_notification_center,row=n.items.find(i=>i.notification_id===args.p_notification_id);if(!row)return new Response(null,{status:403});if(!row.is_read){row.is_read=true;n.unread_count--;window.fixtureNoticeReads++}return new Response(null,{status:204})}
  if(rpc&&rpc[1]==='acknowledge_scansafe_announcement'){const args=JSON.parse(init?.body||'{}'),n=maps.get_scansafe_notification_center,row=n.items.find(i=>i.notification_id===args.p_notification_id&&i.requires_ack);if(!row)return new Response(null,{status:403});row.acknowledged_at='2026-12-05T03:00:00Z';n.pending_ack_count=0;window.fixtureNoticeAcks++;return Response.json({owner_id:uid,notification_id:row.notification_id,acknowledged_at:row.acknowledged_at})}

  if(rpc){if(rpc[1]==="mark_scansafe_center_notification_read"){const n=maps.get_scansafe_notification_center;n.items[0].is_read=true;n.unread_count=0;return new Response(null,{status:204})}if(rpc[1]==="update_scansafe_need_request"){const args=JSON.parse(init?.body||"{}");const row=maps.get_scansafe_need_requests.requests[0];if(args.p_request_id!==77||args.p_expected_version!==row.version)return new Response(JSON.stringify({code:"40001",message:"Fixture version mismatch"}),{status:409});row.status=args.p_status;row.response=args.p_response;row.version++;return new Response(JSON.stringify(row),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="scan_and_assign_evacuee")window.fixtureScanCalls++;if(!Object.hasOwn(maps,rpc[1]))return new Response(JSON.stringify({code:'PGRST202',message:'Fixture endpoint not implemented'}),{status:404});return new Response(JSON.stringify(maps[rpc[1]]),{status:200,headers:{'Content-Type':'application/json'}})}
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
 if(pathname==='/')res.end(fs.readFileSync(f,'utf8').replace('<head>','<head><script>('+bootstrap.toString()+')()</script>'));else fs.createReadStream(f).pipe(res);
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
 const run=async(name,action,predicate)=>{await evaluate(action);let ok=false;for(let i=0;i<35;i++){await sleep(150);ok=await evaluate(predicate);if(ok)break}console.log((ok?'PASS':'FAIL')+' '+name);if(!ok){console.log(await evaluate('document.body.innerText.slice(-2200)'));throw Error('Stop after first failing dependent check')}passed++};
 await send('Emulation.setDeviceMetricsOverride',{width:1440,height:900,deviceScaleFactor:1,mobile:false});await sleep(400);
 await check('admin','/app/accommodation','Capacity overview');
 await run('admin floor map uses confirmed ledger only','void 0','document.querySelector(".admin-accommodation [data-space=A1]")?.getAttribute("data-live-tone")==="Available"&&document.querySelector(".admin-accommodation [data-space=A2]")?.getAttribute("data-live-tone")==="Unverified"');
 await run('admin unknown zone shows no fabricated capacity','document.querySelector(".admin-accommodation [data-space=A2]").click()','document.querySelector(".admin-accommodation .map-info-column")?.innerText.includes("No capacity is assumed")');
 await run('admin map viewer opens','document.querySelector(".admin-accommodation .ev-room-explore").click()','!!document.querySelector("dialog[open].map-explore-dialog")');
 await run('admin map zoom works','document.querySelector("dialog [aria-label=\\"Zoom in\\"]").click()','document.querySelector("dialog .map-viewer-tools")?.textContent.includes("150%")');
 await run('admin map viewer closes','document.querySelector("dialog .map-done").click()','!document.querySelector("dialog[open].map-explore-dialog")');
 const refresh='document.querySelector(".admin-accommodation .map-toolbar-actions button").click()';
 await run('inconsistent ledger disables confirmed map values','window.fixtureBreakLedger();'+refresh,'document.querySelector(".admin-accommodation [data-space=A1]")?.getAttribute("data-live-tone")==="Unverified"&&document.querySelector(".admin-accommodation .map-data-error")?.textContent.includes("reconciliation")');
 await run('confirmed ledger restores space values','window.fixtureRestoreLedger();'+refresh,'document.querySelector(".admin-accommodation [data-space=A1]")?.getAttribute("data-live-tone")==="Available"');
 await check('admin','/app/needs','Request queue');
 await run('needs layout preserves priority filters and request queue','void 0','!!document.querySelector(".admin-needs .needs-filters")&&document.querySelector(".admin-needs .admin-module-banner")?.textContent.includes("staff-reviewed priority")&&!!document.querySelector(".admin-needs select[aria-label=Priority]")');
 await check('admin','/app/operations','Fixture evacuation');
 await run('operations has blank manual fallback and clear no-write warning','void 0','document.querySelector(".ss-manual-contingency")?.innerText.includes("does not update attendance")&&document.querySelector(".ss-manual-contingency a").getAttribute("href").endsWith("manual-contingency.html")');
 await run('blank packet accessible and contains no personal data or entry controls','window.fixturePacket=null;fetch(document.querySelector(".ss-manual-contingency a").href).then(r=>r.text()).then(t=>{const doc=new DOMParser().parseFromString(t,"text/html");window.fixturePacket={title:doc.title,forms:doc.querySelectorAll("form,input,textarea").length,sheets:doc.querySelectorAll(".sheet").length,containsFixture:t.includes("Fixture Evacuee")}})','window.fixturePacket?.title==="ScanSafe manual contingency packet"&&window.fixturePacket.forms===0&&window.fixturePacket.sheets===2&&!window.fixturePacket.containsFixture');

 await run('operation banner reports active operation','void 0','document.querySelector(".admin-operations .admin-module-banner")?.textContent.includes("Active")');
 await run('closure preview is still locked','Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Review end evacuation")).click()','document.querySelector(".admin-operations").innerText.includes("Closure review")&&Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Confirm end evacuation"))?.disabled===true');
 await run('cancel closure review preserves active operation','Array.from(document.querySelectorAll("button")).find(b=>b.textContent==="Cancel review").click()','!document.querySelector(".admin-operations").innerText.includes("Closure review")&&document.querySelector(".operation-current")?.textContent.includes("Fixture evacuation")');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});await sleep(400);
 await run('operation mobile fits viewport','void 0','document.documentElement.scrollWidth<=window.innerWidth+1');
 await check('admin','/app/needs','Request queue');
 await run('needs mobile fits viewport','void 0','document.documentElement.scrollWidth<=window.innerWidth+1');
 await check('admin','/app/accommodation','Capacity overview');
 await run('admin map mobile fits viewport','void 0','document.documentElement.scrollWidth<=window.innerWidth+1&&document.querySelector(".admin-accommodation .ev-room-explore")?.getBoundingClientRect().width>0');
 console.log('Admin operations browser checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;

 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});


















