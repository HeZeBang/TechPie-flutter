import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
const require = createRequire(import.meta.url);
export const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const pagePath = path.join(root, 'src/pages/index/index.ux');
export const consent = JSON.stringify({ v: 1, accepted: true, policyVersion: '2026-12-07' });
export function fixture(options = {}) {
  let tick = 0, nextId = 0;
  const tasks = new Map(), reads = [], writes = [], sends = [], connections = [], routes = [];
  const values = new Map(Object.entries({ wearable_privacy_consent: consent, ...options.values }));
  const clock = {
    setTimeout(fn, ms = 0) { const id = ++nextId; tasks.set(id, { at: tick + ms, fn }); return id; },
    clearTimeout(id) { tasks.delete(id); },
    advance(ms) {
      const until = tick + ms; let steps = 0;
      while (true) {
        const next = [...tasks].filter(([, t]) => t.at <= until).sort((a,b) => a[1].at-b[1].at || a[0]-b[0])[0];
        if (!next) break;
        if (++steps > 1000) throw Error('Runaway timer');
        tasks.delete(next[0]); tick = next[1].at; next[1].fn();
      }
      tick = until;
    },
    pending() { return tasks.size; }
  };
  class PageDate extends Date { static now() { return Date.parse('2026-12-07T00:00:00Z') + tick; } }
  const storage = {
    get(args) {
      reads.push(args);
      if ((options.dropReads || []).includes(args.key)) return;
      const value = values.get(args.key) || '';
      clock.setTimeout(() => args.success(value), (options.readDelays || {})[args.key] || 0);
    },
    set(args) {
      writes.push(args);
      if ((options.dropWrites || []).includes(args.key)) return;
      clock.setTimeout(() => {
        if ((options.failWrites || []).includes(args.key)) { args.fail?.(); return; }
        values.set(args.key, args.value); args.success?.();
      }, options.writeDelay || 0);
    }
  };
  const system = {
    '@system.storage': storage, '@system.router': { back() { routes.push('back'); } },
    '@system.interconnect': { instance() {
      const c = { send(args) { sends.push(args.data); }, getReadyState(args) { args.success({status: options.connected === false ? 0 : 1}); } };
      connections.push(c); return c;
    } }
  };
  const systemRequire = name => {
    const key = name.replace('@app-module/system.', '@system.');
    if (!Object.hasOwn(system, key)) throw Error('Unexpected native API: ' + name);
    return system[key];
  };
  let source;
  if (process.env.WATCH_RPK) {
    // RPK extraction happens once in the test runner before synchronous VM setup.
    source = fs.readFileSync(process.env.WATCH_BUNDLE, 'utf8').replace('export default function', 'module.exports = function');
  } else {
    source = fs.readFileSync(pagePath, 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1]
      .replace(/^import (\w+) from '([^']+)'/gm, (_, name, spec) => 'const ' + name + ' = __system[' + JSON.stringify(spec) + ']')
      .replace('export default {', 'module.exports = {');
  }
  const module = { exports: {} };
  const pageRequire = createRequire(pagePath);
  vm.runInNewContext(source, {
    module, Date: PageDate, __system: system,
    require: spec => spec.startsWith('@system.') ? systemRequire(spec) : pageRequire(spec),
    $app_require$: systemRequire, setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout
  }, { filename: pagePath });
  let page = module.exports;
  if (process.env.WATCH_RPK) {
    const holder = {};
    page({ setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout, $app_require$: systemRequire }, {}, {}, holder, {});
    const out = {}; holder.entry(out); page = out.default;
  }
  Object.assign(page, page.private, page.data);
  page.onInit();
  if (!options.deferReady) page.onReady();
  clock.advance(options.cold ? 0 : 600);
  return {page,clock,reads,writes,sends,connections,values,routes};
}
