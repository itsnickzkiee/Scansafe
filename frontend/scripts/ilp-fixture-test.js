"use strict";
const BASE="https://qclklacqlsoemzrxbryc.supabase.co";
const KEY=__STAGING_PUBLISHABLE_KEY__;
const RESIDENT="ilp-test-resident@example.com", STAFF="ilp-test-staff@example.com";
const $=id=>document.getElementById(id);
let session=null, review=null, imageUrl=null, busy=false, checked=false, arrival=null, completed=false, lifecycle=null;
function say(message){$("status").textContent=message;}
function render(){
  const active=!!session, staff=active&&session.email===STAFF;
  $("residentPanel").hidden=!active||staff;
  $("staffPanel").hidden=!staff;
  $("arrivalPanel").hidden=!staff;
  $("fixtureBarcode").disabled=busy||!staff||completed;
  $("loadArrival").disabled=busy||!staff||completed;
  $("arrivalReviewed").disabled=busy||!staff||!arrival||completed;
  for(const node of $("arrivalMembers").querySelectorAll("input"))node.disabled=busy||!staff||completed;
  $("confirmArrival").disabled=busy||!staff||!arrival||completed||!$("arrivalReviewed").checked||selected().length!==arrival.count;
  $("signed").textContent=active?"Signed in: "+session.email:"Not signed in";
  $("signIn").disabled=busy||active;
  $("account").disabled=busy||active;
  $("password").disabled=busy||active;
  $("logout").disabled=busy||!active;
  $("upload").disabled=busy||!active||staff;
  $("loadReview").disabled=busy||!staff;
  $("reviewed").disabled=busy||!staff||!review||!checked;
  $("approve").disabled=busy||!staff||!review||!checked||!$("reviewed").checked;
  renderLifecycle(staff);
}
async function request(path,options={},authenticated=true){
  const headers={apikey:KEY,...options.headers};
  if(authenticated){
    if(!session)throw Error("Sign in first.");
    headers.Authorization="Bearer "+session.token;
  }
  const res=await fetch(BASE+path,{...options,headers,cache:"no-store",redirect:"error"});
  if(!res.ok){let msg="Request failed ("+res.status+").";try{const err=await res.json();if(typeof err.message==="string")msg=err.message.slice(0,300)}catch{}throw Error(msg)}
  return res;
}
async function rpc(name,body){return (await request("/rest/v1/rpc/"+name,{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)})).json();}
function clearReview(){
  review=null;checked=false;$("reviewed").checked=false;$("reviewDetails").textContent="";
  $("image").hidden=true;$("image").removeAttribute("src");if(imageUrl)URL.revokeObjectURL(imageUrl);imageUrl=null;
}
async function action(fn){if(busy)return;busy=true;render();try{await fn()}catch(e){say("Not completed: "+String(e.message||"Request failed").slice(0,300))}finally{busy=false;render()}}
$("login").addEventListener("submit",e=>{e.preventDefault();action(async()=>{
  const email=$("account").value;
  if(email!==STAFF&&email!==RESIDENT)throw Error("Invalid fixture account");
  const password=$("password").value;$("password").value="";
  const data=await (await request("/auth/v1/token?grant_type=password",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({email,password})},false)).json();
  if(data.user?.email!==email||!data.user?.id||!data.access_token)throw Error("Wrong test account");
  session={email,id:data.user.id,token:data.access_token};
  say(email===RESIDENT?"Signed in. Generate and upload the fictional fixture.":"Signed in. Load the fictional registration.");
})});
$("logout").addEventListener("click",()=>action(async()=>{try{await request("/auth/v1/logout?scope=local",{method:"POST"})}finally{session=null;clearReview();clearArrival();clearLifecycle();$("password").value="";say("Signed out. Choose the next staging account.");}}));
$("upload").addEventListener("click",()=>action(async()=>{
  if(session?.email!==RESIDENT)throw Error("Resident fixture required");
  const c=document.createElement("canvas");c.width=900;c.height=500;
  const ctx=c.getContext("2d");ctx.fillStyle="#eef3f7";ctx.fillRect(0,0,c.width,c.height);
  ctx.fillStyle="#18364a";ctx.font="bold 46px sans-serif";ctx.fillText("SYNTHETIC TEST ONLY",65,130);
  ctx.font="28px sans-serif";ctx.fillText("ScanSafe staging fixture",65,210);ctx.fillText("Not a valid identity document",65,275);ctx.fillText("No real personal information",65,340);
  const blob=await new Promise(resolve=>c.toBlob(resolve,"image/png"));
  if(!blob)throw Error("Cannot generate image");
  const path=session.id+"/valid-id/"+crypto.randomUUID()+".png";
  await request("/storage/v1/object/scansafe-account-media/"+path,{method:"POST",headers:{"Content-Type":"image/png","x-upsert":"false"},body:blob});
  await rpc("save_scansafe_account_media",{p_kind:"valid-id",p_path:path});
  say("PASS: Fictional image uploaded and registered. Sign out, then sign in using Test staff / reviewer.");
}));
$("loadReview").addEventListener("click",()=>action(async()=>{
  if(session?.email!==STAFF)throw Error("Reviewer fixture required");
  clearReview();
  const p=await rpc("get_scansafe_registration_verification",{p_evacuee_id:1});
  const memberCount=p.household?.members?.length;
  $("reviewDetails").textContent="Roster: "+memberCount+" members; roster ready: "+p.roster_ready+"; private image ready: "+p.id_ready+"; duplicates: "+p.duplicate_count+".";
  if(p.review?.evacuee?.approval_status!=="pending"){say("Registration is no longer pending. Do not reapprove. Ask for the next validation step.");return;}
  if(p.viewer_id!==session.id||p.roster_ready!==true||p.id_ready!==true||memberCount!==5||p.duplicate_count!==0||!p.review_token)throw Error("Review requirements not met");
  const path=p.review?.valid_id?.path;
  if(typeof path!=="string"||!/^[0-9a-f-]{36}\/valid-id\/[0-9a-f-]{36}\.png$/.test(path))throw Error("Unexpected fixture image path");
  const file=await (await request("/storage/v1/object/authenticated/scansafe-account-media/"+path)).blob();
  if(file.type!=="image/png"||file.size>2097152)throw Error("Unexpected fixture image");
  imageUrl=URL.createObjectURL(file);$("image").src=imageUrl;$("image").hidden=false;
  review=p;checked=true;say("Review ready. Check the fictional image and five-member roster, then confirm.");
}));
$("reviewed").addEventListener("change",render);
$("approve").addEventListener("click",()=>action(async()=>{
  if(session?.email!==STAFF||!review||!checked||!$("reviewed").checked)throw Error("Complete review first");
  const p=await rpc("decide_scansafe_registration_v3",{p_evacuee_id:1,p_review_token:review.review_token,p_action:"approve",p_checks:{identity:true,address:true,household:true,assistance:true},p_issues:[],p_note:"Fictional ILP staging validation only"});
  clearReview();if(p.approved!==true||p.barcode_issued!==true)throw Error("Approval not confirmed");
  say("PASS: Test registration approved and barcode issued. Tell ChatGPT that the approval passed. Do not repeat approval.");
}));
window.addEventListener("pagehide",()=>{session=null;clearReview();clearArrival();clearLifecycle()});
render();
function selected(){return Array.from($("arrivalMembers").querySelectorAll("input:checked")).map(n=>n.value);}
function clearArrival(){arrival=null;$("arrivalReviewed").checked=false;$("arrivalMembers").replaceChildren();$("arrivalDetails").textContent="";}
$("fixtureBarcode").addEventListener("input",()=>{clearArrival();render()});
$("arrivalReviewed").addEventListener("change",render);
$("loadArrival").addEventListener("click",()=>action(async()=>{
 if(session?.email!==STAFF||completed)throw Error("Staff fixture required");
 clearArrival();
 const barcode=$("fixtureBarcode").value.trim();
 if(!/^[0-9]{12}$/.test(barcode))throw Error("Enter the approved fictional barcode");
 const d=await rpc("lookup_scansafe_household_attendance",{p_barcode_value:barcode});
 if(d?.viewer_id!==session.id||d.valid!==true||d.group_id!==1||d.group_size!==5||d.mode!=="members"||!Array.isArray(d.members)||d.members.length!==5||!/^[a-f0-9]{32}$/.test(d.review_token??""))throw Error("Approved fictional household review not confirmed");
 const ids=d.members.map(m=>m.person_id);
 if(new Set(ids).size!==5||d.members.some(m=>!/^[0-9a-f-]{36}$/i.test(m.person_id)||m.departed_at!=null))throw Error("Unexpected verified roster or departures");
 const present=d.members.filter(m=>m.arrived_at!=null).map(m=>m.person_id);
 const late=d.reserved_capacity===5&&present.length===3&&Number.isSafeInteger(d.space_id)&&d.space_id>0;
 if(d.reserved_capacity!==0&&!late){completed=true;say("Existing reservation detected. Do not repeat. Ask for database verification.");return;}
 if(!late&&present.length!==0)throw Error("Unexpected existing arrivals");
 arrival={barcode,reviewToken:d.review_token,group:d.group_id,operation:d.operation_id,count:late?2:3,late,space:d.space_id,present,ids};
 $("arrivalDetails").textContent="Verified roster: 5; reserved slots: "+d.reserved_capacity+"; recorded arrivals: "+present.length+".";
 d.members.forEach((m,i)=>{const label=document.createElement("label");if(present.includes(m.person_id)){label.textContent="Fictional member "+(i+1)+" (already present)";}else{const input=document.createElement("input");input.type="checkbox";input.value=m.person_id;input.addEventListener("change",render);label.append(input,document.createTextNode("Fictional member "+(i+1)));}$("arrivalMembers").append(label)});
 $("confirmArrival").textContent=late?"Confirm two late arrivals":"Confirm ILP arrival";
 say(late?"Existing reservation verified. Select both remaining fictional members.":"Review ready. Select exactly three fictional members and confirm.");
}));
$("confirmArrival").addEventListener("click",()=>action(async()=>{
 if(session?.email!==STAFF||!arrival||completed||selected().length!==arrival.count||!$("arrivalReviewed").checked)throw Error("Complete the member review");
 const saved=arrival,people=selected();
 completed=true;
 if(saved.late){
  const d=await rpc("record_scansafe_household_attendance",{p_barcode_value:saved.barcode,p_review_token:saved.reviewToken,p_person_ids:people,p_action:"arrival",p_reason:null});
  if(d?.confirmed!==true||d.recorded_count!==2||d.action!=="arrival"||d.reserved_capacity!==5||d.space_id!==saved.space)throw Error("Late arrivals not confirmed. Do not retry.");
  const fresh=await rpc("lookup_scansafe_household_attendance",{p_barcode_value:saved.barcode});
  if(fresh.viewer_id!==session.id||fresh.group_id!==saved.group||fresh.operation_id!==saved.operation||fresh.reserved_capacity!==5||fresh.space_id!==saved.space||!Array.isArray(fresh.members)||fresh.members.length!==5||new Set(fresh.members.map(m=>m.person_id)).size!==5||fresh.members.some(m=>!saved.ids.includes(m.person_id)||m.arrived_at==null||m.departed_at!=null))throw Error("Refreshed attendance not confirmed. Do not retry.");
  clearArrival();
  say("PASS: Two late arrivals recorded. All 5 members present; reserved slots remain 5. Do not repeat. Ask ChatGPT to verify the database.");
  return;
 }
 const res=await fetch("/v1/ilp/arrival",{method:"POST",headers:{Authorization:"Bearer "+session.token,"Content-Type":"application/json",Accept:"application/json"},body:JSON.stringify({barcode:saved.barcode,reviewToken:saved.reviewToken,personIds:people}),cache:"no-store",redirect:"error",credentials:"same-origin"});
 const d=await res.json();
 if(res.status!==200||d.ok!==true||d.code!=="ARRIVAL_CONFIRMED"||d.algorithm!=="ILP"||String(d.groupId)!==String(saved.group)||d.reservedSlots!==5||d.recordedCount!==3){say("Not confirmed: "+String(d.code??res.status)+". Do not retry. Ask for database verification.");return;}
 const fresh=await rpc("lookup_scansafe_household_attendance",{p_barcode_value:saved.barcode});
 if(fresh.viewer_id!==session.id||fresh.group_id!==saved.group||fresh.operation_id!==saved.operation||fresh.reserved_capacity!==5||String(fresh.space_id)!==String(d.spaceId)||!Array.isArray(fresh.members)||fresh.members.length!==5||fresh.members.some(m=>(m.arrived_at!=null)!==people.includes(m.person_id)))throw Error("Receipt received but refreshed state not confirmed; do not retry");
 clearArrival();
 say("PASS: Actual authenticated ILP transaction confirmed. 5 reserved slots, 3 recorded arrivals, 2 not yet arrived. Do not repeat. Tell ChatGPT the result.");
}));
const lifecycleBarcode="668539988404";
function clearLifecycle(){
 lifecycle=null;$("lifecycleDetails").textContent="";$("lifecycleReason").value="";$("lifecycleConfirmed").checked=false;
}
function renderLifecycle(staff){
 $("lifecyclePanel").hidden=!staff;
 const enabled=staff&&!busy;
 const reviewed=enabled&&!!lifecycle&&$("lifecycleConfirmed").checked;
 $("loadLifecycle").disabled=!enabled;
 $("lifecycleReason").disabled=!enabled||!lifecycle;
 $("lifecycleConfirmed").disabled=!enabled||!lifecycle;
 $("departAll").disabled=!reviewed||lifecycle?.step!=="depart"||!$("lifecycleReason").value.trim();
 $("releaseReviewed").disabled=!reviewed||lifecycle?.step!=="release"||!$("lifecycleReason").value.trim();
 $("readmitReviewed").disabled=!reviewed||lifecycle?.step!=="readmit";
 $("reserveOnly").disabled=!reviewed||lifecycle?.step!=="reserve";
}
function lifecyclePacket(d){
 if(session?.email!==STAFF||d?.viewer_id!==session.id||d.valid!==true||d.group_id!==1||d.group_size!==5||!Number.isSafeInteger(d.operation_id)||!/^[a-f0-9]{32}$/.test(d.review_token??""))throw Error("Verified staging household required.");
 return d;
}
async function loadLifecycleStatus(){
 clearLifecycle();
 const d=lifecyclePacket(await rpc("lookup_scansafe_household_attendance",{p_barcode_value:lifecycleBarcode}));
 if(d.mode==="blocked"&&d.cooldown_until&&d.readmission_ready===false){
  $("lifecycleDetails").textContent="Released. Readmission cooldown until "+new Date(d.cooldown_until).toLocaleString()+".";
  return;
 }
 if(d.mode==="blocked"&&d.readmission_ready===true){lifecycle={step:"readmit",packet:d};$("lifecycleDetails").textContent="Verified readmission eligible; no arrival or reservation will be inferred.";return;}
 if(d.mode!=="members"||!Array.isArray(d.members)||d.members.length!==5||new Set(d.members.map(m=>m.person_id)).size!==5||d.members.some(m=>!/^[0-9a-f-]{36}$/i.test(m.person_id)))throw Error("Unexpected household state. Request database verification.");
 const present=d.members.filter(m=>m.arrived_at!=null&&m.departed_at==null);
 const departed=d.members.filter(m=>m.arrived_at!=null&&m.departed_at!=null);
 if(d.reserved_capacity===5&&present.length===5){lifecycle={step:"depart",packet:d,people:present.map(m=>m.person_id)};$("lifecycleDetails").textContent="Five present; five reserved. Review all five departures.";}
 else if(d.reserved_capacity===5&&departed.length===5){
  const r=await rpc("get_scansafe_release_review",{p_group_id:d.group_id});
  if(r.viewer_id!==session.id||r.group_id!==d.group_id||r.operation_id!==d.operation_id||r.space_id!==d.space_id||r.reserved_slots!==5||!Number.isSafeInteger(r.assignment_id))throw Error("Release review mismatch.");
  lifecycle={step:"release",packet:d,review:r};$("lifecycleDetails").textContent="All five departed; five slots still reserved. Review release to restore capacity.";
 }else if(d.reserved_capacity===0&&d.members.every(m=>m.arrived_at==null&&m.departed_at==null)){
  lifecycle={step:"reserve",packet:d};
  $("lifecycleDetails").textContent="No active reservation or attendance. Review fictional TEST-WHOLE (5 slots); live recommendation and suitability will be checked by the server.";
 }else if(d.reserved_capacity===5&&d.members.every(m=>m.arrived_at==null&&m.departed_at==null)){
  $("lifecycleDetails").textContent="Five reserved; zero arrivals. Reservation-only state recorded. Do not repeat.";
 }
 else throw Error("Unexpected lifecycle state. Request database verification.");
}
$("loadLifecycle").addEventListener("click",()=>action(async()=>{if(session?.email!==STAFF)throw Error("Staff fixture required");completed=true;clearArrival();await loadLifecycleStatus();say("Lifecycle status loaded. Review the available action.");}));
$("lifecycleReason").addEventListener("input",render);
$("lifecycleConfirmed").addEventListener("change",render);
$("departAll").addEventListener("click",()=>action(async()=>{
 if(session?.email!==STAFF||lifecycle?.step!=="depart"||!$("lifecycleConfirmed").checked||!$("lifecycleReason").value.trim())throw Error("Review required.");
 const s=lifecycle,reason=$("lifecycleReason").value.trim();clearLifecycle();
 const d=await rpc("record_scansafe_household_attendance",{p_barcode_value:lifecycleBarcode,p_review_token:s.packet.review_token,p_person_ids:s.people,p_action:"departure",p_reason:reason});
 if(d.confirmed!==true||d.recorded_count!==5||d.action!=="departure"||d.reserved_capacity!==5)throw Error("Departure receipt not confirmed. Do not retry; reload status.");
 await loadLifecycleStatus();
 if(lifecycle?.step!=="release")throw Error("Departure state not confirmed. Request verification.");
 say("PASS: Five departures recorded; five slots remain reserved. Ask for database verification before release.");
}));
$("releaseReviewed").addEventListener("click",()=>action(async()=>{
 if(session?.email!==STAFF||lifecycle?.step!=="release"||!$("lifecycleConfirmed").checked||!$("lifecycleReason").value.trim())throw Error("Review required.");
 const s=lifecycle,reason=$("lifecycleReason").value.trim();clearLifecycle();
 const d=await rpc("release_scansafe_reviewed",{p_group_id:s.review.group_id,p_expected_assignment:s.review.assignment_id,p_expected_operation:s.review.operation_id,p_reason:reason});
 if(d.released!==true||d.viewer_id!==session.id||d.group_id!==s.review.group_id||d.assignment_id!==s.review.assignment_id||d.operation_id!==s.review.operation_id)throw Error("Release receipt not confirmed. Do not retry; reload status.");
 await loadLifecycleStatus();
 say("PASS: Reviewed release receipt confirmed. Ask for database capacity verification. Readmission cooldown applies.");
}));
$("readmitReviewed").addEventListener("click",()=>action(async()=>{
 if(session?.email!==STAFF||lifecycle?.step!=="readmit"||!$("lifecycleConfirmed").checked)throw Error("Eligible reviewed readmission required.");
 const s=lifecycle;clearLifecycle();
 const d=lifecyclePacket(await rpc("readmit_scansafe_verified_household",{p_barcode_value:lifecycleBarcode,p_review_token:s.packet.review_token}));
 if(d.readmission_confirmed!==true||d.reserved_capacity!==0||d.mode!=="members")throw Error("Readmission receipt not confirmed. Do not retry; reload status.");
 await loadLifecycleStatus();
 say("PASS: Verified readmission confirmed without an arrival or reservation. Ask for database verification.");
}));
$("reserveOnly").addEventListener("click",()=>action(async()=>{
 if(session?.email!==STAFF||lifecycle?.step!=="reserve"||!$("lifecycleConfirmed").checked)throw Error("Explicit fixture review required.");
 const s=lifecycle;clearLifecycle();
 const fresh=lifecyclePacket(await rpc("lookup_scansafe_household_attendance",{p_barcode_value:lifecycleBarcode}));
 if(fresh.mode!=="members"||fresh.operation_id!==s.packet.operation_id||fresh.review_token!==s.packet.review_token||fresh.reserved_capacity!==0||!Array.isArray(fresh.members)||fresh.members.length!==5||fresh.members.some(m=>m.arrived_at!=null||m.departed_at!=null))throw Error("Fixture changed. Reload status.");
 const request={groupId:1,operationId:fresh.operation_id,spaceId:2,groupSize:5};
 const res=await fetch("/v1/ilp/reservation",{method:"POST",headers:{Authorization:"Bearer "+session.token,"Content-Type":"application/json",Accept:"application/json"},body:JSON.stringify(request),cache:"no-store",redirect:"error",credentials:"same-origin"});
 const d=await res.json();
 if(res.status!==200||d.ok!==true||d.code!=="RESERVATION_CONFIRMED"||d.algorithm!=="ILP"||d.purpose!=="reservation_only"||d.assigned!==true||d.group_id!==1||d.operation_id!==request.operationId||d.space_id!==2||d.reserved_capacity!==5||d.recorded_count!==0||!Number.isSafeInteger(d.assignment_id))throw Error("Reservation not confirmed ("+String(d.code??res.status)+"). Do not retry; request verification.");
 const after=lifecyclePacket(await rpc("lookup_scansafe_household_attendance",{p_barcode_value:lifecycleBarcode}));
 if(after.mode!=="members"||after.operation_id!==request.operationId||after.space_id!==2||after.reserved_capacity!==5||!Array.isArray(after.members)||after.members.length!==5||after.members.some(m=>m.arrived_at!=null||m.departed_at!=null))throw Error("Receipt received but refreshed state not confirmed. Do not retry.");
 await loadLifecycleStatus();
 say("PASS: Authenticated ILP reservation confirmed: five reserved slots, zero arrivals. Request database verification before any other action.");
}));
