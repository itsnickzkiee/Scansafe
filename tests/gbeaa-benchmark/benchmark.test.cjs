'use strict';
const {test}=require('node:test'),assert=require('node:assert/strict'),{choose,simulate,generate,allDatasets,algorithms}=require('./benchmark.cjs');
const s=(id,capacity,primary=true,accessible=false,used=0,active=true)=>({id,code:'S'+id,capacity,primary,accessible,used,active,type:primary?'hallway':'overflow_room'});
const g=(size,access=false,id=1)=>({id,size,access});
test('GBEAA gives fitting primary space precedence over tighter overflow',()=>{const spaces=[s(1,10),s(2,4,false)];assert.equal(choose(spaces,g(4),'GBEAA').id,1);assert.equal(choose(spaces,g(4),'Best Fit').id,2)});
test('GBEAA applies least residual within tier',()=>assert.equal(choose([s(1,10),s(2,5)],g(4),'GBEAA').id,2));
test('GBEAA preserves accessible space on equal residual for ordinary household',()=>assert.equal(choose([s(1,5,true,true),s(2,5)],g(4),'GBEAA').id,2));
test('GBEAA occupancy descending then code and id resolve equal fit',()=>{assert.equal(choose([s(1,5),s(2,10,true,false,5)],g(4),'GBEAA').id,2);assert.equal(choose([s(2,5),s(1,5)],g(4),'GBEAA').id,1)});
test('all engines refuse inactive, invalid type, inaccessible and insufficient spaces',()=>{for(const a of algorithms)assert.equal(choose([s(1,100,true,true,0,false),s(2,100,true,false),s(3,3,true,true),{...s(4,100,true,true),type:'overflow_room'}],g(4,true),a),undefined)});
test('GBEAA uses accessible overflow when no accessible primary fits',()=>assert.equal(choose([s(1,10),s(2,5,false,true)],g(4,true),'GBEAA').id,2));
test('aggregate free capacity cannot justify splitting a household',()=>{for(const a of algorithms){const d={spaces:[s(1,3),s(2,3)],groups:[g(5)]};const r=simulate(d,a);assert.equal(r.assigned,0);assert.equal(r.unplacedWithAggregateFree,1)}});
test('seeded datasets deterministic, inputs unmodified and same demand across engines',()=>{const d=generate('fragmented',7),before=JSON.stringify(d);assert.deepEqual(d,generate('fragmented',7));const results=algorithms.map(a=>simulate(d,a));assert.equal(JSON.stringify(d),before);assert.equal(new Set(results.map(r=>r.peopleDemand)).size,1);assert.equal(allDatasets().length,400)});
test('GBEAA is a greedy heuristic, not guaranteed optimal',()=>{const d={spaces:[s(1,5),s(2,4,false)],groups:[g(4,false,1),g(5,false,2)]};assert.equal(simulate(d,'GBEAA').people,4);assert.equal(simulate(d,'Best Fit').people,9)});

