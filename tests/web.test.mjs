// Tests for the dashboard's logic (web/lib.js): prices, calibration, bill periods, totals, budget,
// history and games. lib.js has no DOM code, so it runs in Node as it is; no browser or logger needed:
//
//   node tests/web.test.mjs

import assert from 'node:assert/strict';
import * as L from '../web/lib.js';

let passed = 0;
async function test(name, fn) {
  try { await fn(); passed++; } catch (e) { console.error('FAIL: ' + name + '\n  ' + e.message); process.exitCode = 1; }
}

const config = (over = {}) => ({
  currency: 'Rs ', prices: [{ from: '', rate: 8 }], billCycleStart: '', billCycleMonths: 1, budget: 0, co2KgPerKWh: 0.7, ...over,
});
const D = (y, m, d) => new Date(y, m - 1, d);

// ---- prices ----
await test('price history: each day uses its own price', () => {
  const p = [{ from: '', rate: 8 }, { from: '2026-11-01', rate: 9.5 }];
  assert.equal(L.rateFor(p, '2020-01-01'), 8);
  assert.equal(L.rateFor(p, '2026-10-31'), 8);
  assert.equal(L.rateFor(p, '2026-11-01'), 9.5);
});
await test('no price means no cost', () => {
  assert.equal(L.costOf(config({ prices: [] }), '2026-11-01', 1), null);
  assert.equal(L.costOf(config(), '2026-11-01', 2), 16);
});

// ---- wall meter calibration ----
// Readings made from a known PC (CPU 25-120 W, rest 50 W of which 10 W are listed parts, 88%
// efficient) should give its figures back.
const truth = { eff: 0.88, idle: 25, max: 120, rest: 50 };
const meterAt = (util, gpuW) => ({ wall: (truth.idle + (truth.max - truth.idle) * util / 100 + gpuW + truth.rest) / truth.eff, cpuUtil: util, gpuW });
const calCfg = { psuEfficiency: 0.88, cpuIdleWatts: 25, parts: [{ watts: 6 }, { watts: 4 }] };
await test('calibration recovers CPU full load and everything else', () => {
  const r = L.calibrate(calCfg, meterAt(5, 12), meterAt(100, 15));
  assert.equal(r.cpuMaxWatts, 120);
  assert.equal(r.otherWatts, 40);
  assert.equal(r.partsTooHigh, false);
});
await test('calibration needs the CPU busy for the second reading', () => {
  assert.match(L.calibrate(calCfg, meterAt(5, 12), meterAt(20, 12)).error, /much busier/);
});
await test('calibration refuses readings that do not fit', () => {
  assert.match(L.calibrate(calCfg, { wall: 200, cpuUtil: 5, gpuW: 10 }, { wall: 120, cpuUtil: 100, gpuW: 10 }).error, /fit together/);
  assert.match(L.calibrate(calCfg, { wall: 0, cpuUtil: 5, gpuW: 10 }, meterAt(100, 15)).error, /both meter readings/);
});
await test('parts listed too high leave everything else at 0', () => {
  const r = L.calibrate({ ...calCfg, parts: [{ watts: 80 }] }, meterAt(5, 12), meterAt(100, 15));
  assert.equal(r.otherWatts, 0);
  assert.equal(r.partsTooHigh, true);
});

// ---- bill periods ----
await test('calendar months', () => {
  const c = config();
  assert.equal(L.cycleLabel(c, L.cycleOf(c, D(2026, 11, 15))), 'Nov 2026');
  assert.equal(L.cycleOf(c, D(2026, 11, 15)).days, 30);
  assert.equal(L.periodWord(c), 'month');
});
await test('custom start day, short months and leap years', () => {
  const c = config({ billCycleStart: '2026-01-31' });
  assert.equal(L.dateKey(L.cycleOf(c, D(2026, 2, 28)).start), '2026-02-28');
  assert.equal(L.dateKey(L.cycleOf(c, D(2026, 3, 1)).start), '2026-02-28');
  assert.equal(L.dateKey(L.cycleOf(c, D(2026, 3, 31)).start), '2026-03-31');
  assert.equal(L.dateKey(L.cycleOf(c, D(2028, 2, 29)).start), '2028-02-29');
  assert.equal(L.periodWord(c), 'bill period');
});
await test('two-month periods', () => {
  const c = config({ billCycleStart: '2026-12-12', billCycleMonths: 2 });
  assert.equal(L.cycleLabel(c, L.cycleOf(c, D(2027, 1, 5))), '12 Dec 2026 – 11 Feb 2027');
  assert.equal(L.cycleLabel(c, L.cycleOf(c, D(2026, 11, 15))), '12 Oct – 11 Dec 2026');
});

// ---- totals, projection, budget ----
const days = [
  ['2026-10-31', 2, 0.1, 0.1, 0.4, 0.5, 0.1, 0],
  ['2026-11-01', 4, 0.2, 0.3, 1.0, 1.5, 0.25, 0.05],
  ['2026-11-02', 3, 0.2, 0.2, 2.0, 0, 0, 0],
];
await test('period totals include idle time and idle cost', () => {
  const c = config();
  const t = L.cycleTotals(c, days).get(L.cycleIndex(c, D(2026, 11, 1)));
  assert.equal(t.wall, 3);
  assert.equal(t.cost, 24);
  assert.equal(t.idleH, 1.5);
  assert.equal(t.idleCost, 2);
  assert.equal(t.days, 2);
});
await test('projection needs 3 days, then extends the daily average', () => {
  const c = config();
  assert.equal(L.currentPeriod(c, days, new Date(2026, 10, 2, 12)).projCost, null);
  const p = L.currentPeriod(c, days, new Date(2026, 10, 4));          // 3 days into November
  assert.equal(p.dayNo, 4);
  assert.equal(Math.round(p.projKWh), 30);                            // 3 kWh in 3 days, 30 days
  assert.equal(Math.round(p.projCost), 240);
});
// ---- time away from the PC ----
await test('awake columns add up, and older rows without them still load', () => {
  const c = config();
  const rows = [['2026-11-01', 4, 0.2, 0.3, 1.0, 2, 0.3, 0, 0.5, 0.1], ['2026-11-02', 3, 0.2, 0.2, 2.0, 1, 0.2, 0]];
  const t = L.cycleTotals(c, rows).get(L.cycleIndex(c, D(2026, 11, 1)));
  assert.equal(t.awakeH, 0.5);
  assert.equal(t.awakeKWh, 0.1);
  assert.equal(Math.round(t.awakeCost * 100) / 100, 0.8);
});
await test('idle insight: share, sleep advice and the saving', () => {
  const t = { ...L.emptyTotals(), wall: 10, idleH: 20, idleKWh: 2, idleCost: 16, awakeH: 1, awakeKWh: 0.15, awakeCost: 1.2 };
  const x = L.idleInsight(config(), t, 0);
  assert.equal(x.share, 0.2);
  assert.equal(x.advice, 'never');
  assert.equal(Math.round(x.saveKWh * 1000) / 1000, 1.96);           // 2 kWh less 20 h asleep at 2 W
  assert.equal(Math.round(x.saveCost * 100) / 100, 15.68);           // at the 8 per kWh idle time cost
  assert.equal(L.idleInsight(config(), t, 120).advice, 'late');
  assert.equal(L.idleInsight(config(), t, 30).advice, 'ok');
  assert.equal(L.idleInsight(config(), t, null).advice, null);
  assert.equal(L.idleInsight(config({ prices: [] }), t, 0).saveCost, null);
});
// ---- apps ----
await test('per-app totals: summed over the range, priced at each day\'s average, biggest first', () => {
  // Day 1 at 8 per kWh flat; day 2 has 4 kWh in an hour at 2 and nothing else, so its average is 2.
  const c = config({ prices: [{ from: '', rate: 8, bands: [] }] });
  const days = [['2026-12-01', 5, 0, 0, 2.0], ['2026-12-02', 5, 0, 0, 4.0], ['2026-11-30', 5, 0, 0, 9.0]];
  const hours = [['2026-12-02', 13, 4.0]];
  const c2 = config({ prices: [{ from: '', rate: 8, bands: [{ from: 13, to: 14, rate: 2 }] }] });
  const appDays = [
    ['2026-12-01', 'Game', 0.1, 0.9], ['2026-12-02', 'Game', 0.2, 1.8],
    ['2026-12-01', 'Browser', 0.3, 0.1], ['2026-11-30', 'Old', 5, 0],
  ];
  const t = L.appTotals(c2, days, hours, appDays, '2026-12-01', '2026-12-03');
  assert.deepEqual(t.apps.map(a => a.name), ['Game', 'Browser']);   // Nov 30 is outside the range
  assert.equal(Math.round(t.apps[0].kwh * 100) / 100, 3);
  assert.equal(Math.round(t.apps[0].cost * 100) / 100, 8 + 4);       // 1 kWh at 8, 2 kWh at 2
  assert.equal(Math.round(t.appsKWh * 100) / 100, 3.4);
  assert.equal(t.pcKWh, 6);
  assert.equal(L.appTotals(c, days, [], appDays, '2026-12-01', '2026-12-02').apps[1].cost.toFixed(2), '3.20');
  assert.equal(L.appTotals(config({ prices: [] }), days, [], appDays, '2026-12-01', '2026-12-03').apps[0].cost, 0);
});
await test('app energy in Wh until it reaches a kWh', () => {
  assert.equal(L.fmtEnergy(0.00042), '0.4 Wh');
  assert.equal(L.fmtEnergy(0.0354), '35 Wh');
  assert.equal(L.fmtEnergy(1.2391), '1.24 kWh');
});
await test('which part of the PC an app mostly used', () => {
  assert.equal(L.appLean({ kwh: 1, cpu: 0.2, gpu: 0.8 }), 'gpu');
  assert.equal(L.appLean({ kwh: 1, cpu: 0.75, gpu: 0.25 }), 'cpu');
  assert.equal(L.appLean({ kwh: 1, cpu: 0.5, gpu: 0.5 }), 'both');
  assert.equal(L.appLean({ kwh: 0, cpu: 0, gpu: 0 }), 'both');
});
await test('sleep setting in words', () => {
  assert.equal(L.sleepWords(0), 'never');
  assert.equal(L.sleepWords(1), 'after 1 minute');
  assert.equal(L.sleepWords(30), 'after 30 minutes');
  assert.equal(L.sleepWords(60), 'after 1 hour');
  assert.equal(L.sleepWords(90), 'after 1.5 hours');
  assert.equal(L.sleepWords(300), 'after 5 hours');
});

// ---- time-of-use prices ----
// Peak 18:00-22:00 at 20, night 22:00-06:00 at 5, other hours at 10.
const tou = config({ prices: [{ from: '', rate: 10, bands: [{ from: 18, to: 22, rate: 20 }, { from: 22, to: 6, rate: 5 }] }] });
const touHours = [['2026-11-01', 19, 0.5], ['2026-11-01', 3, 0.25]];
await test('time bands: the rate for each hour', () => {
  const p = tou.prices;
  assert.equal(L.rateFor(p, '2026-11-01'), 10);                       // no hour: the base rate
  assert.equal(L.rateFor(p, '2026-11-01', 19), 20);
  assert.equal(L.rateFor(p, '2026-11-01', 22), 5);                    // a band's end hour is the next band's
  assert.equal(L.rateFor(p, '2026-11-01', 3), 5);                     // wraps past midnight
  assert.equal(L.rateFor(p, '2026-11-01', 6), 10);
  assert.equal(L.dayRates(p, '2026-11-01').join(','), '5,5,5,5,5,5,10,10,10,10,10,10,10,10,10,10,10,10,20,20,20,20,5,5');
});
await test('time bands: when the price changes next', () => {
  assert.equal(L.nextChange(tou.prices, '2026-11-01', 12), 18);
  assert.equal(L.nextChange(tou.prices, '2026-11-01', 23), 6);
  assert.equal(L.nextChange(config().prices, '2026-11-01', 12), null);
});
await test('time bands: days are priced hour by hour', () => {
  const t = L.cycleTotals(tou, days, touHours).get(L.cycleIndex(tou, D(2026, 11, 1)));
  // 1 Nov: 0.5 at 20 + 0.25 at 5 + the 0.25 kWh hourly rows miss at 10 = 13.75; 2 Nov: 2 at 10
  assert.equal(t.cost, 33.75);
  assert.equal(t.idleCost, 0.25 * 13.75);                             // idle at that day's average price
  assert.equal(L.cycleTotals(tou, days).get(L.cycleIndex(tou, D(2026, 11, 1))).cost, 30);
});
await test('time bands: the projection uses the average price so far', () => {
  const p = L.currentPeriod(tou, days, new Date(2026, 10, 4), touHours);
  assert.equal(p.projCost, 33.75 + 27 * 11.25);                       // 27 kWh still to come at 33.75 / 3
});
await test('time bands: a game session uses the price at its start hour', () => {
  assert.equal(L.sessCost(tou, ['Game', '2026-11-01T19:30:00', '2026-11-01T20:30:00', 1, 0.5]), 10);
  assert.equal(L.sessCost(tou, ['Game', '2026-11-01T12:00:00', '2026-11-01T13:00:00', 1, 0.5]), 5);
});

await test('budget states', () => {
  assert.equal(L.budgetState(0, 20, 80), null);
  assert.equal(L.budgetState(100, 20, 80), 'ok');
  assert.equal(L.budgetState(100, 20, null), 'ok');
  assert.equal(L.budgetState(100, 20, 150), 'warn');
  assert.equal(L.budgetState(100, 120, 150), 'over');
});
await test('CO2 only when a factor is set', () => {
  assert.equal(L.co2(config(), 2), 1.4);
  assert.equal(L.co2(config({ co2KgPerKWh: 0 }), 2), null);
});

// ---- formatting ----
await test('formatting', () => {
  assert.equal(L.fmtKWh(0.1234), '0.123');
  assert.equal(L.fmtKWh(12.345), '12.3');
  assert.equal(L.fmtDur(1.5), '1 h 30 m');
  assert.equal(L.fmtDur(0.25), '15 m');
  assert.equal(L.money(config(), 12.345), 'Rs 12.35');
  assert.equal(L.plural(1, 'game'), '1 game');
  assert.equal(L.plural(3, 'game'), '3 games');
  const now = new Date(2026, 11, 6, 22, 0);
  assert.equal(L.fmtWhen('2026-12-06T21:40:00', now), 'Today 21:40');
  assert.equal(L.fmtWhen('2026-12-05T21:40:00', now), 'Yesterday 21:40');
  assert.equal(L.fmtWhen('2026-11-03T10:00:00', now), '3 Nov');
  assert.equal(L.fmtWhen('2025-11-03T10:00:00', now), '3 Nov 2025');
  assert.equal(L.greeting(new Date(2026, 0, 1, 9)), 'Good morning');
  assert.equal(L.greeting(new Date(2026, 0, 1, 20)), 'Good evening');
});
await test('axis steps are clean numbers', () => {
  assert.deepEqual(L.niceAxis(3.7), { step: 1, max: 4 });
  assert.deepEqual(L.niceAxis(180), { step: 50, max: 200 });
});

// ---- history ----
await test('month summary: totals, busiest day, no comparison while in progress', () => {
  const s = L.histSummary(days, { mode: 'month', y: 2026, m: 10 }, new Date(2026, 10, 2));
  assert.equal(s.title, 'November 2026');
  assert.equal(s.st.wall, 3);
  assert.equal(s.st.best[0], '2026-11-02');
  assert.equal(s.current, true);
  assert.equal(s.cmp, null);
  assert.equal(s.n, 30);
});
await test('finished month compares with the one before', () => {
  const s = L.histSummary(days, { mode: 'month', y: 2026, m: 10 }, new Date(2027, 0, 5));
  assert.equal(s.cmp, '▲ 650% vs October');
});
await test('year summary: busiest month', () => {
  const s = L.histSummary(days, { mode: 'year', y: 2026 }, new Date(2026, 11, 1));
  assert.equal(s.bestM, 10);
  assert.equal(s.months[9].wall, 0.4);
});
await test('heat levels', () => {
  assert.equal(L.heatLevel(0, 4), 0);
  assert.equal(L.heatLevel(1, 4), 1);
  assert.equal(L.heatLevel(4, 4), 4);
  assert.equal(L.mondayOffset(2026, 11), 1);   // 1 Dec 2026 is a Tuesday
});

// ---- games ----
const games = {
  installed: [{ name: 'Racer', source: 'folder' }, { name: 'Shooter', source: 'steam' }, { name: 'New Game', source: 'epic' }],
  playing: ['Racer'],
  sessions: [
    ['Old Game', '2026-10-15T20:00:00', '2026-10-15T22:00:00', 2, 0.5],
    ['Racer', '2026-11-01T20:00:00', '2026-11-01T21:30:00', 1.5, 0.3],
    ['Shooter', '2026-11-02T22:00:00', '2026-11-02T23:00:00', 1, 0.4],
    ['Racer', '2026-11-02T10:00:00', '2026-11-02T10:30:00', 0.5, 0.1],
  ],
};
await test('each game adds up, with average power and cost per hour', () => {
  const c = config({ prices: [{ from: '', rate: 8 }, { from: '2026-11-02', rate: 10 }] });
  const t = L.gameTotals(c, games);
  assert.equal(t.map(g => g.name).join(','), 'Old Game,Racer,Shooter,New Game');
  const racer = t.find(g => g.name === 'Racer');
  assert.equal(racer.hours, 2);
  assert.equal(racer.sessions, 2);
  assert.equal(Math.round(racer.cost * 100) / 100, 0.3 * 8 + 0.1 * 10);   // each session at its day's price
  assert.equal(Math.round(racer.avgW), 200);                                // 0.4 kWh over 2 h
  assert.equal(racer.costPerHour, racer.cost / 2);
  assert.equal(racer.source, 'folder');
  assert.equal(racer.playing, true);
  assert.equal(racer.last, '2026-11-02T10:30:00');
});
await test('deleted games keep their record; installed but unplayed games are listed', () => {
  const t = L.gameTotals(config(), games);
  const old = t.find(g => g.name === 'Old Game');
  assert.equal(old.installed, false);
  assert.equal(old.hours, 2);
  const fresh = t.find(g => g.name === 'New Game');
  assert.equal(fresh.sessions, 0);
  assert.equal(fresh.avgW, null);
});
await test('no price: no cost per hour', () => {
  const t = L.gameTotals(config({ prices: [] }), games);
  assert.equal(t.find(g => g.name === 'Racer').costPerHour, null);
});
await test('play stats for a range, with the most played game', () => {
  const s = L.playStats(config(), games, '2026-11-01', '2026-12-01');
  assert.equal(s.hours, 3);
  assert.equal(s.sessions, 3);
  assert.equal(s.top.name, 'Racer');
  assert.equal(Math.round(s.kwh * 10) / 10, 0.8);
});
await test('the current session of a running game', () => {
  const now = new Date(2026, 10, 2, 10, 31).getTime();
  assert.equal(L.currentSession(games, 'Racer', now)[1], '2026-11-02T10:00:00');
  assert.equal(L.currentSession(games, 'Racer', now + 10 * 60000), null);   // ended long ago
  assert.equal(L.currentSession(games, 'Nope', now), null);
});

// ---- what held a game back ----
await test('what held a game back: the one that held at least half the time, else mixed', () => {
  const l = L.limitOf(1, 0.72, 0.1, 91, 64);
  assert.equal(l.kind, 'gpu');
  assert.equal(Math.round(l.capped * 100), 18);
  assert.equal(L.limitText(l), 'Graphics card flat out 72% of the time, processor 10%, neither 18%. Average use: graphics card 91%, busiest processor core 64%.');
  assert.equal(L.limitOf(1, 0.1, 0.6, 70, 95).kind, 'cpu');
  assert.equal(L.limitOf(1, 0.1, 0.1, 40, 50).kind, 'capped');
  assert.equal(L.limitOf(1, 0.4, 0.4, 80, 90).kind, 'mixed');
  assert.equal(L.limitOf(0.01, 0.01, 0, 99, 50), null);              // under a minute of readings
  assert.equal(L.sessLimit(['Old', '2026-10-15T20:00:00', '2026-10-15T22:00:00', 2, 0.5]), null);   // an older row
});
await test('a game\'s limit adds up its sessions, weighted by measured time', () => {
  const g = {
    installed: [], playing: [], sessions: [
      ['Shooter', '2026-11-01T20:00:00', '2026-11-01T22:00:00', 2, 0.6, 2, 1.8, 0, 98, 60],
      ['Shooter', '2026-11-02T20:00:00', '2026-11-02T21:00:00', 1, 0.3, 1, 0, 0.9, 70, 96],
      ['Shooter', '2026-11-03T20:00:00', '2026-11-03T21:00:00', 1, 0.3],          // before limits were recorded
    ],
  };
  const t = L.gameTotals(config(), g)[0];
  assert.equal(t.limit.kind, 'gpu');                                  // 1.8 of 3 measured hours
  assert.equal(Math.round(t.limit.gpu * 100), 60);
  assert.equal(Math.round(t.limit.gpuUse * 10) / 10, 88.7);           // (98 x 2 + 70 x 1) / 3
  assert.equal(L.gameTotals(config(), games).find(x => x.name === 'Racer').limit, null);
});

console.log(`${passed} passed, ${process.exitCode ? 'some' : 0} failed`);
