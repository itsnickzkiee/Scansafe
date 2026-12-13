const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),http=require('node:http'),{spawn}=require('node:child_process');
const root=process.cwd(),pwa=process.argv.includes('--pwa'),dist=path.join(root,pwa?'dist':'dist-mobile-scanner');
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
 const maps={get_scansafe_registration_details:{evacuee:ev,group:{group_size:2},needs:[],valid_id:null,profile_photo:null},get_scansafe_registration_review_history:[],get_my_profile:{id:uid,role,full_name:'Fixture '+role},scansafe_admin_dashboard_snapshot:{stats:{pending_registrations:0,approved_evacuees:1,total_evacuees:1,total_capacity:10,current_occupancy:2,available_spaces:1,occupancy_percent:20},evacuees:[ev],spaces:[space],activity:[{event_type:"registration_submitted",title:"Registration submitted",description:"Fixture activity",created_at:"2026-12-05T00:00:00Z"}],warnings:[]},get_scansafe_notification_center:{owner_id:uid,items:[{notification_id:99,title:"Fixture bulletin",message:"Fixture announcement text",category:"announcement",notification_level:"info",created_at:"2026-12-05T00:00:00Z",is_read:false}],unread_count:1,total_count:1},get_scansafe_operations:{owner_id:uid,mode:'admin',summary,current_operation:null,history:[],readmission_groups:[]},get_scansafe_need_requests:{owner_id:uid,mode:role==='evacuee'?'evacuee':'staff',eligible:false,requests:role==='evacuee'?[]:[{request_id:77,owner_id:"fixture-evacuee",version:2,status:"pending",priority:"urgent",full_name:"Fixture Requester",group_size:2,assignment_id:1,space_code:"A1",space_name:"Hallway A1",current_assignment:{assignment_id:1,space_code:"A1",space_name:"Hallway A1"},items:[{item_name:"Water",category:"water",quantity:2,unit:"bottles"}],notes:"Fixture request",response:"Existing reply",created_at:"2026-12-05T00:00:00Z",events:[]}],stats:{}},get_staff_message_contacts_v4:[{user_id:"fixture-evacuee",full_name:"Fixture Contact",unread_count:0}],get_staff_thread:[],get_scansafe_conversation_state:{cleared_at:null},staff_send_scansafe_message_v2:{receiver_id:"fixture-evacuee",message_id:44,sent_at:"2026-12-05T00:00:00Z"},get_recent_scan_history:[],scan_and_assign_evacuee:{valid:true,scan_state:"checked_in",full_name:"Fixture Evacuee",group_size:2,space_code:"A1"},get_scansafe_report_summary:{total_evacuees:1,approved_evacuees:1,pending_evacuees:0,active_shelters:1,total_capacity:10,current_occupancy:2,demographics:{},shelters:[{shelter_id:1,shelter_name:'Fixture Shelter',capacity:10,occupied:2}],verification_trend:[]},get_scansafe_evacuee_report_rows:[ev],get_scansafe_stay_history:[],get_scansafe_admin_audit:[],get_recent_report_exports:[],get_my_scansafe_account:account,get_my_scansafe_media:{owner_id:uid,evacuee_id:1,profile_photo:null,valid_id:null},get_scansafe_staff_group_stay:{group_id:1,stay_status:"assigned",display_status:"accommodated",arrival_time:"2026-12-05T00:00:00Z",space_name:"Hallway A1",shelter_name:"Fixture Shelter",previous_stay:{space_name:"Hallway A2",departure_time:"2026-12-01T00:00:00Z",release_reason:"Fixture departure"}},get_my_scansafe_stay:{group_id:1,stay_status:'checked_in'},get_scansafe_map_availability:[space],get_scansafe_active_map_occupants:[{assignment_id:1,space_id:1,group_id:1,full_name:"Fixture Occupant",group_size:2,map_status:"checked_in"}],get_my_admin_thread:[],get_my_scansafe_message_contact:{user_id:'fixture-staff',full_name:'Fixture Staff'}};
 window.fixtureSetMapOccupancy=(n)=>{space.current_occupancy=n};
 window.fixtureScanCalls=0; window.fixtureAttendanceCalls=0; window.fixtureAllocationCalls=0;
 const household={valid:true,viewer_id:uid,mode:"members",message:"Verified fixture household",evacuee_id:1,group_id:1,full_name:"Synthetic Representative",group_size:5,operation_id:1,review_token:"0123456789abcdef0123456789abcdef",members:Array.from({length:5},(_,i)=>({person_id:"00000000-0000-4000-8000-00000000000"+(i+2),full_name:"Fixture Member "+(i+1),relationship:i===0?"Representative":"Member",arrived_at:null})),reserved_capacity:0,space_name:null};
 maps.lookup_scansafe_household_attendance=household;
 maps.gbeaa_recommend_space={algorithm:"GBEAA",group_id:1,group_size:5,recommended:true,reason:"Suitable",requires_accessibility:false,space_id:1,space_name:"Hallway A1",space_code:"A1",available_before:10,accessible:true};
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
  if(rpc){if(rpc[1]==="scansafe_mobile_scanner"){const a=JSON.parse(init?.body||"{}");const row={id:"fixture-capture",barcode:"FIXTURE-001",name:"Synthetic Representative",valid:true,captured_at:"2026-12-08T12:00:00Z"};let d={status:"disconnected"};if(a.p_action==="create"){window.fixturePair=true;d={status:"waiting",session_id:"fixture-session",code:"1ABC2DEF3456",pair_expires:"2026-12-08T12:05:00Z"}}else if(a.p_action==="current"&&window.fixturePair)d={status:"connected",session_id:"fixture-session"};else if(a.p_action==="desktop"&&window.fixturePair)d={status:window.fixtureConnected?"connected":"waiting",rows:window.fixtureConnected?[row]:[]};else if(a.p_action==="pair"&&a.p_code==="1ABC2DEF3456")d={status:"connected",session_id:"fixture-session",token:"fixture-token"};else if(a.p_action==="capture"){window.fixtureCapture=true;d={status:"captured",...row}}else if(a.p_action==="mobile")d={status:"connected",rows:window.fixtureCapture?[{id:row.id,name:row.name,valid:row.valid,captured_at:row.captured_at}]:[]};else if(a.p_action==="disconnect")window.fixturePair=false;return new Response(JSON.stringify(d),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="stage_preview_scansafe_sms_broadcast"){const args=JSON.parse(init?.body||"{}");window.fixturePreviewCalls=(window.fixturePreviewCalls||0)+1;return new Response(JSON.stringify({owner_id:uid,scope:args.p_scope,eligible_numbers:args.p_scope==="approved"?1:3,limit:200}),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="stage_publish_scansafe_sms_broadcast"){window.fixturePublishCalls=(window.fixturePublishCalls||0)+1;return new Response('{}',{status:403})}if(rpc[1]==="staff_send_scansafe_message_v2"){const args=JSON.parse(init?.body||"{}");if(args.p_receiver!=="fixture-evacuee")return new Response(JSON.stringify({message:"wrong recipient"}),{status:400});maps.get_staff_thread.push({message_id:44,sender_id:uid,receiver_id:args.p_receiver,message_text:args.p_message,sent_at:"2026-12-05T00:00:00Z"});return new Response(JSON.stringify(maps.staff_send_scansafe_message_v2),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="update_scansafe_need_request"){const args=JSON.parse(init?.body||"{}");const row=maps.get_scansafe_need_requests.requests[0];if(args.p_request_id!==77||args.p_expected_version!==row.version)return new Response(JSON.stringify({code:"40001",message:"Fixture version mismatch"}),{status:409});row.status=args.p_status;row.response=args.p_response;row.version++;return new Response(JSON.stringify(row),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="gbeaa_recommend_space")window.fixtureAllocationCalls++;
 if(rpc[1]==="record_scansafe_household_attendance"){const args=JSON.parse(init?.body||"{}");const ids=args.p_person_ids;if(args.p_review_token!==household.review_token||args.p_action!=="arrival"||!ids.length||ids.some(id=>!household.members.some(m=>m.person_id===id&&!m.arrived_at)))return new Response(JSON.stringify({code:"40001",message:"Stale or duplicate"}),{status:409});window.fixtureAttendanceCalls++;household.reserved_capacity=5;household.space_name="Hallway A1";for(const m of household.members)if(ids.includes(m.person_id))m.arrived_at="2026-12-08T12:00:00Z";return new Response(JSON.stringify({...household,confirmed:true,action:"arrival",recorded_count:ids.length}),{status:200,headers:{"Content-Type":"application/json"}})}
 if(rpc[1]==="scan_and_assign_evacuee")window.fixtureScanCalls++;if(!Object.hasOwn(maps,rpc[1]))return new Response(JSON.stringify({code:'PGRST202',message:'Fixture endpoint not implemented'}),{status:404});return new Response(JSON.stringify(maps[rpc[1]]),{status:200,headers:{'Content-Type':'application/json'}})}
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
  await send('Page.navigate',{url:'http://127.0.0.1:'+port+(pwa?'/staff-scanner.html':'/')+'?role='+role+'#'+route});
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
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
 await check('admin','/','Pair to desktop');
 if(pwa){
  const manifest=JSON.parse(fs.readFileSync(path.join(dist,'staff-scanner.webmanifest'),'utf8'));
  if(manifest.start_url!=='./staff-scanner.html'||manifest.display!=='standalone'||!manifest.icons.every(icon=>fs.existsSync(path.join(dist,icon.src))))throw Error('Scanner PWA manifest invalid');
  const installed=await evaluate('document.body.innerText.includes("Install ScanSafe Staff Scanner")&&document.querySelector("link[rel=manifest]").getAttribute("href").includes("staff-scanner.webmanifest")');
  if(!installed)throw Error('Scanner install entry missing');
  console.log('PASS independent scanner manifest and install guidance');passed++;
 }
 const run=async(name,action,predicate)=>{await evaluate(action);let ok=false;for(let i=0;i<35;i++){await sleep(150);ok=await evaluate(predicate);if(ok)break}console.log((ok?'PASS':'FAIL')+' '+name);if(!ok)throw Error(name);passed++};
 await run('enter pairing code','(()=>{const e=document.querySelector("input[maxlength]");Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value").set.call(e,"1ABC2DEF3456");e.dispatchEvent(new Event("input",{bubbles:true}))})()','!Array.from(document.querySelectorAll("button")).find(b=>b.textContent==="Connect scanner").disabled');
 await run('paired camera appears','Array.from(document.querySelectorAll("button")).find(b=>b.textContent==="Connect scanner").click()','!!document.querySelector("#scannerCameraSelect")');
 await run('start simulated camera','Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Start scanning")).click()','document.body.innerText.includes("Fixture camera ready")');
 await run('decoded barcode appears in scan history','void window.fixtureDecode("FIXTURE-001")','document.body.innerText.includes("Synthetic Representative")&&document.body.innerText.includes("Session scan history (1/100)")');
 await run('verified roster and GBEAA recommendation shown','void 0','document.body.innerText.includes("Household attendance selection")&&document.body.innerText.includes("Hallway A1")&&window.fixtureAllocationCalls===1&&window.fixtureAttendanceCalls===0');
 await run('select three physically present members','Array.from(document.querySelectorAll(".ss-phone-member input")).slice(0,3).forEach(b=>b.click())','document.body.innerText.includes("Confirm arrival — 3 person(s)")');
 await run('confirm three and reserve five','document.querySelector(".ss-phone-confirm").click()','document.body.innerText.includes("Check-in successful")&&document.body.innerText.includes("5 reserved slots")&&document.body.innerText.includes("Confirmed present: 3")&&window.fixtureAttendanceCalls===1');
 await run('scan same household again','Array.from(document.querySelectorAll("button")).find(b=>b.textContent==="Scan next household").click()','!!document.querySelector("#scannerCameraSelect")');
 await run('start camera again','Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Start scanning")).click()','document.body.innerText.includes("Fixture camera ready")');
 await run('rescan shows three checked in','void window.fixtureDecode("FIXTURE-001")','document.body.innerText.includes("Confirmed present: 3")&&document.querySelectorAll(".ss-phone-member input:disabled:checked").length===3&&window.fixtureAllocationCalls===1');
 await run('select late arrival','document.querySelectorAll(".ss-phone-member input")[3].click()','document.body.innerText.includes("Confirm arrival — 1 person(s)")');
 await run('late arrival reuses existing reservation','document.querySelector(".ss-phone-confirm").click()','document.body.innerText.includes("Confirmed present: 4")&&document.body.innerText.includes("5 reserved slots")&&window.fixtureAttendanceCalls===2&&window.fixtureAllocationCalls===1');
 console.log('Browser fixture checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;
 }finally{proc.kill();server.close();setTimeout(()=>process.exit(process.exitCode||0),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});



















