'use strict';
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict'),{performance}=require('node:perf_hooks'),os=require('node:os');
const algorithms=['First Fit','Best Fit','GBEAA'];
const eligible=(s,g)=>s.active&&((s.primary&&['hallway','corridor','other'].includes(s.type))||(!s.primary&&s.type==='overflow_room'))&&s.capacity-s.used>=g.size&&(!g.access||s.accessible);
const codeOrder=(a,b)=>a.code<b.code?-1:a.code>b.code?1:a.id-b.id;
function choose(spaces,g,algorithm){
 const c=spaces.filter(s=>eligible(s,g));
 const residual=s=>s.capacity-s.used-g.size;
 if(algorithm==='First Fit')return c.sort((a,b)=>a.id-b.id)[0];
 if(algorithm==='Best Fit')return c.sort((a,b)=>residual(a)-residual(b)||codeOrder(a,b))[0];
 if(algorithm==='GBEAA')return c.sort((a,b)=>Number(!a.primary)-Number(!b.primary)||residual(a)-residual(b)||(g.access?0:Number(a.accessible)-Number(b.accessible))||b.used-a.used||codeOrder(a,b))[0];
 throw Error('Unknown algorithm');
}
function simulate(dataset,algorithm){
 const spaces=dataset.spaces.map(s=>({...s})),groups=dataset.groups,initial=spaces.reduce((n,s)=>n+(s.active?s.used:0),0);
 const active=spaces.filter(s=>s.active&&((s.primary&&['hallway','corridor','other'].includes(s.type))||(!s.primary&&s.type==='overflow_room')));
 const capacity=active.reduce((n,s)=>n+s.capacity,0),initialEligible=active.reduce((n,s)=>n+s.used,0);
 let assigned=0,people=0,overflow=0,overflowPeople=0,accessDemand=0,accessAssigned=0,accessPeople=0,accessAssignedPeople=0,violations=0,unplacedWithAggregateFree=0;
 const placements=[];
 for(const g of groups){
  if(g.access){accessDemand++;accessPeople+=g.size}
  const s=choose(spaces,g,algorithm);
  if(!s){const free=active.filter(s=>!g.access||s.accessible).reduce((n,s)=>n+s.capacity-s.used,0);if(free>=g.size)unplacedWithAggregateFree++;placements.push({group:g.id,space:null});continue}
  if(!eligible(s,g))violations++;
  s.used+=g.size;assigned++;people+=g.size;
  if(!s.primary){overflow++;overflowPeople+=g.size}
  if(g.access){accessAssigned++;accessAssignedPeople+=g.size}
  placements.push({group:g.id,space:s.id});
 }
 for(const s of spaces)if(s.used<0||s.used>s.capacity)violations++;
 assert.equal(active.reduce((n,s)=>n+s.used,0),initialEligible+people);
 assert.equal(spaces.reduce((n,s)=>n+(s.active?s.used:0),0),initial+people);
 assert.equal(new Set(placements.map(p=>p.group)).size,groups.length);
 return {groups:groups.length,peopleDemand:groups.reduce((n,g)=>n+g.size,0),assigned,people,overflow,overflowPeople,accessDemand,accessAssigned,accessPeople,accessAssignedPeople,violations,unplacedWithAggregateFree,capacity,initialEligible,finalReserved:initialEligible+people,placements};
}
function rng(seed){let x=seed>>>0;return ()=>{x=(Math.imul(1664525,x)+1013904223)>>>0;return x/4294967296}}
function generate(scenario,seed){
 const r=rng(seed),int=(a,b)=>a+Math.floor(r()*(b-a+1));const scarce=scenario==='accessibility-scarce',frag=scenario==='fragmented',over=scenario==='overloaded';
 const spaces=Array.from({length:22},(_,i)=>{const primary=i<7,capacity=primary?int(20,40):int(6,20),accessible=scarce?i===2:((i===2||i===8||i===13)||r()<.1),used=frag?int(Math.floor(capacity*.45),Math.floor(capacity*.8)):int(0,Math.floor(capacity*.1));return {id:i+1,code:'S'+String(i+1).padStart(2,'0'),primary,type:primary?'hallway':'overflow_room',capacity,accessible,used,active:true}});
 const free=spaces.reduce((n,s)=>n+s.capacity-s.used,0),target=Math.ceil(free*(over?1.5:frag?1.05:scarce?1.1:.75));
 const groups=[];let demand=0;
 while(demand<target){const size=int(frag?3:1,frag?12:9);groups.push({id:groups.length+1,size,access:r()<(scarce?.35:.15)});demand+=size}
 return {scenario,seed,spaces,groups};
}
function allDatasets(){return ['normal','overloaded','accessibility-scarce','fragmented'].flatMap((scenario,i)=>Array.from({length:100},(_,j)=>generate(scenario,20261205+i*1000+j)))}
const metricKeys=['groups','peopleDemand','assigned','people','overflow','overflowPeople','accessDemand','accessAssigned','accessPeople','accessAssignedPeople','violations','unplacedWithAggregateFree','capacity','initialEligible','finalReserved'];
function summarize(rows){return ['normal','overloaded','accessibility-scarce','fragmented','ALL'].flatMap(scenario=>algorithms.map(algorithm=>{const selected=rows.filter(r=>r.algorithm===algorithm&&(scenario==='ALL'||r.scenario===scenario));const sums=Object.fromEntries(metricKeys.map(k=>[k,selected.reduce((n,r)=>n+r[k],0)]));const pct=(a,b)=>b?100*a/b:null;return {scenario,algorithm,trials:selected.length,...sums,householdSuccessPct:pct(sums.assigned,sums.groups),personSuccessPct:pct(sums.people,sums.peopleDemand),accessibleHouseholdSuccessPct:pct(sums.accessAssigned,sums.accessDemand),accessiblePersonSuccessPct:pct(sums.accessAssignedPeople,sums.accessPeople),capacityUtilizationPct:pct(sums.finalReserved,sums.capacity),overflowHouseholdPct:pct(sums.overflow,sums.assigned)}}))}
function csv(rows){const keys=Object.keys(rows[0]);return keys.join(',')+'\n'+rows.map(r=>keys.map(k=>'"'+String(r[k]??'').replaceAll('"','""')+'"').join(',')).join('\n')+'\n'}
function run(){
 const datasets=allDatasets(),rows=[];
 for(const d of datasets)for(const algorithm of algorithms){const {placements,...m}=simulate(d,algorithm);rows.push({scenario:d.scenario,seed:d.seed,algorithm,...m})}
 const summary=summarize(rows);
 for(const r of rows)assert.equal(r.violations,0);
 // All engines use the same JS implementation style, same cases and warm-up; timings include copy/filter/sort/metrics, not database latency.
 for(const a of algorithms)for(const d of datasets.slice(0,20))simulate(d,a);
 const samples=Object.fromEntries(algorithms.map(a=>[a,[]]));
 for(let round=0;round<7;round++){for(let offset=0;offset<algorithms.length;offset++){const a=algorithms[(round+offset)%algorithms.length],t=performance.now();for(const d of datasets)simulate(d,a);samples[a].push(performance.now()-t)}}
 const timings=algorithms.map(algorithm=>{const s=samples[algorithm].slice().sort((a,b)=>a-b);return {algorithm,rounds:s.length,datasetsPerRound:datasets.length,medianBatchMs:s[3],medianMsPerDataset:s[3]/datasets.length,minBatchMs:s[0],maxBatchMs:s.at(-1)}});
 const out=path.resolve(__dirname,'results');fs.mkdirSync(out,{recursive:true});
 const metadata={generatedAt:new Date().toISOString(),node:process.version,platform:process.platform,arch:process.arch,cpu:os.cpus()[0]?.model,logicalCpus:os.cpus().length,scenarioCount:datasets.length,sourceDefinitionMd5:{gbeaa_recommend_space:'b0477ae44b2ea19858bb1424a52fcd0f',scansafe_ops_gbeaa_base:'18f81439ce65628236c5b01989259857'},model:'Local placement-policy simulation, not live RPC execution. Inputs already eligible; group order is identical across algorithms.',baseline:'First Fit lowest space ID; global Best Fit least residual then code/ID; GBEAA exact tier/residual/accessibility/occupancy/code/ID comparator.'};
 fs.writeFileSync(path.join(out,'datasets.json'),JSON.stringify(datasets,null,2));
 fs.writeFileSync(path.join(out,'trial-results.csv'),csv(rows));
 fs.writeFileSync(path.join(out,'summary.csv'),csv(summary));
 fs.writeFileSync(path.join(out,'timings.csv'),csv(timings));
 fs.writeFileSync(path.join(out,'results.json'),JSON.stringify({metadata,summary,timings},null,2));
 console.log(JSON.stringify({metadata,summary:summary.map(r=>({scenario:r.scenario,algorithm:r.algorithm,households:r.householdSuccessPct,people:r.personSuccessPct,access:r.accessibleHouseholdSuccessPct,utilization:r.capacityUtilizationPct,overflow:r.overflowHouseholdPct,violations:r.violations})),timings},null,2));
}
module.exports={choose,eligible,simulate,generate,allDatasets,summarize,algorithms};if(require.main===module)run();

