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
 const run=async(name,action,predicate)=>{await evaluate(action);let ok=false;for(let i=0;i<35;i++){await sleep(150);ok=await evaluate(predicate);if(ok)break}console.log((ok?'PASS':'FAIL')+' '+name);if(!ok){console.log(await evaluate('document.body.innerText.slice(-2200)'));throw Error('Stop after first failing dependent check')}passed++};
 await send('Emulation.setDeviceMetricsOverride',{width:1440,height:900,deviceScaleFactor:1,mobile:false}); await sleep(400);
 await check('evacuee','/evacuee','Welcome,');
 const click=label=>'Array.from(document.querySelectorAll(".ev-live-sidebar nav button")).find(b=>b.innerText.trim().startsWith('+JSON.stringify(label)+'))?.click()';
 await run('dashboard uses existing account data and ten navigation items','void 0','document.querySelectorAll(".ev-live-sidebar nav button").length===10&&document.querySelector(".ev-live-welcome")?.innerText.includes("Fixture Evacuee")&&document.querySelector(".ev-live-summary")?.innerText.includes("Fixture Shelter")');
 await run('desktop sidebar collapses','document.querySelector(".ev-live-toggle").click()','document.querySelector(".ev-live-toggle").getAttribute("aria-expanded")==="false"&&document.querySelector("#ev-live-sidebar").inert');
 await run('desktop sidebar reopens','document.querySelector(".ev-live-toggle").click()','document.querySelector(".ev-live-toggle").getAttribute("aria-expanded")==="true"&&!document.querySelector("#ev-live-sidebar").inert');
 await run('registration status uses backend code',click('Registration status'),'document.querySelector(".ev-live-page")?.innerText.includes("TEST-01")');
 await run('profile preserves original private media panel',click('My information'),'document.querySelector(".ev-live-page")?.innerText.includes("Private account images")');
 await run('family tab exists and invokes existing module',click('Family members'),'document.querySelector(".ev-live-top-title h2")?.textContent==="Family members"&&document.querySelector(".ev-live-page")?.innerText.trim().length>0');
 await run('barcode uses server-issued value',click('My barcode'),'document.querySelector(".ev-live-page")?.innerText.includes("FIXTURE-001")');
 await run('accommodation displays actual assigned space',click('Accommodation'),'document.querySelector(".ev-live-page")?.innerText.includes("Hallway A1")');
 await run('live map marks exact assigned zone and unverified unmapped data','void 0','document.querySelector(".ev-room-live [data-space=A1]")?.classList.contains("own-space")&&document.querySelector(".ev-room-live [data-space=A1]")?.getAttribute("data-live-tone")==="Available"&&document.querySelector(".ev-room-live [data-space=A2]")?.getAttribute("data-live-tone")==="Unverified"');
 await run('unknown zone has no invented capacity','document.querySelector(".ev-room-live [data-space=A2]").click()','document.querySelector(".ev-room-info .map-unavailable")?.textContent.includes("No capacity is assumed")');
 await run('locate returns to exact own space','Array.from(document.querySelectorAll(".ev-room-tools button")).find(b=>b.innerText.includes("Locate my space")).click()','document.querySelector(".ev-room-live [data-space=A1]")?.getAttribute("aria-pressed")==="true"&&document.querySelector(".ev-room-assigned")?.textContent.includes("Assigned to your household")');
 await run('map toggle hides map only','document.querySelector(".ev-room-toggle input").click()','!document.querySelector(".ev-room-grid")&&document.querySelector(".ev-room-summary").textContent.includes("Hallway A1")');
 await run('map toggle restores plan','document.querySelector(".ev-room-toggle input").click()','!!document.querySelector(".ev-room-grid")');
 await run('desktop expanded viewer opens','document.querySelector(".ev-room-explore").click()','!!document.querySelector("dialog[open].map-explore-dialog")');
 await run('zoom control increases viewer scale','document.querySelector("dialog [aria-label=\\"Zoom in\\"]").click()','document.querySelector("dialog .map-viewer-tools").textContent.includes("150%")');
 await run('viewer center selects own space','Array.from(document.querySelectorAll("dialog button")).find(b=>b.innerText.includes("Center on My Space")).click()','document.querySelector("dialog [data-space=A1]").getAttribute("aria-pressed")==="true"&&document.querySelector("dialog .map-viewer-tools").textContent.includes("200%")');
 await run('viewer closes','document.querySelector("dialog .map-done").click()','!document.querySelector("dialog[open].map-explore-dialog")');
 await run('capacity refresh updates status','window.fixtureSetMapOccupancy(10);document.querySelector(".ev-room-tools button").click()','document.querySelector(".ev-room-live [data-space=A1]")?.getAttribute("data-live-tone")==="Full"&&document.querySelector(".ev-room-info").textContent.includes("100%")');
 const searchMap=(value)=>'(()=>{const el=document.querySelector(".ev-room-search input");Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value").set.call(el,'+JSON.stringify(value)+');el.dispatchEvent(new Event("input",{bubbles:true}))})()';
 await run('space search no match',searchMap('missing room'),'document.querySelector(".ev-room-live").innerText.includes("No matching spaces.")');
 await run('space search restored',searchMap('A1'),'document.querySelector(".ev-room-live table")?.innerText.includes("Hallway A1")');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true}); await sleep(400);
 await run('mobile accommodation fits viewport','void 0','document.documentElement.scrollWidth<=window.innerWidth+1&&document.querySelector(".ev-room-explore").getBoundingClientRect().width>0');
 await run('mobile explore viewer works','document.querySelector(".ev-room-explore").click()','!!document.querySelector("dialog[open].map-explore-dialog")');
 await run('mobile viewer closes','document.querySelector("dialog .map-done").click()','!document.querySelector("dialog[open].map-explore-dialog")');
 await send('Emulation.setDeviceMetricsOverride',{width:1440,height:900,deviceScaleFactor:1,mobile:false}); await sleep(400);

 await run('needs retains existing eligibility',click('Needs & requests'),'document.querySelector(".ev-live-page")?.innerText.includes("Request assistance")');
 await run('profile summary and registration reference retained',click('My information'),'document.querySelector(".ev-refine-profile .ev-refine-banner")?.innerText.includes("Fixture Evacuee")&&document.querySelector(".ev-refine-details")?.innerText.includes("TEST-01")&&document.querySelector(".ev-refine-profile-grid")?.innerText.includes("Private account images")');
 await run('profile links to household contact controls','document.querySelector(".ev-refine-actions button").click()','document.querySelector(".ev-refine-family-summary")?.innerText.includes("Registered household size")&&document.querySelector(".ev-refine-family-summary")?.innerText.includes("Not actual attendance")');
 await run('household retains original roster panel','void 0','document.querySelector(".ev-refine-family")?.innerText.includes("Household members & contact information")');
 await run('assistance status filter available',click('Needs & requests'),'document.querySelector(".ev-refine-need-summary")?.innerText.includes("Open requests")&&document.querySelector(".ev-need-filter select")?.options.length===8');
 await run('ineligible account cannot submit assistance','void 0','!document.querySelector(".ev-refine-needs-grid form")&&document.querySelector(".ev-refine-needs-grid")?.innerText.includes("active assignment")');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true}); await sleep(400);
 await run('assistance mobile layout fits','void 0','document.documentElement.scrollWidth<=window.innerWidth+1');
 await send('Emulation.setDeviceMetricsOverride',{width:1440,height:900,deviceScaleFactor:1,mobile:false}); await sleep(400);

 await run('chat shows old history, authorized contact and read receipts',click('Messages'),'document.querySelector(".ev-chat-contact")?.textContent.includes("Fixture Shelter Staff")&&document.querySelector(".ev-chat-thread")?.textContent.includes("Fixture received")&&document.querySelector(".ev-chat-thread")?.textContent.includes("Read")');
 const field=(selector,value)=>'(()=>{const el=document.querySelector('+JSON.stringify(selector)+');Object.getOwnPropertyDescriptor(el instanceof HTMLTextAreaElement?HTMLTextAreaElement.prototype:HTMLInputElement.prototype,"value").set.call(el,'+JSON.stringify(value)+');el.dispatchEvent(new Event("input",{bubbles:true}))})()';
 await run('composer grows to three lines',field('.ev-chat-composer textarea','Line one\nLine two\nLine three'),'document.querySelector(".ev-chat-composer textarea").getBoundingClientRect().height>=80');
 await run('composer caps at three lines and scrolls',field('.ev-chat-composer textarea','1\n2\n3\n4\n5\n6'),'(()=>{const el=document.querySelector(".ev-chat-composer textarea");return el.getBoundingClientRect().height<=90&&el.scrollHeight>el.clientHeight&&getComputedStyle(el).overflowY==="auto"})()');
 await run('composer shrinks after clearing',field('.ev-chat-composer textarea',''),'document.querySelector(".ev-chat-composer textarea").getBoundingClientRect().height<=50');

 await run('search filters only loaded own messages',field('.ev-chat-search input','Fixture welcome'),'document.querySelector(".ev-chat-thread").textContent.includes("Fixture welcome")&&!document.querySelector(".ev-chat-thread").textContent.includes("Fixture received")');
 await run('clear search restores history','document.querySelector(".ev-chat-search button").click()','document.querySelector(".ev-chat-thread").textContent.includes("Fixture received")');
 await run('composer sends through authorized fixture RPC',field('.ev-chat-composer textarea','Fixture outbound')+';setTimeout(()=>document.querySelector(".ev-chat-send").click(),300)','window.fixtureChatSends===1&&document.querySelector(".ev-chat-thread").textContent.includes("Fixture outbound")&&document.querySelector(".ev-chat-composer textarea").value===""');
 await run('desktop send icon remains square and bulletin is real fixture data','void 0','(()=>{const b=document.querySelector(".ev-chat-send").getBoundingClientRect();return Math.abs(b.width-b.height)<2&&b.width>=44&&document.querySelector(".ev-chat-bulletin").textContent.includes("Fixture shelter update")})()');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true}); await sleep(400);
 await run('mobile chat fits without horizontal overflow','void 0','document.documentElement.scrollWidth<=window.innerWidth+1&&document.querySelector(".ev-chat-send").getBoundingClientRect().width>=44');
 await run('mobile recent conversations opens','document.querySelector(".ev-chat-mobile button:first-child").click()','getComputedStyle(document.querySelector(".ev-chat-contacts")).display!=="none"');
 await run('mobile contact returns to chat','document.querySelector(".ev-chat-contact").click()','getComputedStyle(document.querySelector(".ev-chat-conversation")).display!=="none"');
 await run('mobile bulletin opens','document.querySelector(".ev-chat-mobile button:last-child").click()','getComputedStyle(document.querySelector(".ev-chat-bulletin")).display!=="none"&&document.querySelector(".ev-chat-bulletin").textContent.includes("Fixture shelter update")');
 await run('bulletin navigates to actual notification center','document.querySelector(".ev-chat-notice-link").click()','document.querySelector(".ev-live-top-title h2")?.textContent==="Notifications"');
 await send('Emulation.setDeviceMetricsOverride',{width:1440,height:900,deviceScaleFactor:1,mobile:false}); await sleep(400);

 await run('notification inbox uses shared live state',click('Notifications'),'document.querySelector(".ev-live-page")?.innerText.includes("Fixture shelter update")');
 await run('history module remains accessible',click('Shelter history'),'document.querySelector(".ev-live-page")?.innerText.includes("Latest shelter stay")');
 await run('reopen notification center',click('Notifications'),'!!document.querySelector(".ev-notice-bulk button")');
 await run('bulk read only loaded notices; does not acknowledge urgent alert','document.querySelector(".ev-notice-bulk button").click()','window.fixtureNoticeReads===2&&window.fixtureNoticeAcks===0&&document.querySelector(".ev-notice-bulk button")?.disabled&&document.querySelector(".ev-notice-live .ev-refine-need-summary").textContent.includes("Needs acknowledgment1")');
 await run('urgent alert details show separate acknowledgment','Array.from(document.querySelectorAll(".notice-row")).find(b=>b.innerText.includes("Fixture urgent alert")).click()','document.querySelector(".notice-detail")?.textContent.includes("Acknowledgment required")&&window.fixtureNoticeAcks===0');
 await run('explicit acknowledgment uses separate RPC','document.querySelector(".notice-detail .primary").click()','window.fixtureNoticeAcks===1&&document.querySelector(".notice-detail")?.textContent.includes("Acknowledged")');
 await run('history displays current and previous verified fixture records',click('Shelter history'),'document.querySelectorAll(".ev-history-timeline article").length===2&&document.querySelector(".ev-history-timeline").textContent.includes("Hallway A2")&&document.querySelector(".ev-history-timeline").textContent.includes("1 hr 30 min")');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true}); await sleep(400);
 for(const page of ['Dashboard','Registration status','My information','Family members','My barcode','Accommodation','Needs & requests','Messages','Notifications','Shelter history']){
   await run('mobile 390px: '+page,'document.querySelector(".ev-live-toggle").click();setTimeout(()=>{'+click(page)+'},150)','document.querySelector(".ev-live-toggle")?.getAttribute("aria-expanded")==="false"&&document.querySelector(".ev-live-page")?.innerText.trim().length>0&&document.documentElement.scrollWidth<=window.innerWidth+1');
 }
 await send('Emulation.setDeviceMetricsOverride',{width:1440,height:900,deviceScaleFactor:1,mobile:false}); await sleep(400);

 await run('back to dashboard',click('Dashboard'),'!!document.querySelector(".ev-live-welcome")');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true}); await sleep(400);
 await run('mobile sidebar defaults closed and content fits','void 0','document.querySelector(".ev-live-toggle")?.getAttribute("aria-expanded")==="false"&&document.documentElement.scrollWidth<=window.innerWidth+1');
 await run('mobile navigation opens with workspace inert','document.querySelector(".ev-live-toggle").click()','document.querySelector(".ev-live-workspace").inert&&document.querySelector(".ev-live-toggle").getAttribute("aria-expanded")==="true"');
 await run('mobile navigation selection closes and displays profile',click('My information'),'!document.querySelector(".ev-live-workspace").inert&&document.querySelector(".ev-live-top-title h2")?.textContent==="My information"&&document.documentElement.scrollWidth<=window.innerWidth+1');
 await check('guest','/register','Evacuee registration');
 await run('guest registration retains original wizard and scoped styling','void 0','!!document.querySelector(".signup-wizard.ev-live-registration .registration-steps")&&document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Personal information")');
 console.log('Evacuee redesign browser checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;

 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});


















