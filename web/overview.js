// Overview: power right now, today, this bill so far, the last 30 minutes and recent games.
import { html } from './vendor/preact-htm.js';
import { PageTop, Card, Rows, Pill, SegBar, LineChart, BarChart, TipRow } from './ui.js';
import {
  dateKey, fmtKWh, fmtDur, fmtW, fmtDay, fmtWhen, greeting, money, hasPrice, costOf, co2, fmtCo2,
  hourlyCosts, dayCost, sessCost, currentPeriod, cycleOf, cycleLabel, budgetState, playStats, periodWord, WEEKDAYS, MONTHS_LONG, DAYS,
} from './lib.js';

export const BUDGET_WORDS = { ok: 'On track', warn: 'Heading over', over: 'Over budget' };

// The tooltip for one day's bar: kWh at the wall, the GPU and CPU part, time on, cost.
// hourly (from hourlyCosts) prices the day hour by hour when it has hourly rows.
export function dayTip(config, d, r, hourly = null) {
  return html`<div class="t-head">${DAYS[d.getDay()]} ${fmtDay(d)}</div>
    ${!r ? html`<div>Not logged</div>` : html`
      <${TipRow} color="var(--s-wall)" label="Whole PC" value=${fmtKWh(r[4]) + ' kWh'} />
      <${TipRow} label="GPU" value=${fmtKWh(r[3]) + ' kWh'} />
      <${TipRow} label="CPU" value=${fmtKWh(r[2]) + ' kWh'} />
      <${TipRow} label="On for" value=${fmtDur(r[1])} />
      ${hasPrice(config) && html`<${TipRow} label="Cost" value=${'≈ ' + money(config, dayCost(config, r[0], r[4], hourly))} />`}`}`;
}

export function PeriodDays({ data }) {
  const cfg = data.config;
  const c = cycleOf(cfg, new Date());
  const days = new Map(data.days.map(r => [r[0], r]));
  const hourly = hourlyCosts(cfg, data.hours || []);
  const items = [];
  for (let i = 0; i < c.days; i++) {
    const d = new Date(c.start.getFullYear(), c.start.getMonth(), c.start.getDate() + i);
    const r = days.get(dateKey(d));
    const every = c.days > 40 ? 10 : 5;
    items.push({ v: r ? r[4] : 0, label: i % every === 0 ? (i === 0 || d.getDate() <= every ? fmtDay(d) : String(d.getDate())) : '', tip: dayTip(cfg, d, r, hourly) });
  }
  return html`<${BarChart} items=${items} empty="Nothing logged this period yet" />`;
}

export function Overview({ data, games }) {
  const cfg = data.config, n = data.now, now = new Date();
  const todayKey = dateKey(now);
  const tomorrow = dateKey(new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1));
  const today = data.days.find(r => r[0] === todayKey);
  const per = currentPeriod(cfg, data.days, now, data.hours || []);
  const priced = hasPrice(cfg);
  const state = budgetState(cfg.budget, per.t.cost, per.projCost);
  const playedToday = games ? playStats(cfg, games, todayKey, tomorrow) : null;
  const playing = n && n.playing && n.playing.length ? n.playing : [];

  const monW = n ? n.monW || 0 : 0;
  const parts = n ? [
    { name: 'GPU', value: n.gpuW, color: 'var(--s-gpu)' },
    { name: 'CPU (estimated)', value: n.cpuW, color: 'var(--s-cpu)' },
    { name: 'Rest of system + PSU loss', value: Math.max(0, n.wallW - n.cpuW - n.gpuW - monW), color: 'var(--s-rest)' },
    ...(cfg.monitorWatts > 0 ? [{ name: 'Monitor', value: monW, color: 'var(--s-mon)' }] : []),
  ] : [];
  const nowNote = n ? ['CPU ' + Math.round(n.cpuUtil) + '% busy', !n.gpuOk && 'GPU reading unavailable', n.idle && 'idle for ' + fmtDur(n.idleSec / 3600)].filter(Boolean).join(' · ') : 'Waiting for the first reading…';
  const perHour = n && priced ? money(cfg, n.wallW / 1000 * costOf(cfg, todayKey, 1, now.getHours())) : null;

  const recent = games ? games.sessions.slice(-5).reverse() : [];
  const series = [
    { key: 'wall', name: 'Whole PC (wall)', color: 'var(--s-wall)' },
    { key: 'gpu', name: 'GPU', color: 'var(--s-gpu)' },
    { key: 'cpu', name: 'CPU', color: 'var(--s-cpu)' },
  ];

  return html`
    <${PageTop} title=${greeting(now)} sub="Here's what your PC is using right now and where the bill is heading">
      <span class="chip">${WEEKDAYS[now.getDay()].slice(0, 3)}, ${now.getDate()} ${MONTHS_LONG[now.getMonth()].slice(0, 3)} ${now.getFullYear()}</span>
    <//>

    <div class="grid g3">
      <${Card} icon="bolt" title="Power now" sub="Drawn from the wall (estimated)">
        <div class="figure"><span class="hero">${n ? Math.round(n.wallW) : '–'}<small>W</small></span></div>
        <div class="note">${nowNote}</div>
        ${playing.length > 0 && html`<div style="margin-top:10px"><${Pill} kind="good">Playing ${playing.join(', ')}<//></div>`}
        ${n && n.gpuAwake && html`<div style="margin-top:10px"><${Pill} kind="warn">Graphics card busy while you're away${n.awakeSec >= 60 ? ' · ' + fmtDur(n.awakeSec / 3600) : ''}<//></div>`}
        <${SegBar} parts=${parts} label=${parts.map(p => p.name + ' ' + fmtW(p.value)).join(', ')} />
        <${Rows} rows=${parts.map(p => [p.name, fmtW(p.value), p.color])} />
      <//>

      <${Card} icon="clock" title="Today">
        <div class="figure"><span class="big">${today ? fmtKWh(today[4]) : '0'}<small>kWh</small></span>
          ${today && priced && html`<span class="note">≈ ${money(cfg, dayCost(cfg, todayKey, today[4], hourlyCosts(cfg, data.hours || [])))}</span>`}</div>
        <div class="note">${today ? 'since midnight' : 'nothing logged yet today'}</div>
        <${Rows} rows=${[
          ['PC on', today ? fmtDur(today[1]) : '–'],
          ['Idle', today ? fmtDur(today[5] || 0) : '–'],
          ['Average draw', today && today[1] > 0 ? Math.round(today[4] * 1000 / today[1]) + ' W' : '–'],
          playedToday && ['Gaming', playedToday.hours > 0 ? fmtDur(playedToday.hours) : 'none yet'],
        ]} />
      <//>

      <${Card} icon="receipt" title=${'This ' + periodWord(cfg)} sub=${cycleLabel(cfg, per.c) + ' · day ' + per.dayNo + ' of ' + per.c.days}>
        <div class="figure"><span class="big">${priced ? money(cfg, per.t.cost) : html`${fmtKWh(per.t.wall)}<small>kWh</small>`}</span>
          ${state && html`<${Pill} kind=${state === 'ok' ? 'good' : state}>${BUDGET_WORDS[state]}<//>`}</div>
        <div class="note">${priced ? fmtKWh(per.t.wall) + ' kWh so far' : 'Set a price in Settings to see costs'}</div>
        <${Rows} rows=${[
          ['Projected', per.projCost !== null ? money(cfg, per.projCost) : per.projKWh !== null ? fmtKWh(per.projKWh) + ' kWh' : 'needs 3 days'],
          cfg.budget > 0 && ['Budget', money(cfg, cfg.budget)],
          ['Right now', perHour ? perHour + ' / hour' : n ? fmtW(n.wallW) : '–'],
          co2(cfg, per.t.wall) !== null && ['CO₂ so far', '≈ ' + fmtCo2(co2(cfg, per.t.wall))],
        ]} />
      <//>
    </div>

    <div class="grid g21">
      <${Card} icon="chart" title="Last 30 minutes" sub="Watts">
        <div class="legend">${series.map(s => html`<span><i class="key line" style=${{ background: s.color }}></i>${s.name}</span>`)}</div>
        <${LineChart} history=${data.history} series=${series} now=${n ? n.t : null} sampleSeconds=${cfg.sampleSeconds} />
      <//>
      <${Card} icon="game" title="Recent games" action=${html`<a class="link-btn" href="#games">View all</a>`}>
        ${!games ? html`<div class="empty">Loading…</div>`
          : !recent.length ? html`<div class="empty">No games played yet.<br /><a class="link-btn" href="#settings/games">Set up game tracking</a></div>`
          : html`<div class="agenda">${recent.map(s => {
              const live = playing.includes(s[0]) && s === games.sessions.filter(x => x[0] === s[0]).pop();
              return html`<div class="item">
                <div class="when"><b>${s[1].slice(11, 16)}</b><span>${fmtWhen(s[1]).replace(/ \d\d:\d\d$/, '')}</span></div>
                <div class="what"><b>${s[0]}</b><span>${fmtDur(s[3])} · ${fmtKWh(s[4])} kWh</span></div>
                ${live ? html`<${Pill} kind="good">Playing<//>` : priced && html`<span class="pill plain">${money(cfg, sessCost(cfg, s))}</span>`}
              </div>`;
            })}</div>`}
      <//>
    </div>

    <${Card} icon="calendar" title=${cycleLabel(cfg, per.c) + ', per day'} sub="kWh at the wall">
      <${PeriodDays} data=${data} />
    <//>

    <p class="foot">
      Estimates: GPU power is measured by the graphics driver (NVIDIA or AMD); CPU power is estimated from CPU usage between
      ${' ' + cfg.cpuIdleWatts} W idle and ${cfg.cpuMaxWatts} W at full load; the rest of the system is taken as
      ${' ' + cfg.otherWatts} W and the power supply as ${Math.round(cfg.psuEfficiency * 100)}% efficient.
      ${cfg.monitorWatts > 0 ? ` The monitor counts as ${cfg.monitorWatts} W while you're at the PC. ` : ' The monitor is not included. '}
      Costs use the price per kWh only, not fixed charges or taxes.
    </p>`;
}
