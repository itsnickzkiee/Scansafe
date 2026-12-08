// Server-only SMS dispatcher. One administrator-confirmed job per request.
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Cache-Control":"no-store"};
const reply=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers:{...cors,"Content-Type":"application/json"}});
const env=(n:string)=>Deno.env.get(n)?.trim()??"";
const validId=(v:unknown):v is number=>typeof v==="number"&&Number.isSafeInteger(v)&&v>0;
const outcome:Record<string,string>={queued:"provider_queued",pending:"provider_pending",sent:"network_sent",failed:"failed",refunded:"refunded"};
Deno.serve(async(req)=>{
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers:cors});
 if(req.method!=="POST")return reply(405,{error:"POST required"});
 const url=env("SUPABASE_URL"),key=env("SUPABASE_SERVICE_ROLE_KEY"),token=req.headers.get("authorization")??"";
 if(!url||!key)return reply(503,{error:"Server configuration unavailable"});
 if(!/^Bearer [^ ]+$/.test(token))return reply(401,{error:"Sign in required"});
 let uid:string;
 try{
  const userResponse=await fetch(url+"/auth/v1/user",{headers:{apikey:key,authorization:token},signal:AbortSignal.timeout(8000)});
  if(!userResponse.ok)return reply(401,{error:"Invalid session"});
  uid=(await userResponse.json()).id;
  if(typeof uid!=="string"||!uid)return reply(401,{error:"Invalid session"});
 }catch{return reply(503,{error:"Session verification unavailable"})}
 let input;
 try{input=await req.json()}catch{return reply(400,{error:"Invalid request"})}
 if(!validId(input?.sms_id)||input?.confirmed!==true)return reply(400,{error:"Confirm one queued SMS before sending"});
 const apiKey=env("SEMAPHORE_API_KEY"),sender=env("SEMAPHORE_SENDER_NAME");
 // Fail closed before claiming any queued job if activation/secrets are missing.
 if(env("SCANSAFE_SMS_ENABLED")!=="true"||!apiKey||!/^[A-Za-z0-9]{1,11}$/.test(sender))return reply(503,{error:"SMS provider is not enabled or configured. No SMS attempted."});
 async function rpc(name:string,body:Record<string,unknown>){
  const r=await fetch(url+"/rest/v1/rpc/"+name,{method:"POST",headers:{apikey:key,authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
  if(!r.ok)throw Error("Database rejected SMS operation");
  return r.json();
 }
 let claim;
 try{claim=await rpc("claim_scansafe_sms",{p_id:input.sms_id,p_actor:uid})}catch{return reply(409,{error:"SMS not claimed. Only an administrator can dispatch an eligible queued job. Refresh first."})}
 if(claim?.status==="cancelled")return reply(200,{sms_id:input.sms_id,status:"cancelled"});
 if(claim?.status!=="processing"||claim.sms_id!==input.sms_id||typeof claim.claim_token!=="string"||!/^09[0-9]{9}$/.test(claim.number)||typeof claim.message!=="string"||claim.message.length>160)return reply(500,{error:"Claim not confirmed. Do not resend."});
 let status="uncertain",providerId:string|null=null;
 try{
  const provider=await fetch("https://api.semaphore.co/api/v4/messages",{method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams({apikey:apiKey,number:claim.number,message:claim.message,sendername:sender}),signal:AbortSignal.timeout(15000)});
  if(provider.ok){
   const body=await provider.json();
   if(Array.isArray(body)&&body.length===1){
    const receipt=body[0],id=String(receipt?.message_id??""),state=String(receipt?.status??"").toLowerCase();
    if(/^[0-9]{1,30}$/.test(id)){providerId=id;status=outcome[state]??"uncertain"}
   }
  }
 }catch{/* Never retry automatically after uncertain provider acceptance. */}
 try{
  const result=await rpc("finish_scansafe_sms",{p_id:input.sms_id,p_token:claim.claim_token,p_status:status,p_provider_id:providerId});
  if(result.sms_id!==input.sms_id||result.status!==status)throw Error("Receipt mismatch");
  return reply(200,{sms_id:input.sms_id,status});
 }catch{return reply(503,{error:"SMS outcome not recorded. Check provider records; do not retry automatically."})}
});
