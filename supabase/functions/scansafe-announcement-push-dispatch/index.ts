// Production announcement push worker: private server authentication, no arbitrary targets.
const env=(n:string)=>Deno.env.get(n)?.trim()??'';
const reply=(status:number,body:Record<string,unknown>)=>Response.json(body,{status,headers:{'Cache-Control':'no-store'}});
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function authorized(raw:string){
 const configured=env('SCANSAFE_ANNOUNCEMENT_WORKER_SECRET');
 if(!/^[a-f0-9]{64}$/i.test(raw)||!/^[a-f0-9]{64}$/i.test(configured))return false;
 const [a,b]=await Promise.all([raw,configured].map(s=>crypto.subtle.digest('SHA-256',new TextEncoder().encode(s))));
 const l=new Uint8Array(a),r=new Uint8Array(b);let diff=0;for(let i=0;i<l.length;i++)diff|=l[i]^r[i];return diff===0;
}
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

Deno.serve(async req=>{
 if(req.method!=='POST')return reply(405,{error:'POST required'});
 if(!await authorized(req.headers.get('x-scansafe-worker-secret')??''))return reply(403,{error:'Worker authentication required'});
 if(env('SCANSAFE_PUSH_ENABLED')!=='true')return reply(503,{status:'disabled'});
 const url=env('SUPABASE_URL').replace(/\/$/,''),key=env('SUPABASE_SERVICE_ROLE_KEY'),project=env('FCM_PROJECT_ID'),account=env('FCM_SERVICE_ACCOUNT_JSON');
 if(url!=='https://qsqcicxryimijulkcgkq.supabase.co'||!key||project!=='scansafe-8e558'||!account)return reply(503,{status:'configuration_unavailable'});
 if(Number(req.headers.get('content-length')??0)>128)return reply(400,{error:'Invalid request'});
 try{const s=await req.text();if(s.length>128)throw Error();const b=JSON.parse(s);if(!b||Array.isArray(b)||typeof b!=='object'||Object.keys(b).length)throw Error()}catch{return reply(400,{error:'Invalid request'})}
 async function rpc(n:string,b:Record<string,unknown>){const r=await fetch(url+'/rest/v1/rpc/'+n,{method:'POST',redirect:'error',headers:{apikey:key,authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify(b),signal:AbortSignal.timeout(8000)});if(!r.ok)throw Error('Database rejected');return r.json()}
 let access:string;try{access=await fcmToken(fcmAccount(account,project))}catch{return reply(503,{status:'oauth_unavailable'})}
 let j:any;try{j=await rpc('claim_scansafe_announcement_push',{})}catch{return reply(503,{status:'claim_unconfirmed'})}
 if(['empty','paused','review_required','budget_exhausted','cancelled'].includes(j?.status))return reply(200,{status:j.status});
 if(j?.status!=='processing'||!Number.isSafeInteger(j.job_id)||j.job_id<=0||!uuid.test(j.claim_token)||typeof j.device_token!=='string'||j.device_token.length<20||j.device_token.length>4096||/[\s\x00-\x1f\x7f]/.test(j.device_token))return reply(500,{status:'invalid_claim'});
 let status='uncertain',providerId:string|null=null;
 try{
 const r=await fetch('https://fcm.googleapis.com/v1/projects/'+project+'/messages:send',{method:'POST',redirect:'error',headers:{authorization:'Bearer '+access,'Content-Type':'application/json'},body:JSON.stringify({message:{token:j.device_token,notification:{title:'ScanSafe announcement',body:'Open ScanSafe to review the latest official advisory.'},android:{ttl:'3600s'}}}),signal:AbortSignal.timeout(15000)});
 if(r.ok){const d=await r.json(),v=d?.name;if(typeof v==='string'&&v.length<=512&&v.startsWith('projects/'+project+'/messages/')&&!/[\s\x00-\x1f\x7f]/.test(v)){providerId=v;status='provider_accepted'}}
 }catch{/* Never retry ambiguous provider acceptance. */}
 try{const d=await rpc('finish_scansafe_announcement_push',{p_id:j.job_id,p_token:j.claim_token,p_status:status,p_provider_id:providerId});if(d?.job_id!==j.job_id||d.status!==status)throw Error();return reply(200,{job_id:j.job_id,status})}catch{return reply(503,{status:'receipt_unconfirmed'})}
});
