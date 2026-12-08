// Phase 10F staged server-only dispatcher. No automatic or bulk send.
// Do not deploy until the matching SQL, provider setup and acceptance checks are approved.
const env=(n:string)=>Deno.env.get(n)?.trim()??'';
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS','Cache-Control':'no-store'};
const reply=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers:{...headers,'Content-Type':'application/json'}});
// Google OAuth v2 server-to-server flow. Only the dedicated matching service account.
const googleTokenUrl='https://oauth2.googleapis.com/token';
type FcmAccount={project_id:string;client_email:string;private_key:string;private_key_id:string};
function fcmAccount(raw:string,project:string):FcmAccount{
 const d=JSON.parse(raw);
 if(!d||d.type!=='service_account'||d.project_id!==project||d.token_uri!==googleTokenUrl||d.client_email!=='scansafe-fcm@'+project+'.iam.gserviceaccount.com'||typeof d.private_key_id!=='string'||!/^[a-f0-9]{40}$/.test(d.private_key_id)||typeof d.private_key!=='string'||!/^-----BEGIN PRIVATE KEY-----[\r\n]+[A-Za-z0-9+/=\r\n]+-----END PRIVATE KEY-----\s*$/.test(d.private_key)||d.private_key.length>10000)throw Error('Invalid FCM configuration');
 return d;
}
function b64url(bytes:Uint8Array){return btoa(String.fromCharCode(...bytes)).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'')}
const jwtPart=(d:unknown)=>b64url(new TextEncoder().encode(JSON.stringify(d)));
let cachedToken:{identity:string;token:string;expires:number}|null=null;
async function fcmToken(account:FcmAccount){
 const identity=account.project_id+':'+account.client_email+':'+account.private_key_id;
 if(cachedToken?.identity===identity&&Date.now()+60000<cachedToken.expires)return cachedToken.token;
 const started=Date.now(),iat=Math.floor(started/1000);
 const unsigned=jwtPart({alg:'RS256',typ:'JWT',kid:account.private_key_id})+'.'+jwtPart({iss:account.client_email,scope:'https://www.googleapis.com/auth/firebase.messaging',aud:googleTokenUrl,iat,exp:iat+3600});
 const pem=account.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,'');
 const key=await crypto.subtle.importKey('pkcs8',Uint8Array.from(atob(pem),c=>c.charCodeAt(0)),{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['sign']);
 const signature=await crypto.subtle.sign('RSASSA-PKCS1-v1_5',key,new TextEncoder().encode(unsigned));
 const r=await fetch(googleTokenUrl,{method:'POST',redirect:'error',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion:unsigned+'.'+b64url(new Uint8Array(signature))}),signal:AbortSignal.timeout(10000)});
 if(!r.ok)throw Error('FCM OAuth unavailable');
 const d=await r.json();
 if(typeof d?.access_token!=='string'||!d.access_token||/[\s\x00-\x1f\x7f]/.test(d.access_token)||d.access_token.length>8192||String(d.token_type).toLowerCase()!=='bearer'||!Number.isSafeInteger(d.expires_in)||d.expires_in<120||d.expires_in>3600)throw Error('Invalid OAuth receipt');
 cachedToken={identity,token:d.access_token,expires:started+d.expires_in*1000};return cachedToken.token;
}

Deno.serve(async(req)=>{
 if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
 if(req.method!=='POST')return reply(405,{error:'POST required'});
 const url=env('SUPABASE_URL'),key=env('SUPABASE_SERVICE_ROLE_KEY'),auth=req.headers.get('authorization')??'';
 if(!url||!key)return reply(503,{error:'Server configuration unavailable'});
 if(!/^Bearer [^ ]+$/.test(auth))return reply(401,{error:'Sign in required'});
 let uid:string;
 try{const r=await fetch(url+'/auth/v1/user',{headers:{apikey:key,authorization:auth},signal:AbortSignal.timeout(8000)});if(!r.ok)return reply(401,{error:'Invalid session'});uid=(await r.json()).id;if(typeof uid!=='string'||!uid)return reply(401,{error:'Invalid session'})}catch{return reply(503,{error:'Session verification unavailable'})}
 let input:any;try{input=await req.json()}catch{return reply(400,{error:'Invalid request'})}
 if(!input||!['sms','push'].includes(input.channel)||!Number.isSafeInteger(input.job_id)||input.job_id<=0||input.confirmed!==true||Object.keys(input).some(k=>!['channel','job_id','confirmed'].includes(k)))return reply(400,{error:'Confirm exactly one eligible queued job'});
 const sms=input.channel==='sms',id=input.job_id,field=sms?'sms_id':'push_id';
 const api=env('TEXTBEE_API_KEY'),device=env('TEXTBEE_DEVICE_ID'),project=env('FCM_PROJECT_ID'),accountJson=env('FCM_SERVICE_ACCOUNT_JSON');
 // Credential stays server-only; obtain a fresh access token before claiming a push job.
 if(sms?(env('SCANSAFE_TEXTBEE_ENABLED')!=='true'||!api||!/^[a-fA-F0-9]{24}$/.test(device)):(env('SCANSAFE_PUSH_ENABLED')!=='true'||!accountJson||!/^[a-z][a-z0-9-]{4,29}$/.test(project)))return reply(503,{error:'Provider disabled or not configured. No job claimed.'});
 async function rpc(name:string,body:Record<string,unknown>){const r=await fetch(url+'/rest/v1/rpc/'+name,{method:'POST',headers:{apikey:key,authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});if(!r.ok)throw Error('Database rejected request');return r.json()}
 // Check the live administrator role using the authenticated user's JWT before OAuth.
 try{const r=await fetch(url+'/rest/v1/rpc/current_user_role',{method:'POST',headers:{apikey:key,authorization:auth,'Content-Type':'application/json'},body:'{}',signal:AbortSignal.timeout(8000)});if(!r.ok||await r.json()!=='admin')return reply(403,{error:'Administrator required'})}catch{return reply(503,{error:'Role verification unavailable'})}
 let access='';
 if(!sms){try{access=await fcmToken(fcmAccount(accountJson,project))}catch{return reply(503,{error:'FCM authentication unavailable. No job claimed.'})}}
 let claim:any;try{claim=await rpc(sms?'claim_scansafe_textbee':'claim_scansafe_push',{p_id:id,p_actor:uid})}catch{return reply(409,{error:'Job not claimed. Administrator review required.'})}
 if(claim?.[field]!==id)return reply(500,{error:'Claim mismatch. Do not resend.'});
 if(claim.status==='cancelled')return reply(200,{job_id:id,channel:input.channel,status:'cancelled'});
 if(claim.status!=='processing'||typeof claim.claim_token!=='string')return reply(500,{error:'Claim not confirmed. Do not resend.'});
 if(sms?(!/^09[0-9]{9}$/.test(claim.number)||typeof claim.message!=='string'||claim.message.length>160||!claim.message.startsWith('ScanSafe:')):(typeof claim.device_token!=='string'||claim.device_token.length<20||claim.device_token.length>4096||/[\s\x00-\x1f\x7f]/.test(claim.device_token)))return reply(500,{error:'Invalid claim. Review database; do not resend.'});
 let status='uncertain',providerId:string|null=null;
 try{
  const r=await fetch(sms?'https://api.textbee.dev/api/v1/gateway/send-sms':'https://fcm.googleapis.com/v1/projects/'+project+'/messages:send',{method:'POST',redirect:'error',headers:sms?{'x-api-key':api,'Content-Type':'application/json'}:{authorization:'Bearer '+access,'Content-Type':'application/json'},body:JSON.stringify(sms?{deviceId:device,recipients:['+63'+claim.number.slice(1)],message:claim.message}:{message:{token:claim.device_token,notification:{title:'ScanSafe update',body:'Open ScanSafe or contact authorized shelter staff for current information.'},android:{ttl:'3600s'}}}),signal:AbortSignal.timeout(15000)});
  if(r.ok){const d=await r.json();if(sms){const v=d?.data?.smsBatchId;if(d?.data?.success===true&&d?.data?.recipientCount===1&&typeof v==='string'&&/^[a-fA-F0-9]{24}$/.test(v)){providerId=v;status='provider_queued'}}else{const v=d?.name;if(typeof v==='string'&&v.length<=512&&v.startsWith('projects/'+project+'/messages/')&&/^projects\/[A-Za-z0-9_-]+\/messages\/[^\s\x00-\x1f\x7f]+$/.test(v)){providerId=v;status='provider_accepted'}}}
 }catch{/* ambiguous acceptance: never automatically retry */}
 try{const d=await rpc(sms?'finish_scansafe_textbee':'finish_scansafe_push',{p_id:id,p_token:claim.claim_token,p_status:status,p_provider_id:providerId});if(d?.[field]!==id||d.status!==status)throw Error('Receipt mismatch');return reply(200,{job_id:id,channel:input.channel,status})}catch{return reply(503,{error:'Outcome not recorded. Inspect provider records; do not resend automatically.'})}
});
