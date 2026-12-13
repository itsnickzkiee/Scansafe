const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),http=require('node:http'),{spawn}=require('node:child_process');
const root=process.cwd(),dist=path.join(os.tmpdir(),'scansafe-id-capture-fixture-dist');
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
 maps.get_scansafe_sms_preference={viewer_id:uid,eligible:true,masked_number:'*******0000',enabled:false};
 window.fixtureSmsWrites=0;

 window.fixtureScanCalls=0;
 let cameraOptions, cameraActive=false;
 window.ScanSafeScannerCamera={
 init(o){cameraOptions=o;return this},
 async start(){cameraActive=true;cameraOptions.onStatus({state:"scanning",message:"Fixture camera ready"});return true},
 async stop(){cameraActive=false;cameraOptions?.onStatus({state:"idle",message:"Fixture camera stopped"});return true},
 inspect(){return {active:cameraActive,state:cameraActive?"scanning":"idle"}}
 };
 window.fixtureDecode=async(value)=>{if(!cameraActive)return;cameraActive=false;cameraOptions.onStatus({state:"processing",message:"Fixture captured"});await cameraOptions.onDecode(value);cameraOptions.onStatus({state:"captured",message:"Fixture scan complete"})};

 window.fixtureCameraSide='front';window.fixtureCameraFacing=[];
 navigator.mediaDevices.getUserMedia=async options=>{
  window.fixtureCameraFacing.push(options.video.facingMode.ideal);
  const c=document.createElement('canvas');c.width=960;c.height=540;const ctx=c.getContext('2d');
  const draw=()=>{const back=window.fixtureCameraSide==='back';ctx.fillStyle=back?'#d8e9ed':'#eee9dc';ctx.fillRect(0,0,c.width,c.height);ctx.fillStyle=back?'#224761':'#594022';ctx.fillRect(55,40,850,55);ctx.font='bold 35px Arial';ctx.fillStyle='#fff';ctx.fillText(back?'SYNTHETIC BACK':'SYNTHETIC FRONT',85,80);for(let x=75;x<895;x+=16){ctx.fillStyle=(x%32===11)?'#d0dbe1':'#364652';ctx.fillRect(x,120,8,350)}ctx.fillStyle='#f1f4f7';ctx.fillRect(100,180,700,90);ctx.fillStyle='#233b4d';ctx.font='30px Arial';ctx.fillText('TEST FRAME ONLY - NOT AN ID',130,235)};
  draw();const s=c.captureStream(12),timer=setInterval(()=>{if(s.getTracks().every(t=>t.readyState==='ended'))clearInterval(timer);else draw()},70);return s;
 };
 window.fetch=async(input,init)=>{
  const url=new URL(typeof input==='string'?input:input instanceof URL?input.href:input.url,location.href);
  if(url.origin===location.origin)return original(input,init);
  const method=(init?.method||(input instanceof Request?input.method:'GET')).toUpperCase();
  const rpc=url.pathname.match(/\/rest\/v1\/rpc\/([^/]+)/);
  if(rpc&&rpc[1]==='set_scansafe_sms_preference'){const p=JSON.parse(init?.body||'{}');if(p.p_enabled===true&&p.p_confirmed!==true)return Response.json({code:'22023'},{status:400});window.fixtureSmsWrites++;maps.get_scansafe_sms_preference.enabled=p.p_enabled;return Response.json(maps.get_scansafe_sms_preference)}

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
 const run=async(name,action,predicate)=>{await evaluate(action);let ok=false;for(let i=0;i<220;i++){await sleep(150);ok=await evaluate(predicate);if(ok)break}console.log((ok?'PASS':'FAIL')+' '+name);if(!ok){console.log(await evaluate('document.body.innerText.slice(-2200)'));throw Error('Stop after first failing dependent check')}passed++};
 const field=(label,value,scope='.registration-card')=>'(()=>{const root=document.querySelector('+JSON.stringify(scope)+');const l=Array.from(root?.querySelectorAll("label")||[]).find(x=>x.innerText.trim().startsWith('+JSON.stringify(label)+'));const i=l?.querySelector("input:not([type=checkbox]),select,textarea");if(!i)return false;const p=i instanceof HTMLSelectElement?HTMLSelectElement.prototype:i instanceof HTMLTextAreaElement?HTMLTextAreaElement.prototype:HTMLInputElement.prototype;Object.getOwnPropertyDescriptor(p,"value").set.call(i,'+JSON.stringify(value)+');i.dispatchEvent(new Event(i instanceof HTMLSelectElement?"change":"input",{bubbles:true}));return true})()';
 const next='document.querySelector(".registration-card form")?.requestSubmit()';
 await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
 await check('guest','/register','Evacuee registration');
 await run('guest registration starts with personal data, account setup last','void 0','document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Personal information")&&Array.from(document.querySelectorAll(".registration-steps li")).at(-1)?.innerText.includes("Account setup")&&!document.querySelector("input[type=password]")');
 await run('underage date blocks continue',field('Date of birth','2020-01-01'),'document.body.innerText.includes("at least 18 years old")&&[...document.querySelectorAll(".registration-card button")].find(b=>b.innerText.trim()==="Continue")?.disabled===true');
 await run('missing coverage blocks progress',field('Full name','Fixture Representative')+';'+field('Date of birth','2000-01-01')+';'+field('Residential address','Fixture residence')+';setTimeout(()=>{'+next+'},150)','document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Personal information")');
 await run('covered barangay advances to roster',field('Barangay','Abangan Norte')+';setTimeout(()=>{'+next+'},200)','document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Household & contacts")');
 await run('group size expands blank household member',field('People in group including you','2'),'document.querySelectorAll(".household-editor fieldset").length===3&&document.querySelectorAll(".household-editor fieldset")[2]?.querySelector("input")?.value===""');
 await run('missing member data blocks identity review',next,'document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Household & contacts")');
 await run('validated roster reaches identity review',field('Primary mobile number','09000000000')+';'+field('Full name','Fixture Member','.household-editor fieldset:nth-of-type(3)')+';'+field('Birth date','2020-01-01','.household-editor fieldset:nth-of-type(3)')+';'+field('Gender','Female','.household-editor fieldset:nth-of-type(3)')+';'+field('Relationship to representative','Child','.household-editor fieldset:nth-of-type(3)')+';Array.from(document.querySelectorAll(".household-editor fieldset:first-child label")).filter(l=>/No alternate number|No emergency contact/.test(l.innerText)).forEach(l=>{const c=l.querySelector("input[type=checkbox]");if(c&&!c.checked)c.click()});setTimeout(()=>{'+next+'},250)','document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Identity & review")&&document.body.innerText.includes("Fixture Member")');
 await run('ID step does not create login before required ID',next,'document.querySelector(".registration-steps [aria-current=step]")?.innerText.includes("Identity & review")&&!document.querySelector("input[type=password]")');

 const clickButton=(label)=>'(()=>{const b=[...document.querySelectorAll(".registration-card button")].find(x=>x.innerText.trim()=== '+JSON.stringify(label)+'&&!x.disabled);if(b)b.click();return !!b})()';
 const continueDisabled='[...document.querySelectorAll(".registration-card button")].find(b=>b.innerText.trim()==="Continue")?.disabled===true';
 await run('card requires both front and back',field('Valid ID type','Barangay ID'),'document.body.innerText.includes("Both front and back images are required")&&document.querySelectorAll(".id-side-card").length===2');
 await run('camera prefers rear',clickButton('Open camera - front'),'document.body.innerText.includes("Capture front")&&window.fixtureCameraFacing[0]==="environment"&&document.querySelector("video").videoWidth>=640');
 await run('front capture remains incomplete',clickButton('Capture front'),'!!document.querySelector("img[alt=\'Captured front of ID\']")&&document.body.innerText.includes("1 / 2 captured")&&!document.body.innerText.includes("Processing captured image")');
 await run('front alone cannot advance',field('ID number','TEST-001')+';[...document.querySelectorAll(".registration-card label")].find(l=>l.innerText.includes("I confirm these details")).querySelector("input").click()',continueDisabled);
 await run('open camera for back','window.fixtureCameraSide="back";'+clickButton('Open camera - back'),'document.body.innerText.includes("Capture back")&&document.querySelector("video").videoWidth>=640');
 await run('back capture completes pair',clickButton('Capture back'),'!!document.querySelector("img[alt=\'Captured back of ID\']")&&document.body.innerText.includes("2 / 2 captured")&&!document.body.innerText.includes("Processing captured image")');
 await run('retake back invalidates completion',clickButton('Retake back'),'!!document.querySelector("img[alt=\'Captured front of ID\']")&&!document.querySelector("img[alt=\'Captured back of ID\']")&&('+continueDisabled+')');
 await run('passport requires only information page',field('Valid ID type','Passport'),'document.querySelectorAll(".id-side-card").length===1&&document.body.innerText.includes("Passport information page is required")');
 await run('mobile capture layout fits','void 0','document.documentElement.scrollWidth<=window.innerWidth+1');
 console.log('Browser fixture checks: '+passed+' passed, '+failed+' failed');socket.close();if(failed)process.exitCode=1;
 }finally{proc.kill();server.close();setTimeout(()=>process.exit(),500)}
})().catch(e=>{console.error(e.message);server.close();process.exit(1)});
