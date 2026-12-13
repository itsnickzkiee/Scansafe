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
  if(rpc){if(rpc[1]==="mark_scansafe_center_notification_read"){const n=maps.get_scansafe_notification_center;n.items[0].is_read=true;n.unread_count=0;return new Response(null,{status:204})}if(rpc[1]==="update_scansafe_need_request"){const args=JSON.parse(init?.body||"{}");const row=maps.get_scansafe_need_requests.requests[0];if(args.p_request_id!==77||args.p_expected_version!==row.version)return new Response(JSON.stringify({code:"40001",message:"Fixture version mismatch"}),{status:409});row.status=args.p_status;row.response=args.p_response;row.version++;return new Response(JSON.stringify(row),{status:200,headers:{"Content-Type":"application/json"}})}if(rpc[1]==="scan_and_assign_evacuee")window.fixtureScanCalls++;if(!Object.hasOwn(maps,rpc[1]))return new Response(JSON.stringify({code:'PGRST202',message:'Fixture endpoint not implemented'}),{status:404});return new Response(JSON.stringify(maps[rpc[1]]),{status:200,headers:{'Content-Type':'application/json'}})}
  if(url.pathname==='/auth/v1/user')return new Response(JSON.stringify(user),{status:200,headers:{'Content-Type':'application/json'}});
  const table=url.pathname.match(/\/rest\/v1\/([^/]+)$/);
  if(table){const rows={profiles:[{id:uid,full_name:'Fixture '+role,role}],evacuees:[ev],accommodation_spaces:[space],shelters:[{shelter_id:1,shelter_name:'Fixture Shelter',status:'active'}],accommodation_assignments:[],need_requests:[],scan_logs:[],barcodes:[]}[table[1]]||[];return new Response(method==='HEAD'?null:JSON.stringify(rows),{status:200,headers:{'Content-Type':'application/json','Content-Range':rows.length?'0-'+(rows.length-1)+'/'+rows.length:'*/0'}})}
  return new Response('{}',{status:403});
 };
 const stamp='2026-12-05T00:00:00Z',pid1='00000000-0000-4000-8000-000000000011',pid2='00000000-0000-4000-8000-000000000012';
 let seq=1,lookups=0,writes=0,mode='whole',offline=false;
 let packet={valid:true,viewer_id:uid,mode:'members',message:'Synthetic verified household',evacuee_id:1,group_id:1,full_name:'Fixture Representative',group_size:2,operation_id:3,review_token:'1'.padStart(32,'0'),members:[{person_id:pid1,full_name:'Fixture Representative',relationship:'Representative',arrived_at:null,departed_at:null},{person_id:pid2,full_name:'Fixture Member',relationship:'Child',arrived_at:null,departed_at:null}],reserved_capacity:0,space_name:null};
 const bump=()=>packet.review_token=String(++seq).padStart(32,'0');
 window.fixtureState=()=>({lookups,writes,packet:JSON.parse(JSON.stringify(packet))});
 window.fixtureNetwork=v=>{offline=!v;Object.defineProperty(navigator,'onLine',{configurable:true,get:()=>!offline});window.dispatchEvent(new Event(v?'online':'offline'))};
 window.fixtureNoSpace=()=>{mode='no_space';packet.reserved_capacity=0;packet.space_name=null;packet.members.forEach(m=>{m.arrived_at=null;m.departed_at=null});bump()};
 const json=(obj,status=200)=>new Response(JSON.stringify(obj),{status,headers:{'Content-Type':'application/json'}});
 const oldFetch=window.fetch;
 window.fetch=async(input,init)=>{
 const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href),name=url.pathname.match(/\/rest\/v1\/rpc\/([^/]+)/)?.[1];
 if(name==='get_scansafe_reservation_snapshot'){if(offline)return json({code:'offline'},503);const reserved=packet.reserved_capacity;return json({viewer_id:uid,operation_id:3,active_operation_count:1,split_writes_enabled:false,recorded_capacity:10,stored_reserved:reserved,whole_reserved:reserved,split_reserved:0,reserved_slots:reserved,households:reserved?1:0,whole_households:reserved?1:0,split_households:0,mismatched_spaces:0,invalid_rows:0,conflicting_groups:0,consistent:true,spaces:[{...space,space_type:'hallway',current_occupancy:reserved,whole_slots:reserved,split_slots:0,reserved_slots:reserved,mismatch:false}]})}

 if(name==='lookup_scansafe_household_attendance'){lookups++;if(offline)return json({code:'offline'},503);return json(packet)}
 if(name==='gbeaa_recommend_space')return json({algorithm:'GBEAA',group_id:1,group_size:2,recommended:mode==='whole',requires_accessibility:false,reason:mode==='whole'?'Fixture eligible space':'Fixture no whole space',space_id:1,space_code:'A1',space_name:'Hallway A1',available_before:10,candidate_count:mode==='whole'?1:0});
 if(name==='record_scansafe_household_attendance'){
 const a=JSON.parse(init?.body||'{}');writes++;
 if(offline||mode!=='whole'||a.p_review_token!==packet.review_token||a.p_person_ids?.length!==1)return json({code:'40001',message:'Fixture rejected'},409);
 const m=packet.members.find(m=>m.person_id===a.p_person_ids[0]);if(!m)return json({code:'22023',message:'Unknown fixture member'},400);
 if(a.p_action==='arrival'&&!m.arrived_at)m.arrived_at=stamp;
 else if(a.p_action==='departure'&&m.arrived_at&&!m.departed_at&&a.p_reason)m.departed_at='2026-12-05T01:00:00Z';
 else if(a.p_action==='reentry'&&m.departed_at){m.arrived_at='2026-12-05T02:00:00Z';m.departed_at=null}
 else return json({code:'22023',message:'Fixture ineligible'},400);
 packet.reserved_capacity=2;packet.space_name='Hallway A1';bump();return json({...packet,confirmed:true,recorded_count:1,action:a.p_action});
 }
 return oldFetch(input,init);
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
 const run=async(name,action,predicate)=>{await evaluate(action);let ok=false;for(let i=0;i<35;i++){await sleep(150);ok=await evaluate(predicate);if(ok)break}console.log((ok?'PASS':'FAIL')+' '+name);if(!ok){console.log(JSON.stringify(await evaluate('({state:fixtureState(),text:document.body.innerText.slice(-3500),error:document.documentElement.dataset.auditError})')));throw Error('Stop after first failing dependent check')}ok?passed++:failed++};
 const click=t=>'Array.from(document.querySelectorAll("button")).find(b=>b.textContent.trim()==='+JSON.stringify(t)+')?.click()';
 const input=(selector,value)=>'(()=>{const i=document.querySelector('+JSON.stringify(selector)+');if(!i)return;const p=i instanceof HTMLTextAreaElement?HTMLTextAreaElement.prototype:HTMLInputElement.prototype;Object.getOwnPropertyDescriptor(p,"value").set.call(i,'+JSON.stringify(value)+');i.dispatchEvent(new Event("input",{bubbles:true}))})()';
 const member='document.querySelectorAll(".household-arrival-option input")[0]?.click()';
 await check('admin','/app/scanner','Pending barcode review');
 await run('active operation context confirmed before offline capture','void 0','document.body.innerText.includes("Operation #3 confirmed for this session.")');
 await run('offline capture does not call lookup or write','window.fixtureNetwork(false);'+input('input[placeholder="Enter or scan existing barcode"]','FIXTURE-001')+';setTimeout(()=>{'+click('Capture unverified barcode')+'},200)','document.body.innerText.includes("1/20 awaiting review")&&fixtureState().lookups===0&&fixtureState().writes===0');
 await run('duplicate capture does not duplicate queue',input('input[placeholder="Enter or scan existing barcode"]','FIXTURE-001')+';setTimeout(()=>{'+click('Capture unverified barcode')+'},150)','document.body.innerText.includes("Already awaiting verification")&&document.body.innerText.includes("1/20 awaiting review")&&fixtureState().lookups===0');
 await run('reconnection does not auto-replay','window.fixtureNetwork(true)','document.body.innerText.includes("Network detected")&&fixtureState().lookups===0&&fixtureState().writes===0');
 await run('online verification only; no member auto-selected',click('Verify online'),'document.body.innerText.includes("Fixture eligible space")&&document.body.innerText.includes("0/20 awaiting review")&&fixtureState().lookups===1&&fixtureState().writes===0&&document.querySelectorAll(".household-arrival-option input:checked").length===0&&Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Confirm arrival — 0"))?.disabled===true');
 await run('partial arrival reserves household but records only one member',member+';setTimeout(()=>{'+click('Confirm arrival — 1 person(s)')+'},150)','fixtureState().writes===1&&fixtureState().packet.members[0].arrived_at!==null&&fixtureState().packet.members[1].arrived_at===null&&document.body.innerText.includes("1 member arrival(s) recorded.")');
 await run('departure requires reason',click('Check out')+';setTimeout(()=>{'+member+'},150)','Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Confirm departure — 1"))?.disabled===true');
 await run('departure recorded, reservation retained',input('textarea','Fixture departure')+';setTimeout(()=>{'+click('Confirm departure — 1 person(s)')+'},150)','fixtureState().writes===2&&fixtureState().packet.reserved_capacity===2&&document.body.innerText.includes("1 member departure(s) recorded.")');
 await run('re-entry records selected returning member',click('Re-entry')+';setTimeout(()=>{'+member+';setTimeout(()=>{'+click('Confirm reentry — 1 person(s)')+'},150)},150)','fixtureState().writes===3&&fixtureState().packet.members[0].departed_at===null&&document.body.innerText.includes("1 member reentry(s) recorded.")');
 await run('connection loss invalidates previous verification','window.fixtureNetwork(false)','document.querySelectorAll(".household-arrival-option").length===0&&fixtureState().writes===3');
 await run('no suitable whole space blocks confirmation','window.fixtureNetwork(true);window.fixtureNoSpace();'+input('input[placeholder="Enter or scan existing barcode"]','FIXTURE-001')+';setTimeout(()=>{'+click('Look up household')+'},200)','document.body.innerText.includes("No suitable whole-household space")&&fixtureState().writes===3');
 await run('even selected member cannot bypass no-space gate',member,'Array.from(document.querySelectorAll("button")).find(b=>b.textContent.includes("Confirm arrival — 1"))?.disabled===true&&fixtureState().writes===3');

 console.log('Browser fixture checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;
 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});




















