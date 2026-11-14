// Tests for the dashboard's JavaScript: prices, bill periods, budget, idle cost, hour-of-day
// totals, rendering and the settings dialog. Runs the page's own <script> in Node with a tiny
// fake DOM and fake logger data, so no browser or running logger is needed:
//
//   node tests/dashboard.test.mjs

import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';

const htmlPath = fileURLToPath(new URL('../dashboard.html', import.meta.url));
const src = fs.readFileSync(htmlPath, 'utf8').match(/<script>([\s\S]*)<\/script>/)[1];

// ---- fake DOM: every element accepts whatever the page does to it ----
const els = new Map();
const mk = () => ({
  innerHTML: '', textContent: '', value: '', hidden: false, style: {}, dataset: {}, className: '', disabled: false,
  clientWidth: 800, offsetWidth: 100, open: false,
  querySelector: () => mk(), querySelectorAll: () => [], addEventListener() {}, setAttribute() {}, appendChild() {},
  showModal() { this.open = true; }, close() { this.open = false; }, getBoundingClientRect: () => ({ left: 0 }),
});
const document = { getElementById: id => { if (!els.has(id)) els.set(id, mk()); return els.get(id); }, createElement: mk };
const E = id => document.getElementById(id);
const text = id => E(id).innerHTML.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();

// ---- fake logger data ----
const pad = n => String(n).padStart(2, '0');
const key = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const today = new Date();
const todayKey = key(today);
const config = {
  sampleSeconds: 5, cpuIdleWatts: 25, cpuMaxWatts: 88, otherWatts: 40, psuEfficiency: 0.88,
  monitorWatts: 25, idleMinutes: 10, idleTimerOk: true, currency: 'Rs ',
  prices: [{ from: '', rate: 8 }], billCycleStart: '', billCycleMonths: 1, budget: 0, co2KgPerKWh: 0.7,
};
const live = {
  now: { t: Date.now(), cpuW: 40, gpuW: 30, monW: 25, wallW: 150, cpuUtil: 20, gpuOk: true, idle: true, idleSec: 900 },
  config,
  history: { t: [Date.now() - 5000, Date.now()], cpu: [40, 40], gpu: [30, 30], wall: [150, 150] },
  // [date, onHours, cpuKWh, gpuKWh, wallKWh, idleHours, idleKWh, monitorKWh]
  days: [['2020-01-15', 2, 0.1, 0.1, 0.4, 0.5, 0.1, 0], [todayKey, 4, 0.2, 0.3, 1.0, 1.5, 0.25, 0.05]],
  // [date, hour, wallKWh]
  hours: [[todayKey, 9, 0.4], [todayKey, 21, 0.6], ['2020-01-15', 9, 0.4]],
};

let posted = null;
const fakeFetch = async (url, opts = {}) => {
  if (url === '/api/live') return { ok: true, json: async () => structuredClone(live) };
  if (url === '/api/settings') { posted = JSON.parse(opts.body); return { ok: true, json: async () => ({ ok: true }) }; }
  return { ok: false, status: 404, json: async () => ({}) };
};

const ctx = vm.createContext({
  document, window: { addEventListener() {} }, setTimeout() {}, setInterval() {}, console,
  fetch: fakeFetch, Date, Math, Map, JSON, Number, String, Array, isFinite, parseFloat,
});
vm.runInContext(src, ctx);
const run = code => vm.runInContext(code, ctx);
await run('refresh()');

let passed = 0;
async function test(name, fn) {
  try { await fn(); passed++; } catch (e) { console.error('FAIL: ' + name + '\n  ' + e.message); process.exitCode = 1; }
}

// ---- prices ----
await test('price history: each day uses its own price', () => {
  run("data.config.prices = [{from:'',rate:8},{from:'2026-11-01',rate:9.5}]");
  assert.equal(run("rateFor('2020-01-01')"), 8);
  assert.equal(run("rateFor('2026-10-31')"), 8);
  assert.equal(run("rateFor('2026-11-01')"), 9.5);
  run("data.config.prices = [{from:'',rate:8}]");
});
await test('no price means no cost', () => {
  run('data.config.prices = []');
  assert.equal(run("money('2026-11-01', 1)"), null);
  run("data.config.prices = [{from:'',rate:8}]");
});

// ---- bill periods ----
await test('calendar months', () => {
  assert.equal(run("cycleLabel(cycleOf(new Date(2026,10,15)))"), 'Nov 2026');
  assert.equal(run('cycleOf(new Date(2026,10,15)).days'), 30);
});
await test('custom start day, short months and leap years', () => {
  run("data.config.billCycleStart = '2026-01-31'");
  assert.equal(run('dateKey(cycleOf(new Date(2026,1,28)).start)'), '2026-02-28');
  assert.equal(run('dateKey(cycleOf(new Date(2026,2,1)).start)'), '2026-02-28');
  assert.equal(run('dateKey(cycleOf(new Date(2026,2,31)).start)'), '2026-03-31');
  assert.equal(run('dateKey(cycleOf(new Date(2028,1,29)).start)'), '2028-02-29');
  run("data.config.billCycleStart = ''");
});
await test('two-month periods', () => {
  run("data.config.billCycleStart = '2026-12-12'; data.config.billCycleMonths = 2");
  assert.equal(run('cycleLabel(cycleOf(new Date(2027,0,5)))'), '12 Dec 2026 – 11 Feb 2027');
  assert.equal(run('cycleLabel(cycleOf(new Date(2026,10,15)))'), '12 Oct – 11 Dec 2026');
  run("data.config.billCycleStart = ''; data.config.billCycleMonths = 1");
});

// ---- totals, idle cost, CO2 ----
await test('period totals include idle time and idle cost', () => {
  const t = run('cycleTotals().get(cycleIndex(new Date()))');
  assert.equal(t.wall, 1.0);
  assert.equal(t.cost, 8);
  assert.equal(t.idleH, 1.5);
  assert.equal(t.idleCost, 2);
  assert.equal(t.mon, 0.05);
});
await test('CO2 only when a factor is set', () => {
  assert.equal(run('co2(2)'), 1.4);
  run('data.config.co2KgPerKWh = 0');
  assert.equal(run('co2(2)'), null);
  run('data.config.co2KgPerKWh = 0.7');
});

// ---- budget ----
await test('budget states', () => {
  run('data.config.budget = 100');
  assert.match(run('budgetHtml(20, 80)'), /status-word ok/);
  assert.match(run('budgetHtml(20, 150)'), /status-word warn/);
  assert.match(run('budgetHtml(120, 150)'), /status-word over/);
  assert.match(run('budgetHtml(20, null)'), /On track/);
  run('data.config.budget = 0');
  assert.match(run('budgetHtml(20, 80)'), /No budget set/);
});

// ---- rendering ----
await test('everything renders, bill card shows cost, idle and CO2', () => {
  run('data.config.budget = 50; render()');
  const bill = text('bill-body');
  assert.match(bill, /Rs 8\.00/);
  assert.match(bill, /While idle/);
  assert.match(bill, /Rs 2\.00/);
  assert.match(bill, /kg CO₂/);
  assert.match(bill, /Budget Rs 50\.00/);
  assert.match(E('now-sub').textContent, /idle for 15 m/);
  assert.equal(E('leg-mon').hidden, false);
});
await test('hour-of-day chart only counts the current period', () => {
  run('renderHours()');
  assert.doesNotMatch(E('hours-chart').querySelector('svg').innerHTML || '', /No hourly data/);
  assert.match(E('hours-sub').textContent, new RegExp(run('cycleLabel(cycleOf(new Date()))')));
});
await test('no price: bill card asks for one', () => {
  run('data.config.prices = []; render()');
  assert.match(E('bill-body').innerHTML, /Set price/);
  run("data.config.prices = [{from:'',rate:8}]");
});
await test('currency is escaped in HTML', () => {
  run("data.config.currency = '<b>'; render()");
  assert.doesNotMatch(E('bill-body').innerHTML, /<b>\d/);
  run("data.config.currency = 'Rs '");
});

// ---- settings dialog ----
await test('first price has no date, later ones do', () => {
  run("data.config.prices = [{from:'',rate:8}]; openSettings()");
  assert.equal(E('settings').open, true);
  E('s-new-rate').value = '9'; E('s-new-from').value = '2027-04-01';
  run('addPrice()');
  assert.equal(run('JSON.stringify(draftPrices)'), '[{"from":"","rate":8},{"from":"2027-04-01","rate":9}]');
  run('draftPrices = []');
  E('s-new-rate').value = '7'; E('s-new-from').value = '2027-01-01';
  run('addPrice()');
  assert.equal(run('JSON.stringify(draftPrices)'), '[{"from":"","rate":7}]');
});
await test('bad price is refused with a message', () => {
  E('s-new-rate').value = 'abc';
  assert.equal(run('addPrice()'), false);
  assert.match(E('s-error').textContent, /number/);
});
await test('save sends every setting; a typed price counts without pressing Add', async () => {
  run("data.config.prices = []; openSettings()");
  E('s-currency').value = 'Rs '; E('s-new-rate').value = '8';
  E('s-months').value = '2'; E('s-start').value = '2026-10-31';
  E('s-budget').value = '500'; E('s-idle').value = ''; E('s-monitor').value = '30'; E('s-co2').value = '0.7';
  await run('saveSettings({ preventDefault() {} })');
  assert.deepEqual(posted, {
    currency: 'Rs ', prices: [{ from: '', rate: 8 }], billCycleStart: '2026-10-31', billCycleMonths: 2,
    budget: 500, idleMinutes: 10, monitorWatts: 30, co2KgPerKWh: 0.7,
  });
  assert.equal(E('settings').open, false);
});

console.log(`${passed} passed, ${process.exitCode ? 'some' : 0} failed`);
