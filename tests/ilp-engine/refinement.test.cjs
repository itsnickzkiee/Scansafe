'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {spawnSync}=require('node:child_process');
const path=require('node:path');
const {solveSmall}=require('../ilp-formulation/model.cjs');
const h=(id,size,arrivals=size,accessible=false,extra={})=>({id,size,arrivals,accessible,eligible:true,reserved:0,...extra});
const s=(id,capacity,reserved=0,accessible=false,overflow=false,active=true)=>({id,capacity,reserved,accessible,overflow,active});
test('refined solver preserves exact oracle and fail-closed results in one Python process',()=>{
 const cases=[
 [[h('a',4),h('b',4),h('c',6),h('d',6)],[s('a',10),s('b',10)]],
 [[h('a',5,3)],[s('a',3),s('b',5)]],[[h('a',5)],[s('a',8,4)]],
 [[h('a',2,2,true)],[s('a',10),s('b',10,0,true,false,false)]],
 [[h('a',5),h('b',2,2,true)],[s('a',5,0,true)]],
 [[h('a',2)],[s('a',5,0,true),s('b',5)]],
 [[h('a',2)],[s('a',5,0,false,true),s('b',5)]],
 [[h('a',4),h('b',6)],[s('a',6),s('b',4,0,false,true)]],
 [[h('a',2,2,false,{allowedSpaces:['b']})],[s('a',5),s('b',5)]],
 [[h('a',6)],[s('a',3),s('b',3)]],[[],[]],[[h('a',2)],[]],[[],[s('a',2)]]
 ];
 let seed=1402;
 const rand=n=>{seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed%n;};
 for(let k=0;k<20;k++){
  const ss=Array.from({length:1+rand(4)},(_,i)=>{const cap=1+rand(10);return s('s'+i,cap,rand(cap+1),!!rand(2),!!rand(2),rand(5)!==0);});
  const hs=Array.from({length:1+rand(7)},(_,i)=>{const n=1+rand(6);return h('h'+i,n,1+rand(n),!!rand(2));});
  cases.push([hs,ss]);
 }
 const valid=cases.map(([households,spaces])=>({snapshot:{revision:'test',households,spaces},timeLimitMs:3000}));
 const invalid=[
 [[h('a',3,0)],[s('a',5)]],[[h('a',3,2,false,{reserved:3})],[s('a',5)]],
 [[h('a',3),h('a',3)],[s('a',5)]],[[h('a',3)],[s('a',5,6)]],
 [[h('a',3,2,false,{allowedSpaces:['missing']})],[s('a',5)]],
 [[h('a',3,2,false,{eligible:false})],[s('a',5)]],[[h('a',3,2,false,{name:'not permitted'})],[s('a',5)]]
 ].map(([households,spaces])=>({snapshot:{revision:'test',households,spaces},timeLimitMs:3000}));
 const deadline={snapshot:{revision:'test',households:Array.from({length:100},(_,i)=>h('h'+i,3)),spaces:Array.from({length:22},(_,i)=>s('s'+i,20))},timeLimitMs:1};
 const python='import sys,json; from ilp import solve; print(json.dumps([solve(x["snapshot"],x["timeLimitMs"]) for x in json.load(sys.stdin)]))';
 const p=spawnSync(process.env.SCANSAFE_ILP_PYTHON||'python',['-c',python],{cwd:path.resolve(__dirname,'../../optimizer'),input:JSON.stringify([...valid,...invalid,deadline]),encoding:'utf8',timeout:40000});
 assert.ifError(p.error);assert.equal(p.status,0,p.stderr);
 const results=JSON.parse(p.stdout);
 assert.equal(results.length,valid.length+invalid.length+1);
 cases.forEach(([hs,ss],i)=>{const r=results[i],o=solveSmall(hs,ss);assert.equal(r.status,'OPTIMAL',JSON.stringify(r));assert.deepEqual(r.score,o.score);assert.deepEqual(r.placements,o.placements);});
 results.slice(valid.length,-1).forEach(r=>{assert.equal(r.status,'INVALID_INPUT');assert.equal(r.autoCommitEligible,false);assert.equal(r.placements,undefined);});
 const last=results.at(-1);assert.equal(last.status,'UNKNOWN');assert.equal(last.autoCommitEligible,false);assert.equal(last.placements,undefined);
 console.log('33 exact oracle comparisons, 7 invalid snapshots and 1 deadline case passed');
});