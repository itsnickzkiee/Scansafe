// Staging-only automatic SMS dispatch. No client input, no browser access, no retries.
const env=(key:string)=>Deno.env.get(key)??'';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const hex24=/^[a-f0-9]{24}$/i;
const secretFormat=/^[a-f0-9]{64}$/i;
const reply=(status:number,body:Record<string,unknown>)=>Response.json(body,{status,headers:{'Cache-Control':'no-store'}});
async function sameSecret(a:string,b:string){
 if(!secretFormat.test(a)||!secretFormat.test(b))return false;
 const [x,y]=await Promise.all([a,b].map(s=>crypto.subtle.digest('SHA-256',new TextEncoder().encode(s))));
 const left=new Uint8Array(x),right=new Uint8Array(y);let mismatch=0;
 for(let i=0;i<left.length;i++)mismatch|=left[i]^right[i];
 return mismatch===0;
}
function stageUrl(raw:string,expected:string){
 try{const a=new URL(raw),b=new URL(expected);return a.origin===b.origin&&a.protocol==='https:'&&/^[a-z0-9]{20}\.supabase\.co$/.test(a.hostname)&&a.hostname!=='qsqcicxryimijulkcgkq.supabase.co'&&[a,b].every(u=>u.pathname==='/'&&!u.username&&!u.password&&!u.search&&!u.hash)?a.origin:null}catch{return null}
}
Deno.serve(async(req)=>{
 if(req.method!=='POST')return reply(405,{error:'POST required'});
 if(!await sameSecret(req.headers.get('x-scansafe-worker-secret')??'',env('SCANSAFE_SMS_WORKER_SECRET')))return reply(403,{error:'Worker authentication required'});
 if(env('SCANSAFE_AUTO_SMS_ENABLED')!=='true'||env('SCANSAFE_TEXTBEE_ENABLED')!=='true')return reply(503,{error:'Automatic SMS disabled. No job claimed.'});
 const url=stageUrl(env('SUPABASE_URL'),env('SCANSAFE_SMS_STAGE_URL')),key=env('SUPABASE_SERVICE_ROLE_KEY'),actor=env('SCANSAFE_SMS_SUPERVISOR_ID'),api=env('TEXTBEE_API_KEY'),device=env('TEXTBEE_DEVICE_ID');
 if(!url||!key||!uuid.test(actor)||!api||!hex24.test(device))return reply(503,{error:'Staging configuration incomplete. No job claimed.'});
 // Only an empty JSON object is accepted. Never accept a recipient or custom body from callers.
 if(Number(req.headers.get('content-length')??0)>128)return reply(400,{error:'Invalid worker request'});
 try{const body=await req.text();if(body.length>128||!body)return reply(400,{error:'Invalid worker request'});const d=JSON.parse(body);if(!d||Array.isArray(d)||typeof d!=='object'||Object.keys(d).length)return reply(400,{error:'Invalid worker request'})}catch{return reply(400,{error:'Invalid worker request'})}
 async function rpc(name:string,body:Record<string,unknown>){
  const r=await fetch(url+'/rest/v1/rpc/'+name,{method:'POST',redirect:'error',headers:{apikey:key,authorization:'Bearer '+key,'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(8000)});
  if(!r.ok)throw Error('Database request rejected');return r.json();
 }
 let claim:any;
 try{claim=await rpc('stage_claim_next_scansafe_textbee',{p_actor:actor})}catch{return reply(503,{error:'Claim not confirmed. No provider request.'})}
 if(['empty','paused','rate_limited','budget_exhausted','review_required'].includes(claim?.status))return reply(200,{status:claim.status});
 const id=claim?.sms_id;
 if(!Number.isSafeInteger(id)||id<=0)return reply(500,{error:'Invalid claim. Review queue.'});
 if(claim.status==='cancelled')return reply(200,{job_id:id,status:'cancelled'});
 if(claim.status!=='processing'||typeof claim.claim_token!=='string'||!uuid.test(claim.claim_token)||typeof claim.number!=='string'||!/^09[0-9]{9}$/.test(claim.number)||typeof claim.message!=='string'||!claim.message.startsWith('ScanSafe:')||claim.message.length>160||!/^[\x20-\x7e]+$/.test(claim.message))return reply(500,{job_id:id,error:'Invalid claim. No send; review queue.'});
 let status='uncertain',providerId:string|null=null;
 try{
  const r=await fetch('https://api.textbee.dev/api/v1/gateway/send-sms',{method:'POST',redirect:'error',headers:{'x-api-key':api,'Idempotency-Key':'scansafe-'+claim.claim_token,'Content-Type':'application/json'},body:JSON.stringify({deviceId:device,recipients:['+63'+claim.number.slice(1)],message:claim.message}),signal:AbortSignal.timeout(15000)});
  if(r.ok){const d=await r.json();if(d?.data?.success===true&&d.data.recipientCount===1&&typeof d.data.smsBatchId==='string'&&hex24.test(d.data.smsBatchId)){status='provider_queued';providerId=d.data.smsBatchId}}
 }catch{/* Uncertain provider outcome: do not retry or switch provider. */}
 try{const receipt=await rpc('finish_scansafe_textbee',{p_id:id,p_token:claim.claim_token,p_status:status,p_provider_id:providerId});if(receipt?.sms_id!==id||receipt.status!==status)throw Error('Receipt mismatch');return reply(200,{job_id:id,status})}catch{return reply(503,{job_id:id,error:'Outcome not recorded. Do not resend; reconcile provider receipt.'})}
});
