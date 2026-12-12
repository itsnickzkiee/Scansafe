"use strict";
const BASE="https://qclklacqlsoemzrxbryc.supabase.co";
const KEY=__STAGING_PUBLISHABLE_KEY__;
const RESIDENT="ilp-test-resident@example.com", STAFF="ilp-test-staff@example.com";
const $=id=>document.getElementById(id);
let session=null, review=null, imageUrl=null, busy=false, checked=false;
function say(message){$("status").textContent=message;}
function render(){
  const active=!!session, staff=active&&session.email===STAFF;
  $("residentPanel").hidden=!active||staff;
  $("staffPanel").hidden=!staff;
  $("signed").textContent=active?"Signed in: "+session.email:"Not signed in";
  $("signIn").disabled=busy||active;
  $("account").disabled=busy||active;
  $("password").disabled=busy||active;
  $("logout").disabled=busy||!active;
  $("upload").disabled=busy||!active||staff;
  $("loadReview").disabled=busy||!staff;
  $("reviewed").disabled=busy||!staff||!review||!checked;
  $("approve").disabled=busy||!staff||!review||!checked||!$("reviewed").checked;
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
$("logout").addEventListener("click",()=>action(async()=>{try{await request("/auth/v1/logout?scope=local",{method:"POST"})}finally{session=null;clearReview();$("password").value="";say("Signed out. Choose the next staging account.");}}));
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
window.addEventListener("pagehide",()=>{session=null;clearReview()});
render();