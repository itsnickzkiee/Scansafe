const {test}=require('node:test'),assert=require('node:assert/strict'),ts=require('typescript'),fs=require('node:fs'),path=require('node:path'),vm=require('node:vm');
const source=ts.transpileModule(fs.readFileSync(path.join(__dirname,'../../supabase/functions/scansafe-sms-dispatch/index.ts'),'utf8'),{compilerOptions:{target:ts.ScriptTarget.ES2022}}).outputText;
const fake={SUPABASE_URL:'https://fixture.invalid',SUPABASE_SERVICE_ROLE_KEY:'fixture-only',SEMAPHORE_API_KEY:'fixture-only',SEMAPHORE_SENDER_NAME:'ScanSafe',SCANSAFE_SMS_ENABLED:'true'};
function harness(overrides={},mode='ok'){
 let handler;const calls=[];const env={...fake,...overrides};
 const fetch=async(url,options)=>{calls.push([url,options]);
 if(url.endsWith('/auth/v1/user'))return Response.json({id:'fixture-admin'});
 if(url.endsWith('/claim_scansafe_sms'))return mode==='denied'?Response.json({}, {status:403}):Response.json({sms_id:1,status:'processing',claim_token:'fixture-token',number:'09000000000',message:'ScanSafe: Synthetic fixture only'});
 if(url==='https://api.semaphore.co/api/v4/messages'){if(mode==='timeout')throw Error('Fixture timeout');return Response.json([{message_id:1,status:'Queued'}])}
 if(url.endsWith('/finish_scansafe_sms')){const p=JSON.parse(options.body);return Response.json({sms_id:1,status:p.p_status})}
 throw Error('Unexpected fixture request')};
 vm.runInNewContext(source,{Deno:{env:{get:k=>env[k]},serve:fn=>handler=fn},fetch,Request,Response,URLSearchParams,AbortSignal});
 const invoke=async(body={sms_id:1,confirmed:true})=>handler(new Request('https://fixture.invalid/functions/v1/scansafe-sms-dispatch',{method:'POST',headers:{authorization:'Bearer fixture-user','Content-Type':'application/json'},body:JSON.stringify(body)}));
 return {calls,invoke}
}
test('disabled provider does not claim or contact external gateway',async()=>{const h=harness({SCANSAFE_SMS_ENABLED:'false'});assert.equal((await h.invoke()).status,503);assert.equal(h.calls.length,1)});
test('missing provider credential does not claim queued work',async()=>{const h=harness({SEMAPHORE_API_KEY:''});assert.equal((await h.invoke()).status,503);assert.equal(h.calls.length,1)});
test('denied database claim never contacts provider',async()=>{const h=harness({},'denied');assert.equal((await h.invoke()).status,409);assert.equal(h.calls.length,2)});
test('mock provider acceptance records provider queued, not delivery',async()=>{const h=harness();const r=await h.invoke();assert.equal(r.status,200);assert.equal((await r.json()).status,'provider_queued');assert.equal(h.calls.length,4);assert.equal(h.calls[2][1].body.get('number'),'09000000000');assert.equal(JSON.parse(h.calls[3][1].body).p_provider_id,'1')});
test('provider timeout records uncertain and never retries',async()=>{const h=harness({},'timeout');const r=await h.invoke();assert.equal((await r.json()).status,'uncertain');assert.equal(h.calls.filter(x=>x[0]==='https://api.semaphore.co/api/v4/messages').length,1)});

