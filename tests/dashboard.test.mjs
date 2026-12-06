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

// [game, start, end, hours, kWh], oldest first; 'Old Game' has been deleted since.
const iso = (d, hh, mm) => `${key(d)}T${pad(hh)}:${pad(mm)}:00`;
const daysAgo = n => new Date(today.getFullYear(), today.getMonth(), today.getDate() - n);
let gamesApi = {
  folders: [{ path: 'C:\\Games', found: true }, { path: 'E:\\Games', found: false }],
  installed: ['Racer', 'Ghost <b>', 'New Game'],
  playing: [],
  sessions: [
    ['Old Game', '2020-01-15T20:00:00', '2020-01-15T22:00:00', 2, 0.5],
    ['Racer', iso(today, 0, 10), iso(today, 1, 40), 1.5, 0.3],
    ['Ghost <b>', iso(today, 2, 0), iso(today, 2, 30), 0.5, 0.25],
  ],
};

let posted = null;
const fakeFetch = async (url, opts = {}) => {
  if (url === '/api/live') return { ok: true, json: async () => structuredClone(live) };
  if (url === '/api/games') return gamesApi ? { ok: true, json: async () => structuredClone(gamesApi) } : { ok: false, status: 404, json: async () => ({}) };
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

// ---- games ----
await test('live view says which game is running', () => {
  run("data.now.playing = ['Racer']; view = 'live'; renderNow()");
  assert.match(E('now-sub').textContent, /^playing Racer · /);
  run('data.now.playing = []');
});
await test('games view loads its data and adds up each game', async () => {
  run("view = 'games'");
  await run('refresh()');
  const t = run('gameTotals()');
  assert.equal(JSON.stringify(t.map(g => g.name)), '["Old Game","Racer","Ghost <b>","New Game"]');
  const racer = t.find(g => g.name === 'Racer');
  assert.equal(racer.hours, 1.5);
  assert.equal(racer.cost, 0.3 * 8);
  assert.equal(racer.installed, true);
  assert.equal(t.find(g => g.name === 'Old Game').installed, false);
  assert.equal(t.find(g => g.name === 'New Game').sessions, 0);
});
await test('games table: deleted games keep their record, names are escaped', () => {
  run('renderGames()');
  const html = E('g-table').innerHTML;
  assert.match(html, /Old Game<\/button><span class="badge">Uninstalled/);
  assert.match(html, /Not played yet/);
  assert.match(html, /Ghost &lt;b&gt;/);
  assert.doesNotMatch(html, /Ghost <b>/);
  assert.match(html, /<th>Cost<\/th>/);
});
await test('games tiles: this month, all time, electricity and its share', () => {
  assert.equal(text('g-t2'), '2 h 0 m');
  assert.match(E('g-t2-note').textContent, /2 sessions · most: Racer/);
  assert.equal(text('g-t3'), '4 h 0 m');
  assert.match(E('g-t3-note').textContent, /^3 games since/);
  assert.equal(text('g-t4'), 'Rs 8.40');        // (0.5 + 0.3 + 0.25) kWh at Rs 8
  assert.match(E('g-t4-note').textContent, /1\.05 kWh · 75% of all PC use since/);   // of 1.4 kWh logged
  assert.equal(text('g-t1'), 'Nothing');
  assert.match(E('g-t1-note').textContent, /^Last: Ghost <b>, Today 02:30/);
});
await test('sessions: newest first, filtered by game, all shown on request', () => {
  assert.match(text('g-sessions'), /^Game Day Time Length kWh Cost Ghost &lt;b&gt;/);
  run("gameSel = 'Racer'; renderGames()");
  assert.equal(E('g-sess-title').textContent, 'Sessions: Racer');
  assert.equal(E('g-sess-all').hidden, false);
  assert.match(text('g-sessions'), /00:10 &ndash; 01:40 1 h 30 m 0\.300 Rs 2\.40/);
  assert.match(E('g-table').innerHTML, /<tr class="sel">/);
  run("gameSel = 'New Game'; renderGames()");
  assert.match(text('g-sessions'), /No sessions of this game yet/);
  run('gameSel = null; gamesApi = null');
});
await test('a running game shows as playing, its session as ongoing', () => {
  run(`games.playing = ['Racer']; games.sessions[1][2] = '${iso(new Date(), new Date().getHours(), new Date().getMinutes())}'; renderGames()`);
  assert.equal(text('g-t1'), 'Racer');
  assert.match(E('g-t1-note').textContent, /^for 1 h 30 m, since 00:10/);
  assert.match(E('g-table').innerHTML, /badge live/);
  assert.match(text('g-sessions'), /00:10 &ndash; now/);
});
await test('no games folder set: says how to add one', () => {
  run('games.folders = []; games.installed = []; games.sessions = []; games.playing = []; renderGames()');
  assert.match(text('g-table'), /No games folder set yet/);
  assert.match(text('g-sessions'), /No sessions yet/);
});
await test('logger started before game tracking: asks for a restart', async () => {
  gamesApi = null;
  run('games = null');
  await run('refresh()');
  assert.match(text('g-table'), /Restart the logger/);
  run("view = 'live'");
});

console.log(`${passed} passed, ${process.exitCode ? 'some' : 0} failed`);
