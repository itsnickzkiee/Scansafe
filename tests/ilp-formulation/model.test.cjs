'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {solveSmall}=require('./model.cjs');
const h=(id,size,arrivals=size,accessible=false,extra={})=>({id,size,arrivals,accessible,eligible:true,reserved:0,...extra});
const s=(id,capacity,reserved=0,accessible=false,overflow=false,active=true)=>({id,capacity,reserved,accessible,overflow,active});
test('global packing: 4,4,6,6 fits two spaces of 10',()=>{
 const r=solveSmall([h('a',4),h('b',4),h('c',6),h('d',6)],[s('A',10),s('B',10)]);
 assert.equal(r.score[1],20);assert.equal(r.score[2],4);
 for(const id of ['A','B'])assert.equal(r.placements.filter(p=>p.space===id).reduce((n,p)=>n+({a:4,b:4,c:6,d:6}[p.household]),0),10);
});
test('full household demand, not actual arrival count, consumes capacity',()=>{
 const r=solveSmall([h('a',5,3)],[s('A',3),s('B',5)]);
 assert.equal(r.placements[0].space,'B');assert.equal(r.score[1],3);
});
test('preserve existing reservations',()=>{
 assert.equal(solveSmall([h('a',5)],[s('A',8,4)]).placements[0].space,null);
});
test('accessible need cannot enter unsuitable or inactive space',()=>{
 const r=solveSmall([h('a',2,2,true)],[s('A',10),s('B',10,0,true,false,false)]);
 assert.equal(r.placements[0].space,null);
});
test('accessible demand takes precedence under scarcity',()=>{
 const r=solveSmall([h('ordinary',5),h('needs',2,2,true)],[s('A',5,0,true)]);
 assert.deepEqual(r.placements.map(p=>p.space),[null,'A']);
});
test('protect accessible space on equal coverage',()=>{
 assert.equal(solveSmall([h('a',2)],[s('A',5,0,true),s('B',5)]).placements[0].space,'B');
});
test('prefer primary on equal coverage',()=>{
 assert.equal(solveSmall([h('a',2)],[s('A',5,0,false,true),s('B',5)]).placements[0].space,'B');
});
test('coverage outranks overflow in proposed policy',()=>{
 const r=solveSmall([h('a',4),h('b',6)],[s('A',6),s('B',4,0,false,true)]);
 assert.equal(r.score[1],10);assert.deepEqual(r.placements.map(p=>p.space),['B','A']);
});
test('space-specific eligibility is a hard constraint',()=>{
 assert.equal(solveSmall([h('a',2,2,false,{allowedSpaces:['B']})],[s('A',5),s('B',5)]).placements[0].space,'B');
});
test('never split a household across spaces',()=>{
 assert.equal(solveSmall([h('a',6)],[s('A',3),s('B',3)]).placements[0].space,null);
});
test('reject unconfirmed, existing reserved, duplicate or invalid snapshots',()=>{
 assert.throws(()=>solveSmall([h('a',3,0)],[s('A',5)]));
 assert.throws(()=>solveSmall([h('a',3,2,false,{reserved:3})],[s('A',5)]));
 assert.throws(()=>solveSmall([h('a',3),h('a',3)],[s('A',5)]));
 assert.throws(()=>solveSmall([h('a',3)],[s('A',5,6)]));
});
test('queue order and space id break exact ties',()=>{
 const r=solveSmall([h('first',2),h('second',2)],[s('B',2),s('A',2)]);
 assert.deepEqual(r.placements.map(p=>p.space),['A','B']);
 assert.deepEqual(solveSmall([h('first',2),h('second',2)],[s('A',2)]).placements.map(p=>p.space),['A',null]);
});