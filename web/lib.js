// Pure helpers for the dashboard: formatting, prices, bill periods, totals, history and games.
// No DOM here, so tests/web.test.mjs can run all of it in Node.
//
// Data from the logger (/api/live):
//   config: { currency, prices: [{from: 'yyyy-MM-dd' or '', rate}], billCycleStart, billCycleMonths,
//             budget, co2KgPerKWh, idleMinutes, monitorWatts, sleepAfterMin, gpuAwakeAlert, ... }
//   days:   [date, onHours, cpuKWh, gpuKWh, wallKWh, idleHours, idleKWh, monitorKWh, awakeHours, awakeKWh]
//           (awake: idle time while the graphics card stayed busy, part of idle; older rows lack it)
//   hours:  [date, hour, wallKWh]
// and /api/games:
//   sessions: [game, start, end, hours, kWh], times local 'yyyy-MM-ddTHH:mm:ss', oldest first

export const DAY_MS = 86400000;
export const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export const MONTHS_LONG = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
export const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
export const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

// ---------- formatting ----------
export const pad = n => String(n).padStart(2, '0');
export const dateKey = d => d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate());
export const parseKey = k => { const [y, m, d] = k.split('-').map(Number); return new Date(y, m - 1, d); };
export const fmtW = w => Math.round(w) + ' W';
// Small amounts in Wh, as an app's energy usually is: "0.4 Wh", "35 Wh", "1.24 kWh".
export function fmtEnergy(kwh) {
  const wh = kwh * 1000;
  return wh < 1000 ? (wh < 10 ? wh.toFixed(1) : Math.round(wh)) + ' Wh' : fmtKWh(kwh) + ' kWh';
}
export function fmtKWh(x) { return x < 1 ? x.toFixed(3) : x < 10 ? x.toFixed(2) : x < 100 ? x.toFixed(1) : Math.round(x).toLocaleString('en'); }
export function fmtDur(hours) {
  const mins = Math.round(hours * 60);
  const h = Math.floor(mins / 60), m = mins % 60;
  return h ? h.toLocaleString('en') + ' h ' + m + ' m' : m + ' m';
}
export const fmtHrs = h => h < 10 ? h.toFixed(1) : Math.round(h).toLocaleString('en');
export const fmtDay = d => d.getDate() + ' ' + MONTHS[d.getMonth()];
export const fmtTime = ms => { const d = new Date(ms); return pad(d.getHours()) + ':' + pad(d.getMinutes()); };
export const fmtTimeSec = ms => fmtTime(ms) + ':' + pad(new Date(ms).getSeconds());
export const fmtMoney = (currency, x) => (currency || '') + x.toFixed(2);
export const fmtCo2 = kg => (kg < 10 ? kg.toFixed(1) : Math.round(kg)) + ' kg CO₂';
export const plural = (n, one, many = one + 's') => n + ' ' + (n === 1 ? one : many);

// 'Today 21:40', 'Yesterday 21:40', '3 Dec', '3 Dec 2025'
export function fmtWhen(iso, now = new Date()) {
  const d = new Date(iso);
  const days = Math.round((new Date(now.getFullYear(), now.getMonth(), now.getDate()) - new Date(d.getFullYear(), d.getMonth(), d.getDate())) / DAY_MS);
  if (days === 0) return 'Today ' + iso.slice(11, 16);
  if (days === 1) return 'Yesterday ' + iso.slice(11, 16);
  return fmtDay(d) + (d.getFullYear() !== now.getFullYear() ? ' ' + d.getFullYear() : '');
}

export function greeting(now = new Date()) {
  const h = now.getHours();
  return h < 5 ? 'Good night' : h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
}

// Round an axis maximum up to a clean step (1, 2, 2.5, 5 x 10^n).
export function niceAxis(max, count = 4) {
  const raw = max / count;
  const p = Math.pow(10, Math.floor(Math.log10(raw)));
  const n = raw / p;
  const step = (n <= 1 ? 1 : n <= 2 ? 2 : n <= 2.5 ? 2.5 : n <= 5 ? 5 : 10) * p;
  return { step, max: Math.ceil(max / step) * step };
}

// ---------- prices ----------
// Each price applies from its date onwards; the first one also covers every earlier day.
// A price may have time bands (time-of-use tariffs): { from: 0-23, to: 1-24, rate }, the hours
// from up to (not including) to; to at or before from wraps past midnight (22 to 6). Hours no
// band covers use the price's own rate. Same rules as core.ps1.
export function priceOn(prices, key) {
  if (!prices.length) return null;
  let price = prices[0];
  for (const p of prices) { if (p.from <= key) price = p; else break; }
  return price;
}
export const inBand = (b, hour) => b.from < b.to ? hour >= b.from && hour < b.to : hour >= b.from || hour < b.to;
export const hasBands = p => !!(p && p.bands && p.bands.length);
// Price per kWh on a day, at an hour (0-23) when given; without an hour, the base rate.
export function rateFor(prices, key, hour = -1) {
  const p = priceOn(prices, key);
  if (!p) return null;
  if (hour >= 0 && hasBands(p)) for (const b of p.bands) if (inBand(b, hour)) return b.rate;
  return p.rate;
}
export function costOf(config, key, kwh, hour = -1) { const r = rateFor(config.prices, key, hour); return r === null ? null : kwh * r; }
export const fmtHour = h => pad(h % 24) + ':00';
// The rate for each hour of a day, 0-23.
export const dayRates = (prices, key) => Array.from({ length: 24 }, (_, h) => rateFor(prices, key, h));
// The next hour (1-24 hours on, as 0-23) at which the price changes; null if it never does.
export function nextChange(prices, key, hour) {
  const r = dayRates(prices, key);
  for (let i = 1; i < 24; i++) if (r[(hour + i) % 24] !== r[hour]) return (hour + i) % 24;
  return null;
}
export const hasPrice = config => config.prices.length > 0;
export const money = (config, x) => fmtMoney(config.currency, x);
export const co2 = (config, kwh) => config.co2KgPerKWh > 0 ? kwh * config.co2KgPerKWh : null;

// ---------- wall meter calibration ----------
// The estimate has two figures it can't measure: the CPU's power at full load, and the rest of
// the system. Two readings from a plug-in wall meter, with only the PC plugged into it, fix both:
// one with the PC idle and one with the CPU busy, each paired with the app's own reading (CPU
// load and GPU watts) at the same moment. With
//   wall x efficiency = cpu + gpu + rest,   cpu = idleW + (maxW - idleW) x load
// the two readings are two equations in maxW and rest. readings: { wall, cpuUtil (0-100), gpuW }
// Gives { cpuMaxWatts, otherWatts, partsTooHigh } or { error }.
export function calibrate(cfg, idle, busy) {
  const eff = cfg.psuEfficiency, cpuIdle = cfg.cpuIdleWatts;
  const loadGain = (busy.cpuUtil - idle.cpuUtil) / 100;
  if (!(idle.wall > 0) || !(busy.wall > 0)) return { error: 'Enter both meter readings.' };
  if (loadGain < 0.3) return { error: 'The CPU needs to be much busier for the second reading. Run a test that loads every core, such as Cinebench, then record again.' };
  const cpuMax = cpuIdle + ((busy.wall - idle.wall) * eff - (busy.gpuW - idle.gpuW)) / loadGain;
  const rest = idle.wall * eff - cpuIdle - (cpuMax - cpuIdle) * idle.cpuUtil / 100 - idle.gpuW;
  if (!isFinite(cpuMax) || cpuMax < cpuIdle || cpuMax > 1000 || !(rest >= 0)) {
    return { error: 'These readings don’t fit together. Check that only the PC is plugged into the meter and that each number was read while its step was running.' };
  }
  const partsW = (cfg.parts || []).reduce((a, p) => a + p.watts, 0);
  const round1 = x => Math.round(x * 10) / 10;
  return { cpuMaxWatts: round1(cpuMax), otherWatts: round1(Math.max(0, rest - partsW)), partsTooHigh: rest - partsW < 0 };
}

// ---------- bill periods ----------
// A period starts on the day of billCycleStart (any past bill's start date) and lasts
// billCycleMonths months; empty = calendar months. A start day a month doesn't have (the 31st)
// falls on that month's last day. Same rules as core.ps1.
const anchorOf = config => config.billCycleStart ? parseKey(config.billCycleStart) : new Date(2000, 0, 1);
export const isCalendar = config => !config.billCycleStart && config.billCycleMonths === 1;
function cycleStartAt(config, k) {
  const a = anchorOf(config);
  const m = a.getMonth() + k * config.billCycleMonths;
  const lastDay = new Date(a.getFullYear(), m + 1, 0).getDate();
  return new Date(a.getFullYear(), m, Math.min(a.getDate(), lastDay));
}
export function cycleIndex(config, date) {
  const a = anchorOf(config);
  const d = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  let k = Math.floor(((d.getFullYear() - a.getFullYear()) * 12 + d.getMonth() - a.getMonth()) / config.billCycleMonths);
  while (cycleStartAt(config, k) > d) k--;
  while (cycleStartAt(config, k + 1) <= d) k++;
  return k;
}
// { k, start, end (exclusive), days }
export function cycleAt(config, k) {
  const start = cycleStartAt(config, k), end = cycleStartAt(config, k + 1);
  return { k, start, end, days: Math.round((end - start) / DAY_MS) };
}
export const cycleOf = (config, date) => cycleAt(config, cycleIndex(config, date));
export function cycleLabel(config, c) {
  const last = new Date(c.end.getFullYear(), c.end.getMonth(), c.end.getDate() - 1);
  if (isCalendar(config)) return MONTHS[c.start.getMonth()] + ' ' + c.start.getFullYear();
  const startYear = c.start.getFullYear() !== last.getFullYear() ? ' ' + c.start.getFullYear() : '';
  return fmtDay(c.start) + startYear + ' – ' + fmtDay(last) + ' ' + last.getFullYear();
}
export const periodWord = config => isCalendar(config) ? 'month' : 'bill period';

// ---------- totals ----------
export const emptyTotals = () => ({ days: 0, on: 0, cpu: 0, gpu: 0, wall: 0, cost: 0, idleH: 0, idleKWh: 0, idleCost: 0, mon: 0, awakeH: 0, awakeKWh: 0, awakeCost: 0 });

// Hourly rows priced hour by hour (so time bands count): Map date -> { kwh, cost }.
export function hourlyCosts(config, hours = []) {
  const m = new Map();
  if (!hasPrice(config)) return m;
  for (const [date, hour, kwh] of hours) {
    const d = m.get(date) || { kwh: 0, cost: 0 };
    d.kwh += kwh; d.cost += costOf(config, date, kwh, hour);
    m.set(date, d);
  }
  return m;
}
// Cost of a day: its hourly rows (from hourlyCosts), and anything they miss at the base rate.
export function dayCost(config, date, wall, hourly) {
  const base = costOf(config, date, 1);
  if (base === null) return null;
  const h = hourly && hourly.get(date);
  return h ? h.cost + Math.max(0, wall - h.kwh) * base : wall * base;
}

// Totals per bill period, keyed by period index. Cost uses each day's own price, hour by hour
// where hourly rows exist; idle (and awake) energy is priced at that day's average price.
export function cycleTotals(config, days, hours = []) {
  const cycles = new Map(), hourly = hourlyCosts(config, hours);
  for (const [date, on, cpu, gpu, wall, idleH = 0, idleKWh = 0, mon = 0, awakeH = 0, awakeKWh = 0] of days) {
    const k = cycleIndex(config, parseKey(date));
    const t = cycles.get(k) || emptyTotals();
    t.days++; t.on += on; t.cpu += cpu; t.gpu += gpu; t.wall += wall;
    t.idleH += idleH; t.idleKWh += idleKWh; t.mon += mon; t.awakeH += awakeH; t.awakeKWh += awakeKWh;
    const cost = dayCost(config, date, wall, hourly) || 0;
    t.cost += cost;
    t.idleCost += wall > 0 ? idleKWh * cost / wall : 0;
    t.awakeCost += wall > 0 ? awakeKWh * cost / wall : 0;
    cycles.set(k, t);
  }
  return cycles;
}

// Where the current period stands and where it's heading. The projection is the average per
// calendar day so far (days the PC was off count as zero), from the period start or the first
// day ever logged, whichever is later, and needs 3 days of data. The rest of the period is priced
// at today's rate, or with time bands, at the average price paid so far.
export function currentPeriod(config, days, now = new Date(), hours = []) {
  const c = cycleOf(config, now);
  const t = cycleTotals(config, days, hours).get(c.k) || emptyTotals();
  const firstLogged = days.length ? parseKey(days[0][0]) : now;
  const from = firstLogged > c.start ? firstLogged : c.start;
  const elapsed = Math.max(0, (now - from) / DAY_MS);
  const dayNo = Math.min(c.days, Math.floor((now - c.start) / DAY_MS) + 1);
  let projKWh = null, projCost = null;
  if (elapsed >= 3) {
    projKWh = t.wall / elapsed * c.days;
    let r = rateFor(config.prices, dateKey(now));
    if (hasBands(priceOn(config.prices, dateKey(now))) && t.wall > 0) r = t.cost / t.wall;
    if (r !== null) projCost = t.cost + Math.max(0, projKWh - t.wall) * r;
  }
  return { c, t, dayNo, projKWh, projCost };
}

// ---------- time away from the PC ----------
// What a sleeping desktop draws at the wall, roughly.
export const SLEEP_WATTS = 2;
// "never", "after 30 minutes", "after 2 hours"
export function sleepWords(min) {
  if (min === 0) return 'never';
  if (min < 60) return 'after ' + plural(Math.round(min), 'minute');
  const h = Math.round(min / 6) / 10;
  return 'after ' + (Number.isInteger(h) ? plural(h, 'hour') : h + ' hours');
}
// Idle time in a period's totals, and what sleep would have saved. sleep (Windows' "sleep after",
// in minutes; 0 = never, null = unknown) gives the advice: 'never' | 'late' (over an hour) | 'ok'
// | null. The saving is "up to": the idle energy, less what the PC would draw asleep, for every
// idle hour; each idle stretch's first minutes before sleep would still be spent.
export function idleInsight(config, t, sleep) {
  const share = t.wall > 0 ? t.idleKWh / t.wall : 0;
  const advice = sleep === null || sleep === undefined ? null : sleep === 0 ? 'never' : sleep > 60 ? 'late' : 'ok';
  const saveKWh = Math.max(0, t.idleKWh - t.idleH * SLEEP_WATTS / 1000);
  const rate = t.idleKWh > 0 ? t.idleCost / t.idleKWh : 0;
  return {
    idleH: t.idleH, idleKWh: t.idleKWh, idleCost: t.idleCost, share,
    awakeH: t.awakeH, awakeKWh: t.awakeKWh, awakeCost: t.awakeCost,
    advice, saveKWh, saveCost: hasPrice(config) ? saveKWh * rate : null,
  };
}

// ---------- apps ----------
// Energy per app over the days from..to (date keys, to exclusive), biggest first:
// { apps: [{ name, cpu, gpu, kwh, cost }], appsKWh, pcKWh }. An app's cost is its energy at that
// day's average price (what the day cost / the energy the PC drew). pcKWh is everything the PC
// drew over the same days; the difference is the base draw, which no app caused.
export function appTotals(config, days, hours, appDays, from, to) {
  const priced = hasPrice(config), hourly = hourlyCosts(config, hours), rate = new Map();
  let pcKWh = 0;
  for (const [date, , , , wall] of days) {
    if (date < from || date >= to) continue;
    pcKWh += wall;
    if (priced && wall > 0) rate.set(date, dayCost(config, date, wall, hourly) / wall);
  }
  const m = new Map();
  for (const [date, name, cpu, gpu] of appDays) {
    if (date < from || date >= to) continue;
    const t = m.get(name) || { name, cpu: 0, gpu: 0, kwh: 0, cost: 0 };
    t.cpu += cpu; t.gpu += gpu; t.kwh += cpu + gpu;
    if (priced) t.cost += (cpu + gpu) * (rate.has(date) ? rate.get(date) : rateFor(config.prices, date) || 0);
    m.set(name, t);
  }
  const apps = [...m.values()].sort((a, b) => b.kwh - a.kwh);
  return { apps, appsKWh: apps.reduce((a, t) => a + t.kwh, 0), pcKWh };
}
// Where an app's energy mostly went: 'gpu' or 'cpu' (70 % or more), else 'both'. For a game or a
// benchmark this hints at what limits it.
export const appLean = t => t.kwh <= 0 ? 'both' : t.gpu / t.kwh >= 0.7 ? 'gpu' : t.cpu / t.kwh >= 0.7 ? 'cpu' : 'both';

// 'ok' | 'warn' (heading over) | 'over' | null (no budget)
export function budgetState(budget, cost, projCost) {
  if (!(budget > 0)) return null;
  return cost >= budget ? 'over' : projCost !== null && projCost > budget ? 'warn' : 'ok';
}

// ---------- history ----------
export const monthStart = (y, m) => dateKey(new Date(y, m, 1));
export const daysIn = (y, m) => new Date(y, m + 1, 0).getDate();
export const mondayOffset = (y, m) => (new Date(y, m, 1).getDay() + 6) % 7;   // weeks start on Monday
// Shade 0-4 for a day's kWh, relative to the biggest day on show.
export const heatLevel = (v, max) => v > 0 && max > 0 ? Math.min(4, Math.ceil(v / max * 4)) : 0;

// Totals over date keys from (inclusive) to (exclusive): kWh, hours on/idle, days used, busiest day.
export function rangeStats(days, from, to) {
  const s = { wall: 0, on: 0, idle: 0, days: 0, best: null };
  for (const r of days) {
    if (r[0] < from || r[0] >= to) continue;
    s.wall += r[4]; s.on += r[1]; s.idle += r[5] || 0;
    if (r[1] > 0) s.days++;
    if (r[4] > 0 && (!s.best || r[4] > s.best[4])) s.best = r;
  }
  return s;
}

const pctChange = (cur, prev) => { const p = Math.round((cur - prev) / prev * 100); return (p >= 0 ? '▲ ' : '▼ ') + Math.abs(p) + '%'; };

// What a History month or year shows, for both the page and the story image.
// hist: { mode: 'month' | 'year', y, m }
export function histSummary(days, hist, now = new Date()) {
  const todayKey = dateKey(now);
  if (hist.mode === 'month') {
    const { y, m } = hist;
    const from = monthStart(y, m), to = monthStart(y, m + 1);
    const st = rangeStats(days, from, to);
    const current = todayKey >= from && todayKey < to;
    const prev = rangeStats(days, monthStart(y, m - 1), from);
    // Comparing a month in progress with a whole one would mislead, so only finished months.
    const cmp = !current && prev.wall > 0 && st.wall > 0 ? pctChange(st.wall, prev.wall) + ' vs ' + MONTHS_LONG[(m + 11) % 12] : null;
    let max = 0;
    for (const r of days) if (r[0] >= from && r[0] < to) max = Math.max(max, r[4]);
    return { title: MONTHS_LONG[m] + ' ' + y, current, st, cmp, max, n: daysIn(y, m), dayNo: now.getDate() };
  }
  const y = hist.y;
  const from = y + '-01-01', to = (y + 1) + '-01-01';
  const st = rangeStats(days, from, to);
  const current = now.getFullYear() === y;
  const prev = rangeStats(days, (y - 1) + '-01-01', from);
  const cmp = !current && prev.wall > 0 && st.wall > 0 ? pctChange(st.wall, prev.wall) + ' vs ' + (y - 1) : null;
  const months = MONTHS.map((_, m) => rangeStats(days, monthStart(y, m), monthStart(y, m + 1)));
  let bestM = -1;
  months.forEach((s, m) => { if (s.wall > 0 && (bestM < 0 || s.wall > months[bestM].wall)) bestM = m; });
  return { title: String(y), current, st, cmp, months, bestM, max: st.best ? st.best[4] : 0 };
}

// ---------- games ----------
// A session counts on the day it started, and its cost uses the price at the hour it started.
export const sessCost = (config, s) => costOf(config, s[1].slice(0, 10), s[4], +s[1].slice(11, 13));

// What held a game back, from load figures in hours (a session's, or several added up): the
// time with a reading, the time the graphics card was flat out, and the time one processor core
// was instead. gpuUse / coreUse are the averages (%). null with under a minute of readings
// (older sessions, or no graphics card read). kind: 'gpu' | 'cpu' | 'capped' (neither flat out: a
// frame-rate cap or V-Sync, or a light game) when it held for at least half the time, else 'mixed'.
export function limitOf(meas, gpu, cpu, gpuUse, coreUse) {
  if (!(meas >= 1 / 60)) return null;
  const shares = { gpu: gpu / meas, cpu: cpu / meas, capped: Math.max(0, meas - gpu - cpu) / meas };
  const top = Object.keys(shares).reduce((a, k) => (shares[k] > shares[a] ? k : a), 'gpu');
  return { kind: shares[top] >= 0.5 ? top : 'mixed', ...shares, gpuUse, coreUse };
}
// A session row: [game, start, end, hours, kWh, measuredH, gpuLimitedH, cpuLimitedH, avgGpuUse, avgTopCoreUse]
export const sessLimit = s => (s.length >= 10 ? limitOf(s[5], s[6], s[7], s[8], s[9]) : null);
export const LIMIT_WORDS = { gpu: 'Graphics card', cpu: 'Processor', capped: 'Frame cap or light load', mixed: 'Mixed' };
// "Graphics card flat out 72% of the time, processor 10%, neither 18%. Average use: graphics card 91%, busiest core 64%."
export function limitText(l) {
  const p = x => Math.round(x * 100) + '%';
  return 'Graphics card flat out ' + p(l.gpu) + ' of the time, processor ' + p(l.cpu) + ', neither ' + p(l.capped) +
    '. Average use: graphics card ' + Math.round(l.gpuUse) + '%, busiest processor core ' + Math.round(l.coreUse) + '%.';
}

// One entry per game, played or installed: { name, hours, kwh, cost, sessions, last, source,
// installed, playing, avgW, costPerHour, limit }. Most played first; games not played yet come last.
export function gameTotals(config, games) {
  const m = new Map();
  const get = name => {
    if (!m.has(name)) m.set(name, { name, hours: 0, kwh: 0, cost: 0, sessions: 0, last: null, source: null, load: [0, 0, 0, 0, 0] });
    return m.get(name);
  };
  for (const g of games.installed) get(g.name).source = g.source;
  for (const s of games.sessions) {
    const t = get(s[0]);
    t.hours += s[3]; t.kwh += s[4]; t.cost += sessCost(config, s) || 0; t.sessions++;
    if (!t.last || s[2] > t.last) t.last = s[2];
    if (s.length >= 10) { const l = t.load; l[0] += s[5]; l[1] += s[6]; l[2] += s[7]; l[3] += s[8] * s[5]; l[4] += s[9] * s[5]; }
  }
  const installed = new Set(games.installed.map(g => g.name)), playing = new Set(games.playing);
  const list = [...m.values()];
  for (const t of list) {
    const [meas, gpu, cpu, gpuSum, coreSum] = t.load;
    t.limit = limitOf(meas, gpu, cpu, meas > 0 ? gpuSum / meas : 0, meas > 0 ? coreSum / meas : 0);
    delete t.load;
    t.installed = installed.has(t.name);
    t.playing = playing.has(t.name);
    t.avgW = t.hours > 0 ? t.kwh * 1000 / t.hours : null;
    t.costPerHour = t.hours > 0 && hasPrice(config) ? t.cost / t.hours : null;
  }
  return list.sort((a, b) => b.hours - a.hours || a.name.localeCompare(b.name));
}

// The session a running game is in, once it's long enough to be counted.
export function currentSession(games, name, now = Date.now()) {
  for (let i = games.sessions.length - 1; i >= 0; i--) {
    const s = games.sessions[i];
    if (s[0] === name) return now - new Date(s[2]) < 3 * 60000 ? s : null;
  }
  return null;
}

// Play time, sessions and energy for sessions starting in [from, to) (date keys), and the most
// played game.
export function playStats(config, games, from, to) {
  const st = { hours: 0, kwh: 0, cost: 0, sessions: 0, top: null };
  const by = new Map();
  for (const s of games.sessions) {
    const k = s[1].slice(0, 10);
    if (k < from || k >= to) continue;
    st.hours += s[3]; st.kwh += s[4]; st.cost += sessCost(config, s) || 0; st.sessions++;
    by.set(s[0], (by.get(s[0]) || 0) + s[3]);
  }
  for (const [name, h] of by) if (!st.top || h > st.top.hours) st.top = { name, hours: h };
  return st;
}

export const SOURCE_NAMES = { folder: 'Games folder', steam: 'Steam', epic: 'Epic Games', gog: 'GOG', xbox: 'Xbox app', ubisoft: 'Ubisoft Connect', ea: 'EA app' };
