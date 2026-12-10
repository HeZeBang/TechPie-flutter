import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fixture, root } from './page-fixture.mjs';
const require = createRequire(import.meta.url);
if (process.env.WATCH_RPK) {
  const JSZip = require('jszip');
  const zip = await JSZip.loadAsync(fs.readFileSync(process.env.WATCH_RPK));
  process.env.WATCH_BUNDLE = path.join(root, 'build', 'test-bundle.js');
  fs.mkdirSync(path.dirname(process.env.WATCH_BUNDLE), {recursive:true});
  fs.writeFileSync(process.env.WATCH_BUNDLE, await zip.file('pages/index/index.js').async('string'));
}
const week = p => ({t:'schedule.week', days:[{date:p.dateKey(0), courses:[{n:'数学',loc:'A101',s:'08:00',e:'09:40',st:'ongoing'}]},{date:p.dateKey(1),courses:[]}]});
test('privacy blocks native connection, business reads and sends before durable consent', () => {
  const f=fixture({values:{wearable_privacy_consent:''}});
  assert.equal(f.page.privacyAccepted,false); assert.equal(f.connections.length,0); assert.equal(f.reads.length,1);
  f.page.syncCurrent(); f.page.nextDay(); assert.equal(f.sends.length,0);
  f.page.acceptPrivacy(); assert.equal(f.connections.length,0);
  f.clock.advance(600); assert.equal(f.connections.length,1); assert.equal(f.sends[0].t,'schedule.req');
});
test('failed consent save never starts business', () => {
  const f=fixture({values:{wearable_privacy_consent:''},failWrites:['wearable_privacy_consent']});
  f.page.acceptPrivacy(); f.clock.advance(600); assert.equal(f.page.privacyAccepted,false); assert.equal(f.connections.length,0);
});
test('missing consent storage callbacks time out with a usable retry choice', () => {
  const f=fixture({dropReads:['wearable_privacy_consent'],dropWrites:['wearable_privacy_consent']});
  f.clock.advance(2100); assert.equal(f.page.privacyBusy,false);
  f.page.acceptPrivacy(); assert.equal(f.page.privacyBusy,true);
  f.clock.advance(2100); assert.equal(f.page.privacyBusy,false); assert.equal(f.connections.length,0);
});
test('warm cache loads without a network request on tab navigation; explicit sync still sends', () => {
  const f=fixture({values:{cache_assignments:JSON.stringify({at:Date.parse('2026-12-07T00:00:00Z'),msg:{t:'assignments.snap',items:[]}})}});
  f.page.enterPage(2); f.clock.advance(60); assert.equal(f.sends.filter(x=>x.t==='assignments.req').length,0);
  f.page.syncCurrent(); f.clock.advance(0); assert.equal(f.sends.at(-1).t,'assignments.req');
  assert.match(f.page.assignments[0].t2,/暂无/);
});
test('page readiness precedes deferred connection and initial sync', () => {
  const f=fixture({cold:true,deferReady:true}); f.clock.advance(500); assert.equal(f.connections.length,0);
  f.page.onReady(); f.clock.advance(59); assert.equal(f.connections.length,0);
  f.clock.advance(1); assert.equal(f.connections.length,1); assert.equal(f.sends.length,0);
  f.clock.advance(60); assert.equal(f.sends.length,1);
  assert.equal(JSON.stringify(f.sends[0]),JSON.stringify({t:'schedule.req',date:'2026-12-07',week:true}));
});
test('open events coalesce before the deferred sync turn', () => {
  const f=fixture({cold:true}); f.clock.advance(60);
  f.connections[0].onopen(); f.connections[0].onopen(); f.clock.advance(60); assert.equal(f.sends.length,1);
});
test('v1 day/week snapshots merge and preserve known-empty versus missing dates', () => {
  const f=fixture(),p=f.page; p.handleMessage(JSON.stringify(week(p)));
  assert.match(p.courses[0].t2,/数学/); assert.equal(p.courses[0].st,'ongoing');
  p.nextDay(); assert.match(p.courses[0].t2,/无课/);
  p.nextDay(); assert.match(p.courses[0].t2,/尚未同步/);
  p.handleMessage(JSON.stringify({t:'schedule.snap',date:p.dateKey(2),courses:[]})); assert.match(p.courses[0].t2,/无课/);
  f.clock.advance(0);
  assert.equal(JSON.parse(f.values.get('cache_schedule_week')).msg.days.length,3);
});
test('a fresh week cache cannot suppress a missing date; out-of-window requests use existing day endpoint', () => {
  const f=fixture(),p=f.page; p.applyWeek(week(p),false); f.clock.advance(0);
  const before=f.sends.length; p.dayOffset=2; p.requestSchedule(false); f.clock.advance(0);
  assert.equal(f.sends.length,before+1); assert.equal(f.sends.at(-1).week,true);
  p.dayOffset=7; p.requestSchedule(false); f.clock.advance(0);
  assert.equal(f.sends.at(-1).week,false); assert.equal(f.sends.at(-1).date,p.dateKey(7));
});
test('week formatting is limited to the visible day', () => {
  const f=fixture(),p=f.page; let count=0; const decorate=p.decorateCourses.bind(p);
  p.decorateCourses=rows=>{count+=rows.length;return decorate(rows);};
  p.applyWeek({days:Array.from({length:31},(_,i)=>({date:p.dateKey(i),courses:[{n:'公开课',s:'08:00',e:'09:00'}]}))},false);
  assert.equal(count,1); assert.equal(Object.keys(p.weekMap).length,1); p.nextDay(); assert.equal(count,2);
});
test('assignments use the phone v1 request and stay read-only', () => {
  const f=fixture(); f.page.enterPage(2); f.clock.advance(60); assert.equal(f.sends.at(-1).t,'assignments.req');
  f.page.handleMessage(JSON.stringify({t:'assignments.snap',items:[{title:'公开测试作业',course:'数学',due:'明天',left:'1天',kind:'ddl'}]}));
  assert.match(f.page.assignments[0].sub,/数学/); assert.equal(f.page.assignmentCount,1);
  assert.equal(typeof f.page.markComplete,'undefined');
});
test('valid legacy chunks reassemble and nested/foreign types cannot escape whitelist', () => {
  const f=fixture(),raw=JSON.stringify(week(f.page)),mid=Math.floor(raw.length/2);
  f.page.handleMessage(JSON.stringify({t:'schedule.week.chunk',seq:0,total:2,data:raw.slice(0,mid)}));
  f.page.handleMessage(JSON.stringify({t:'schedule.week.chunk',seq:1,total:2,data:raw.slice(mid)})); assert.equal(f.page.courseCount,1);
  const previous=f.page.courses;
  f.page.handleMessage(JSON.stringify({t:'schedule.week.chunk',seq:0,total:1,data:JSON.stringify({t:'assignments.snap',items:[]})}));
  f.page.handleMessage(JSON.stringify({t:'__proto__',seq:0,total:1,data:'bad'}));
  assert.equal(f.page.courses,previous); assert.equal(f.page.assignmentCount,0);
});
test('malformed input, oversized payload and payment messages are ignored', () => {
  const f=fixture(),p=f.page; const before=p.courses;
  for(const raw of ['{','null','[]','x'.repeat(131073),JSON.stringify({t:'schedule.week',days:[null]}),JSON.stringify({t:'offline.cred',privateKey:'public-test-only'}),JSON.stringify({t:'ecard.snap',png:'public-test-only'})]) p.handleMessage(raw);
  assert.equal(p.courses,before); assert.equal(f.writes.length,0);
});
test('live data wins over delayed cache callbacks', () => {
  const cached={at:Date.parse('2026-12-07T00:00:00Z'),msg:{t:'schedule.week',days:[]}};
  const f=fixture({cold:true,values:{cache_schedule_week:JSON.stringify(cached)},readDelays:{cache_schedule_week:1000}});
  f.clock.advance(120); f.page.handleMessage(JSON.stringify(week(f.page))); f.clock.advance(1200);
  assert.equal(f.page.courseCount,1); assert.equal(f.sends.length,0);
});
test('missing storage callback reaches bounded request and timer registry drains', () => {
  const f=fixture({dropReads:['cache_schedule_week']}); f.clock.advance(2100);
  assert.equal(f.sends.length,1); assert.equal(f.page.timers.length,0);
});
test('expired and future-dated caches are never presented', () => {
  for(const at of [0,Date.parse('2026-12-08T00:00:00Z')]) {
    const f=fixture({values:{cache_schedule_week:JSON.stringify({at,msg:{t:'schedule.week',days:[]}})}});
    assert.match(f.page.courses[0].t2,/尚未同步/); assert.equal(f.sends.length,1);
  }
});
test('hide cancels queued work and late cache/send results; show can resume', () => {
  const f=fixture({cold:true,readDelays:{cache_schedule_week:500}}); f.clock.advance(120);
  f.page.onHide(); f.clock.advance(2500); assert.equal(f.sends.length,0);
  f.page.handleMessage(JSON.stringify(week(f.page))); assert.equal(f.page.courseCount,0);
  f.page.onShow(); f.clock.advance(1000); assert.equal(f.sends.length,1);
});
test('destroy prevents pending consent/connection/cache callbacks from reviving page', () => {
  const f=fixture({cold:true}); f.page.onDestroy(); f.clock.advance(3000);
  assert.equal(f.connections.length,0); assert.equal(f.clock.pending(),0); assert.equal(f.page.timers.length,0);
});
test('ping replies without changing snapshots; swipe exit calls native router', () => {
  const f=fixture(); f.page.handleMessage('{"t":"ping"}'); assert.equal(f.sends.at(-1).t,'pong');
  f.page.onPageChange({index:0}); assert.equal(f.routes.length,1);
});
