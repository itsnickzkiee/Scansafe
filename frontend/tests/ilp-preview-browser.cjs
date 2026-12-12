const fs=require('node:fs'),os=require('node:os'),path=require('node:path'),{spawn}=require('node:child_process'),assert=require('node:assert/strict');
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 const {createServer}=await import('vite');
 const server=await createServer({server:{host:'127.0.0.1',port:0,strictPort:true,open:false}});
 const profile=fs.mkdtempSync(path.join(os.tmpdir(),'scansafe-ilp-ui-'));
 const chrome=path.join(process.env.ProgramFiles,'Google/Chrome/Application/chrome.exe');
 let proc,socket;
 try{
  await server.listen();
  const port=server.httpServer.address().port;
  proc=spawn(chrome,['--headless=new','--disable-gpu','--no-first-run','--no-default-browser-check','--remote-debugging-port=0','--user-data-dir='+profile,'about:blank'],{stdio:'ignore'});
  const portFile=path.join(profile,'DevToolsActivePort');
  for(let i=0;i<80&&!fs.existsSync(portFile);i++)await sleep(100);
  const dp=Number(fs.readFileSync(portFile,'utf8').split(/\r?\n/)[0]);
  const targets=await (await fetch('http://127.0.0.1:'+dp+'/json/list')).json();
  socket=new WebSocket(targets.find(t=>t.type==='page').webSocketDebuggerUrl);
  await new Promise((r,j)=>{socket.onopen=r;socket.onerror=j});
  let id=0;const pending=new Map();
  socket.onmessage=e=>{const m=JSON.parse(e.data);if(m.id&&pending.has(m.id)){const [r,j]=pending.get(m.id);pending.delete(m.id);m.error?j(m.error):r(m.result)}};
  const send=(method,params={})=>new Promise((r,j)=>{const n=++id;pending.set(n,[r,j]);socket.send(JSON.stringify({id:n,method,params}));setTimeout(()=>{if(pending.delete(n))j(Error(method+' timeout'))},8000).unref()});
  const evalJs=async expression=>{const r=await send('Runtime.evaluate',{expression,returnByValue:true});if(r.exceptionDetails)throw Error('Browser evaluation failed');return r.result.value};
  await send('Page.enable');
  await send('Page.addScriptToEvaluateOnNewDocument',{source:'window.confirm=()=>true; window.fetch=()=>Promise.reject(new Error("Network blocked by fixture"));'});
  // The preview never needs fetch. Module assets still load normally.
  await send('Emulation.setDeviceMetricsOverride',{width:1280,height:900,deviceScaleFactor:1,mobile:false});
  await send('Page.navigate',{url:'http://127.0.0.1:'+port+'/ilp-preview.html'});
  let count=0;
  async function check(name,action,predicate){
   if(action)await evalJs(action);
   let ok=false;
   for(let i=0;i<60;i++){try{ok=await evalJs(predicate)}catch{}if(ok)break;await sleep(150)}
   assert.ok(ok,name);console.log('PASS '+name);count++;
  }
  const select=(index,value)=>'(()=>{const e=document.querySelectorAll("select")['+index+'];e.value='+JSON.stringify(value)+';e.dispatchEvent(new Event("change",{bubbles:true}))})()';
  const choose='Array.from(document.querySelectorAll(".ilp-members input")).slice(0,3).forEach(e=>e.click())';
  const submit='document.querySelector(".ilp-primary").click()';
  const refresh='document.querySelector(".ilp-secondary").click()';
  await check('admin preview loads',null,'!!document.querySelector(".ilp-admin")&&document.body.innerText.includes("Simulation only.")');
  await check('no confirmation before selection',null,'document.querySelector(".ilp-primary").disabled&&document.body.innerText.includes("No space assigned yet")');
  await check('three selected does not mark presence',choose,'document.querySelector(".ilp-primary").textContent.includes("3 arrival")&&document.querySelectorAll(".ilp-members input:checked").length===3&&document.querySelector(".ilp-counts div:nth-child(3) strong").textContent==="0"');
  await check('confirmed result after loading',submit,'document.querySelector(".ilp-status.confirmed")&&document.body.innerText.includes("Fixture Hallway A1")&&document.querySelector(".ilp-counts div:nth-child(3) strong").textContent==="3"&&document.querySelector(".ilp-result .ilp-counts div:nth-child(2) strong").textContent==="5"');
  await check('second allocation disabled',null,'document.querySelector(".ilp-primary").disabled');
  await send('Emulation.setDeviceMetricsOverride',{width:390,height:844,deviceScaleFactor:1,mobile:true});
  await check('staff layout fits phone',select(0,'staff'),'!!document.querySelector(".ilp-staff")&&document.documentElement.scrollWidth<=390');
  for(const [scenario,expected] of [['no-space','No suitable whole-household space'],['stale','Household or capacity changed'],['timeout','Optimization not confirmed'],['busy','Service busy'],['uncertain','Arrival outcome not confirmed']]){
   await check(scenario+' scenario ready',select(1,scenario),'document.querySelector(".ilp-primary").disabled&&document.body.innerText.includes("No space assigned yet")');
   await check(scenario+' select',choose,'!document.querySelector(".ilp-primary").disabled');
   await check(scenario+' safe result',submit,'document.querySelector("[role=alert]")?.textContent.includes('+JSON.stringify(expected)+')&&document.querySelector(".ilp-primary").disabled');
  }
  await check('uncertain committed result reconciled by refresh',refresh,'document.body.innerText.includes("Fixture Hallway A1")&&document.querySelector(".ilp-primary").disabled&&document.querySelector(".ilp-counts div:nth-child(3) strong").textContent==="3"');
  console.log('BROWSER_PASSED='+count);
 }finally{
  if(socket)socket.close();if(proc)proc.kill();await server.close();
  await sleep(500);try{fs.rmSync(profile,{recursive:true,force:true,maxRetries:3})}catch{}
 }
})().catch(e=>{console.error(e.message);process.exitCode=1});