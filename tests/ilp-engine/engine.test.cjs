'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {spawnSync}=require('node:child_process');
const path=require('node:path');
const {solveSmall}=require('../ilp-formulation/model.cjs');
const py=process.env.SCANSAFE_ILP_PYTHON||'python';
const engine=path.resolve(__dirname,'../../optimizer/ilp.py');
const h=(id,size,arrivals=size,accessible=false,extra={})=>({id,size,arrivals,accessible,eligible:true,reserved:0,...extra});
const s=(id,capacity,reserved=0,accessible=false,overflow=false,active=true)=>({id,capacity,reserved,accessible,overflow,active});
function run(households,spaces,timeLimitMs=3000){
 const snapshot={revision:'fixture-001',households,spaces};
 const p=spawnSync(py,[engine],{input:JSON.stringify({snapshot,timeLimitMs}),encoding:'utf8',timeout:40000});
 assert.ifError(p.error);
 assert.ok(p.stdout, p.stderr);
 const d=JSON.parse(p.stdout);
 assert.equal(p.status,d.status==='OPTIMAL'?0:2);
 return d;
}
function compare(hs,ss){
 const a=solveSmall(hs,ss),b=run(hs,ss);
 assert.equal(b.status,'OPTIMAL',JSON.stringify(b));
 assert.equal(b.revision,'fixture-001');
 assert.deepEqual(b.score,a.score);
 assert.deepEqual(b.placements,a.placements);
 return b;
}
test('packing counterexample and exact tie break',()=>compare([h('a',4),h('b',4),h('c',6),h('d',6)],[s('a',10),s('b',10)]));
test('partial arrivals reserve full household',()=>compare([h('a',5,3)],[s('a',3),s('b',5)]));
test('existing reservation fixed',()=>compare([h('a',5)],[s('a',8,4)]));
test('accessibility and inactive space',()=>compare([h('a',2,2,true)],[s('a',10),s('b',10,0,true,false,false)]));
test('scarcity priority',()=>compare([h('a',5),h('b',2,2,true)],[s('a',5,0,true)]));
test('accessibility preservation',()=>compare([h('a',2)],[s('a',5,0,true),s('b',5)]));
test('primary preference',()=>compare([h('a',2)],[s('a',5,0,false,true),s('b',5)]));
test('coverage ahead of overflow',()=>compare([h('a',4),h('b',6)],[s('a',6),s('b',4,0,false,true)]));
test('pair eligibility',()=>compare([h('a',2,2,false,{allowedSpaces:['b']})],[s('a',5),s('b',5)]));
test('never split',()=>compare([h('a',6)],[s('a',3),s('b',3)]));
test('empty demand and empty spaces',()=>{compare([],[]);compare([h('a',2)],[]);compare([],[s('a',2)]);});
test('invalid inputs fail closed',()=>{
 for(const [hs,ss] of [
 [[h('a',3,0)],[s('a',5)]],[[h('a',3,2,false,{reserved:3})],[s('a',5)]],
 [[h('a',3),h('a',3)],[s('a',5)]],[[h('a',3)],[s('a',5,6)]],
 [[h('a',3,2,false,{allowedSpaces:['missing']})],[s('a',5)]],
 [[h('a',3,2,false,{eligible:false})],[s('a',5)]],
 [[h('a',3,2,false,{name:'not permitted'})],[s('a',5)]]
 ]){const r=run(hs,ss);assert.equal(r.status,'INVALID_INPUT');assert.equal(r.autoCommitEligible,false);assert.equal(r.placements,undefined);}
});
test('expired budget returns no commit plan',()=>{
 const hs=Array.from({length:100},(_,i)=>h('h'+i,3));
 const ss=Array.from({length:22},(_,i)=>s('s'+i,20));
 const r=run(hs,ss,1);assert.equal(r.status,'UNKNOWN');assert.equal(r.autoCommitEligible,false);assert.equal(r.placements,undefined);
});
test('20 seeded synthetic scenarios match exact oracle',()=>{
 let seed=1402;
 const rand=n=>{seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed%n;};
 for(let k=0;k<20;k++){
 const ss=Array.from({length:1+rand(4)},(_,i)=>{const cap=1+rand(10);return s('s'+i,cap,rand(cap+1),!!rand(2),!!rand(2),rand(5)!==0);});
 const hs=Array.from({length:1+rand(7)},(_,i)=>{const n=1+rand(6);return h('h'+i,n,1+rand(n),!!rand(2));});
 compare(hs,ss);
 }
});