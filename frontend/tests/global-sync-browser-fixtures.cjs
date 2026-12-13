const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),http=require('node:http'),{spawn}=require('node:child_process');
const root=process.cwd(),dist=path.join(os.tmpdir(),'scansafe-global-sync-fixture-dist');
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
 const original=window.fetch.bind(window);window.confirm=()=>{throw Error('Native confirm used')};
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
 maps.get_scansafe_chat_assignment_status={viewer_id:uid,evacuee_user_id:uid,enabled:true,reason:null};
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

 const initial={add:[],remove:[],size:2,revision:1,people:[{person_id:'00000000-0000-4000-8000-000000000011',full_name:'Fixture Representative',relationship:'Representative'},{person_id:'00000000-0000-4000-8000-000000000012',full_name:'Fixture Sibling',relationship:'Sibling'}],writes:0};
 const db=JSON.parse(sessionStorage.getItem('membership-fixture')||JSON.stringify(initial));
 const save=()=>sessionStorage.setItem('membership-fixture',JSON.stringify(db));
 window.memberFixture=()=>JSON.parse(sessionStorage.getItem('membership-fixture')||JSON.stringify(initial));
 window.fixtureRemoteMembershipChange=()=>{db.size++;db.revision++;db.people.push({person_id:'00000000-0000-4000-8000-000000000014',full_name:'Fixture Remote Member',relationship:'Sibling'});ev.group_size=db.size;save()};
 const now='2026-12-14T00:00:00Z';
 const packet=(kind)=>({viewer_id:uid,role,eligible:role==='evacuee'&&(kind==='add'?db.size<50:db.size>1),add_active:db.add.some(r=>['pending','authorized','submitted'].includes(r.status)),options:role==='evacuee'?db.people.filter(p=>p.relationship!=='Representative'):[],items:db[kind].map(r=>({...r,registration_code:role==='admin'?'TEST-01':null,blocker:null}))});
 const capacity=()=>({blocker:null,mode:'active_whole',current_size:db.size,proposed_size:db.size+1,assignment_id:1,stay_id:1,operation_id:3,space_id:1,space_name:'Hallway A1',capacity:10,reserved_slots:db.size,present_count:1,checked_in_at:null});
 const members=()=>db.people.map((p,i)=>({ordinal:i+1,member_id:i+1,full_name:p.full_name,birth_date:'2000-01-01',gender:'Female',relationship:p.relationship,assistance_categories:[],assistance_notes:''}));
 const fail=message=>Response.json({code:'40001',message},{status:409});
 const memberRpc=(n,a)=>{
  if(n==='get_scansafe_household')return Response.json({viewer_id:uid,evacuee_id:1,group_id:1,declared_size:db.size,representative:{full_name:db.people[0].full_name,age:26,birth_date:'2000-01-01',gender:'Female'},legacy_contact:null,legacy_emergency_contact:null,revision:db.revision,submitted_at:now,submitted_size:db.size,status:'reported',contact:{primary_contact:'09100000000',alternate_contact:'',emergency_name:'',emergency_contact:'',emergency_relationship:''},members:members()});
  if(n==='get_scansafe_contact_packet')return Response.json({viewer_id:uid,evacuee_id:1,contact_revision:1,roster_revision:db.revision,primary_contact:'09100000000',verified_locked:true,can_edit:role==='evacuee',can_review:role==='admin',requests:[]});
  if(n==='get_scansafe_verified_members')return Response.json({viewer_id:uid,evacuee_id:1,group_id:1,declared_size:db.size,verified_count:db.size,state:'verified',attendance_mode:'group_legacy',members:db.people.map(p=>({...p,verified_at:now}))});
  if(n==='get_scansafe_pending_household_corrections')return Response.json({viewer_id:uid,total:0,items:[]});
  if(n==='get_scansafe_add_member_blocker')return Response.json(null);
  if(n==='get_scansafe_add_member_capacity')return Response.json(capacity());
  if(!n.includes('_member')||!n.includes('scansafe'))return null;
  const kind=n.includes('remove_member')?'remove':n.includes('add_member')?'add':null;if(!kind)return null;
  if(n.startsWith('get_'))return Response.json(packet(kind));
  if(n.startsWith('request_')){if(role!=='evacuee'||!a.p_reason||[...db.add,...db.remove].some(r=>['pending','authorized','submitted'].includes(r.status)))return fail('Request blocked');const target=db.people.find(p=>p.person_id===a.p_person&&p.relationship!=='Representative');if(kind==='remove'&&!target)return fail('Invalid person');db[kind].unshift({request_id:db[kind].length+1,evacuee_id:1,roster_revision:db.revision,reason:a.p_reason,status:'pending',version:1,created_at:now,review_note:null,expires_at:null,draft:null,person_id:target?.person_id,member_name:target?.full_name});}
  else{const r=db[kind].find(r=>r.request_id===a.p_id);if(!r||r.version!==a.p_version)return fail('Stale request');if(n.startsWith('transition_')){const ac=a.p_action;if(ac==='authorize'&&role==='admin'&&r.status==='pending'&&a.p_note){r.status='authorized';r.expires_at=new Date(Date.now()+86400000).toISOString();r.review_note=a.p_note;}else if(ac==='submit'&&role==='evacuee'&&r.status==='authorized'){if(kind==='add'&&!a.p_draft?.full_name)return fail('Missing draft');r.status='submitted';r.draft=a.p_draft??null;}else if(ac==='cancel'&&role==='evacuee'&&['pending','authorized','submitted'].includes(r.status))r.status='cancelled';else if(ac==='reject'&&role==='admin'&&a.p_note)r.status='rejected';else return fail('Invalid transition');}else if(n.startsWith('apply_')&&role==='admin'&&r.status==='submitted'&&a.p_note&&a.p_checks?.identity&&a.p_checks?.household&&a.p_checks?.assistance){if(kind==='add'){if(!a.p_checks.address||JSON.stringify(a.p_checks.capacity_review)!==JSON.stringify(capacity()))return fail('Missing reviewed capacity');db.people.push({person_id:'00000000-0000-4000-8000-000000000013',full_name:r.draft.full_name,relationship:r.draft.relationship});db.size++;}else{if(!a.p_checks.no_operational_history)return fail('Missing checks');db.people=db.people.filter(p=>p.person_id!==r.person_id);db.size--;}db.revision++;r.status='completed';r.draft=null;}else return fail('Invalid apply');r.version++;}
  db.writes++;save();return Response.json(packet(kind));
 };
 ev.group_size=db.size;
 maps.get_scansafe_notification_center.items.unshift({notification_id:101,title:role==='admin'?'Household membership request':'Household membership authorized',message:'Fixture membership action',category:'system',audience:role==='admin'?'staff':'specific',notification_level:'info',created_at:now,is_read:false});
 maps.get_scansafe_notification_center.unread_count++;maps.get_scansafe_notification_center.total_count++;

 window.fetch=async(input,init)=>{
  const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
  if(url.origin===location.origin)return original(input,init);
  const method=(init?.method||(input instanceof Request?input.method:'GET')).toUpperCase();
  const rpc=url.pathname.match(/\/rest\/v1\/rpc\/([^/]+)/);
  if(rpc){const result=memberRpc(rpc[1],JSON.parse(init?.body||'{}'));if(result)return result;}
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

 await send('Emulation.setDeviceMetricsOverride',{width:1366,height:768,deviceScaleFactor:1,mobile:false});
 const wait=async(name,predicate)=>{for(let i=0;i<70;i++){if(await evaluate(predicate)){console.log('PASS '+name);passed++;return}await sleep(150)}console.log(await evaluate('JSON.stringify({text:document.body.innerText.slice(-4500),fixture:window.memberFixture?.(),error:document.documentElement.dataset.auditError})'));throw Error(name)};
 const click=(label,scope='document')=>evaluate('(()=>{const b=[...('+scope+').querySelectorAll("button")].find(x=>x.textContent.trim()==='+JSON.stringify(label)+'&&!x.disabled);if(b)b.click();return !!b})()');
 const fill=(label,value)=>evaluate('(()=>{const l=[...document.querySelectorAll("label")].find(x=>x.textContent.trim().startsWith('+JSON.stringify(label)+'));const e=l?.querySelector("input,textarea,select");if(!e)return false;const proto=e.tagName==="TEXTAREA"?HTMLTextAreaElement.prototype:e.tagName==="SELECT"?HTMLSelectElement.prototype:HTMLInputElement.prototype;Object.getOwnPropertyDescriptor(proto,"value").set.call(e,'+JSON.stringify(value)+');e.dispatchEvent(new Event("input",{bubbles:true}));e.dispatchEvent(new Event("change",{bubbles:true}));return true})()');
 const checkAll=(scope)=>evaluate('(()=>{for(const e of ('+scope+').querySelectorAll("input[type=checkbox]"))if(!e.checked&&!e.disabled)e.click();return true})()');
 const modal=async(yes=true)=>{await wait('confirmation shown','!!document.querySelector(".ss-action-dialog[open]")');await wait('confirmation buttons balanced','(()=>{const a=document.querySelector(".ss-action-cancel"),b=document.querySelector(".ss-action-confirm");return a&&b&&Math.abs(a.getBoundingClientRect().width-b.getBoundingClientRect().width)<1&&Math.abs(a.getBoundingClientRect().height-b.getBoundingClientRect().height)<1})()');await evaluate('document.querySelector(".ss-action-'+(yes?'confirm':'cancel')+'").click()')};
 const status=(kind,s)=>'window.memberFixture().'+kind+'[0]?.status==='+JSON.stringify(s)+'&&document.body.innerText.includes('+JSON.stringify(({pending:'Pending permission review',authorized:'Permission granted',submitted:kind==='add'?'Awaiting final verification':'Awaiting final review',completed:kind==='add'?'Verified and added':'Verified and removed'})[s])+')';
 const openOwner=async()=>{await check('evacuee','/evacuee','Welcome,');await click('Family members');await wait('owner membership panels visible','document.body.innerText.includes("Household membership requests")&&document.body.innerText.includes("Remove household member")')};
 const openAdmin=async()=>{await check('admin','/app/registrations','Registration management');await wait('admin membership panels visible','document.body.innerText.includes("Household membership requests")&&document.body.innerText.includes("Remove household member")')};
 const row=(kind)=>'Array.from(document.querySelectorAll(".registration-review-block")).find(x=>x.querySelector("strong")?.textContent.startsWith("'+(kind==='add'?'Request #':'Removal #')+'"))';
 await openOwner();
 await fill('Reason for adding one member','Fixture reason');
 await click('Request to add member');await modal(false);
 await wait('cancel does not submit','window.memberFixture().writes===0&&!document.querySelector(".ss-action-dialog[open]")');
 await click('Request to add member');await modal();await wait('addition request submitted',status('add','pending'));
 await wait('member form locked before approval','!document.body.innerText.includes("Proposed member details")');
 await openAdmin();await fill('Review note','Fixture permission');await click('Grant permission',row('add'));await modal();await wait('admin grants permission',status('add','authorized'));
 await openOwner();await wait('member form unlocked','document.body.innerText.includes("Proposed member details")');
 await fill('Full name','Fixture New Member');await fill('Birth date','2004-01-01');await fill('Gender','Female');await fill('Relationship','Sibling');
 await checkAll(row('add'));await click('Submit proposed member');await modal();await wait('member draft submitted',status('add','submitted'));
 await wait('draft has not changed household size','window.memberFixture().size===2');
 await openAdmin();await wait('capacity review shown','document.body.innerText.includes("Same-space reservation expansion")');
 await fill('Review note','Fixture final verification');await checkAll(row('add'));await click('Verify and add member');await modal();await wait('member final verification completed',status('add','completed'));
 await wait('size increased once','window.memberFixture().size===3');
 await evaluate('(()=>{const d=window.memberFixture();d.people=d.people.slice(0,2);d.size=2;d.revision=1;d.add=[];sessionStorage.setItem("membership-fixture",JSON.stringify(d));return true})()');
 await openOwner();await fill('Verified family member','00000000-0000-4000-8000-000000000012');await fill('Reason for removing member','Fixture removal');await click('Request to remove member');await modal();await wait('removal pending',status('remove','pending'));
 await openAdmin();await fill('Review note','Fixture removal permission');await click('Grant permission',row('remove'));await modal();await wait('removal authorized',status('remove','authorized'));
 await openOwner();await checkAll(row('remove'));await click('Confirm removal request');await modal();await wait('removal submitted',status('remove','submitted'));
 await openAdmin();await fill('Review note','Fixture removal review');await checkAll(row('remove'));await click('Verify and remove member');await modal();await wait('removal completed',status('remove','completed'));
 await wait('independent unassigned household shrinks to one with no duplicate writes','window.memberFixture().size===1&&window.memberFixture().writes===8');
 await check('admin','/app/messages','Private conversations');
 await evaluate('document.querySelector("button[aria-label=Notifications]").click()');
 await wait('admin membership notification present','document.querySelector(".ss-notification-popover")?.innerText.includes("Household membership request")');
 await evaluate('Array.from(document.querySelectorAll(".notice-row")).find(x=>x.innerText.includes("Household membership request")).click()');
 await wait('admin notification action visible','!!document.querySelector(".notice-go:not(:disabled)")');
 await click('Review membership requests');
 await wait('admin notification navigates to registration requests','location.hash.includes("/app/registrations")&&document.body.innerText.includes("Household membership requests")');
 await check('evacuee','/evacuee','Welcome,');
 await evaluate('Array.from(document.querySelectorAll(".ev-notice-link")).find(x=>x.innerText.includes("Household membership authorized"))?.click()');
 await wait('owner notification action visible','!!document.querySelector(".notice-go:not(:disabled)")');
 await click('View membership request');
 await wait('owner notification opens household module','document.body.innerText.includes("My household")&&document.body.innerText.includes("Household membership requests")');
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
 await wait('household remains visible on mobile','document.body.innerText.includes("My household")&&document.body.innerText.includes("Household membership requests")');await wait('mobile page no horizontal overflow','document.documentElement.scrollWidth<=innerWidth+1');
 await evaluate('window.fixtureRemoteMembershipChange()');
 await wait('remote roster change appears without manual refresh','document.body.innerText.includes("Fixture Remote Member")&&document.body.innerText.includes("2 verified identities / 2 declared members")');
 await fill('Reason for adding one member','Draft must survive automatic reads');
 await sleep(6000);
 await wait('unmodified input survives periodic sync','Array.from(document.querySelectorAll("textarea")).some(x=>x.value==="Draft must survive automatic reads")');

 console.log('Membership browser checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;
 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});
