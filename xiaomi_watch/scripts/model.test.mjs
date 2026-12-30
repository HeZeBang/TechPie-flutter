import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { manifestFor } from './prepare-manifest.mjs';
const require=createRequire(import.meta.url), model=require('../src/common/data-model.js'), parts=require('../src/common/message-parts.js');
test('model validates calendar dates, row/text bounds and whitelists cached fields',()=>{
  assert.equal(model.day({date:'2026-02-30',courses:[]}),null);
  assert.equal(model.day({date:'2026-12-07',courses:[{n:'x'.repeat(513),s:'1',e:'2'}]}),null);
  assert.equal(model.day({date:'2026-12-07',courses:Array(65).fill({n:'x',s:'1',e:'2'})}),null);
  const value=model.day({date:'2026-12-07',privateKey:'never-cache',courses:[{n:'x',s:'1',e:'2',st:'injected',extra:'no'}]});
  assert.deepEqual(value,{t:'schedule.snap',date:'2026-12-07',courses:[{n:'x',s:'1',e:'2',loc:'',st:'upcoming'}]});
  assert.equal(model.week({days:Array(32).fill({date:'2026-12-07',courses:[]})}),null);
  assert.equal(model.week({days:[{date:'2026-12-07',courses:[]},{date:'2026-12-07',courses:[]}]}),null);
});
test('assignment contract accepts ten read-only records and rejects malformed/oversized records',()=>{
  assert.equal(model.assignments({items:[null]}),null); assert.equal(model.assignments({items:Array(11).fill({title:'x'})}),null);
  const a=model.assignments({items:[{title:'x',id:'discard',done:false}]});
  assert.deepEqual(a,{t:'assignments.snap',items:[{title:'x',course:'',kind:'',due:'',left:''}]});
});
test('chunk bounds, expiry, duplicate disagreement and missing first chunk fail closed',()=>{
  for(const msg of [{seq:0,total:65,data:'x'},{seq:-1,total:2,data:'x'},{seq:0,total:1,data:'x'.repeat(8193)},{seq:1,total:2,data:'x'}]) assert.equal(parts.collect({},msg,0),null);
  const s={}; assert.equal(parts.collect(s,{seq:0,total:2,data:'a'},0),null);
  assert.equal(parts.collect(s,{seq:1,total:2,data:'b'},10001),null);
  assert.equal(parts.collect({}, {seq:0,total:1,data:'ab',size:1},0),null);
  const q={}; parts.collect(q,{seq:0,total:3,data:'a'},0); parts.collect(q,{seq:1,total:3,data:'b'},1); parts.collect(q,{seq:1,total:3,data:'c'},2); assert.equal(q.total,0);
});
test('manifest follows sole product version, strips rc suffix, enforces identity and bounds',()=>{
  const t={package:'club.geekpie.techpie',config:{designWidth:192}};
  assert.equal(manifestFor('version: 1.2.3-rc.4+56',t).versionName,'1.2.3');
  assert.equal(manifestFor('version: 1.2.3+56',t).versionCode,56);
  for(const v of ['1.2.3','01.2.3+1','1.2.3+0','1.2.3+2100000001','1.2.3+3 # no']) assert.throws(()=>manifestFor('version: '+v,t));
  assert.throws(()=>manifestFor('version: 1.2.3+4',{package:'wrong',config:{designWidth:192}}));
});
