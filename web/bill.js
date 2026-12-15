// Bill & budget: the bill building up this period, the budget, where the energy went, when in
// the day it's used, and every past period.
import { html } from './vendor/preact-htm.js';
import { PageTop, Card, Rows, Pill, BarChart, TipRow } from './ui.js';
import {
  dateKey, pad, fmtKWh, fmtDur, money, hasPrice, costOf, rateFor, co2, fmtCo2, currentPeriod, cycleTotals,
  hourlyCosts, dayCost, hasBands, priceOn, fmtHour, nextChange,
  cycleAt, cycleIndex, cycleLabel, budgetState, playStats, periodWord, isCalendar, idleInsight, sleepWords,
} from './lib.js';
import { BUDGET_WORDS, PeriodDays } from './overview.js';

function BudgetCard({ cfg, cost, projCost }) {
  const b = cfg.budget;
  const state = budgetState(b, cost, projCost);
  if (!state) {
    return html`<${Card} icon="wallet" title="Budget">
      <p class="note">No budget set. Add one to get a Windows notification before the bill runs over.</p>
      <a class="link-btn" href="#settings/bill">Set a budget</a>
    <//>`;
  }
  const pct = Math.round(cost / b * 100);
  return html`<${Card} icon="wallet" title="Budget" action=${html`<${Pill} kind=${state === 'ok' ? 'good' : state}>${BUDGET_WORDS[state]}<//>`}>
    <div class="figure"><span class="big">${pct}<small>%</small></span><span class="note">of ${money(cfg, b)} used</span></div>
    <div class=${'meter ' + state} role="img" aria-label=${pct + '% of the budget used' + (projCost !== null ? ', projected ' + money(cfg, projCost) : '')}>
      <div class="fill" style=${{ width: Math.min(100, cost / b * 100).toFixed(1) + '%' }}></div>
      ${projCost !== null && html`<div class="mark" style=${{ left: `calc(${Math.min(100, projCost / b * 100).toFixed(1)}% - 1px)` }} title=${'Projected ' + money(cfg, projCost)}></div>`}
    </div>
    <div class="note">${projCost !== null ? 'The line is where the bill is heading.' : 'The projection needs 3 days of logging.'}</div>
    <${Rows} rows=${[
      ['Used', money(cfg, cost)],
      ['Projected', projCost !== null ? money(cfg, projCost) : '–'],
      ['Left', money(cfg, Math.max(0, b - cost))],
    ]} />
  <//>`;
}

// Time away from the PC this period, in plain sentences: what idle time cost, whether the
// graphics card kept working, and what Windows' sleep setting would change.
function AwayCard({ cfg, t, word, priced }) {
  const x = idleInsight(cfg, t, cfg.sleepAfterMin);
  const amount = (kwh, cost) => priced ? money(cfg, cost) : fmtKWh(kwh) + ' kWh';
  const where = 'Windows Settings > System > Power';
  return html`<${Card} icon="moon" title="Time away from the PC" sub=${'This ' + word + ' · no keyboard or mouse for ' + cfg.idleMinutes + '+ minutes'} class="mb">
    <div class="insights">
      <p>${x.idleH > 0
        ? html`The PC sat idle for <b>${fmtDur(x.idleH)}</b>, which cost <b>${amount(x.idleKWh, x.idleCost)}</b>: ${Math.round(x.share * 100)}% of ${priced ? 'the bill' : 'its energy'} so far.`
        : 'No idle time yet this ' + word + '.'}</p>
      ${x.awakeH >= 1 / 60 && html`<p><${Pill} kind="warn">Graphics card busy while away<//>
        For <b>${fmtDur(x.awakeH)}</b> of that, the graphics card kept working (${amount(x.awakeKWh, x.awakeCost)}): a game or app was probably left running.</p>`}
      ${x.advice === 'never' && html`<p>Windows is set to <b>never sleep</b>. Letting it sleep after 15–30 minutes would have saved up to about
        <b>${amount(x.saveKWh, x.saveCost)}</b>. Change it in ${where}.</p>`}
      ${x.advice === 'late' && html`<p>Windows puts the PC to sleep <b>${sleepWords(cfg.sleepAfterMin)}</b>. A shorter time, like 30 minutes,
        would have saved up to about <b>${amount(x.saveKWh, x.saveCost)}</b>. Change it in ${where}.</p>`}
      ${x.advice === 'ok' && html`<p>Windows puts the PC to sleep <b>${sleepWords(cfg.sleepAfterMin)}</b>, which keeps idle time short.</p>`}
    </div>
  <//>`;
}

export function Bill({ data, games }) {
  const cfg = data.config, n = data.now, now = new Date();
  const per = currentPeriod(cfg, data.days, now, data.hours || []);
  const { c, t } = per;
  const priced = hasPrice(cfg);
  const startKey = dateKey(c.start), endKey = dateKey(c.end), todayKey = dateKey(now);
  const word = periodWord(cfg);

  // Where this period's energy went. CPU and GPU are measured inside the PC; the rest of the
  // system and the power supply's loss is what's left of the wall figure.
  // Each day's parts are priced at that day's average price (time bands make it vary by hour).
  const split = { gpu: 0, cpu: 0, rest: 0, mon: 0, idle: 0, gpuC: 0, cpuC: 0, restC: 0, monC: 0, idleC: 0 };
  const hourly = hourlyCosts(cfg, data.hours || []);
  for (const [date, , cpu, gpu, wall, , idleKWh = 0, mon = 0] of data.days) {
    if (date < startKey || date >= endKey) continue;
    const r = wall > 0 ? (dayCost(cfg, date, wall, hourly) || 0) / wall : 0;
    const rest = Math.max(0, wall - cpu - gpu - mon);
    split.gpu += gpu; split.cpu += cpu; split.rest += rest; split.mon += mon; split.idle += idleKWh;
    split.gpuC += gpu * r; split.cpuC += cpu * r; split.restC += rest * r; split.monC += mon * r; split.idleC += idleKWh * r;
  }
  const play = games ? playStats(cfg, games, startKey, endKey) : null;
  const share = kwh => t.wall > 0 ? Math.round(kwh / t.wall * 100) + '%' : '–';
  const tiles = [
    { name: 'GPU', kwh: split.gpu, cost: split.gpuC, c: 'var(--s-gpu)' },
    { name: 'CPU', kwh: split.cpu, cost: split.cpuC, c: 'var(--s-cpu)' },
    { name: 'Rest of system + PSU loss', kwh: split.rest, cost: split.restC, c: 'var(--s-rest)' },
    cfg.monitorWatts > 0 && { name: 'Monitor', kwh: split.mon, cost: split.monC, c: 'var(--s-mon)' },
    data.config.idleTimerOk && { name: `While idle (${cfg.idleMinutes}+ min)`, kwh: split.idle, cost: split.idleC, part: fmtDur(t.idleH) + ' idle' },
    play && { name: 'While gaming', kwh: play.kwh, cost: play.cost, part: fmtDur(play.hours) + ' played' },
  ].filter(Boolean);

  // kWh per hour of the day this period, to show when the PC costs most.
  const hourKWh = new Array(24).fill(0), hourCost = new Array(24).fill(0);
  for (const [date, hour, wall] of data.hours || []) {
    if (date < startKey || date >= endKey) continue;
    hourKWh[hour] += wall;
    hourCost[hour] += costOf(cfg, date, wall, hour) || 0;
  }
  const hourTotal = hourKWh.reduce((a, b) => a + b, 0);
  const hourItems = hourKWh.map((v, h) => ({
    v, label: h % 3 === 0 ? pad(h) + ':00' : '',
    tip: html`<div class="t-head">${pad(h)}:00 – ${pad((h + 1) % 24)}:00</div>
      <${TipRow} color="var(--s-wall)" label="Whole PC" value=${fmtKWh(v) + ' kWh'} />
      <${TipRow} label="Share of period" value=${(hourTotal > 0 ? Math.round(v / hourTotal * 100) : 0) + '%'} />
      ${priced && html`<${TipRow} label="Cost" value=${'≈ ' + money(cfg, hourCost[h])} />`}`,
  }));

  const cycles = [...cycleTotals(cfg, data.days, data.hours || []).entries()].sort((a, b) => b[0] - a[0]);
  const currentK = cycleIndex(cfg, now);
  const showCo2 = cfg.co2KgPerKWh > 0;
  const rate = rateFor(cfg.prices, todayKey, now.getHours());
  const banded = hasBands(priceOn(cfg.prices, todayKey));
  const change = banded ? nextChange(cfg.prices, todayKey, now.getHours()) : null;
  const kg = co2(cfg, t.wall);

  return html`
    <${PageTop} title="Bill & budget" sub=${cycleLabel(cfg, c) + ' · day ' + per.dayNo + ' of ' + c.days}>
      <a class="chip" href="#settings/bill">${priced ? money(cfg, rate) + ' per kWh' + (banded && change !== null ? ' until ' + fmtHour(change) : '') : 'Set your price'}</a>
    <//>

    <div class="grid g21">
      <${Card} icon="receipt" title="Electricity bill" sub=${'So far this ' + word}>
        ${priced ? html`
          <div class="figure"><span class="hero">${money(cfg, t.cost)}</span></div>
          <div class="note">${fmtKWh(t.wall)} kWh${kg !== null ? ' · ≈ ' + fmtCo2(kg) : ''}</div>`
        : html`
          <div class="figure"><span class="hero">${fmtKWh(t.wall)}<small>kWh</small></span></div>
          <div class="note">Set your electricity price to see the bill build up. <a class="link-btn" href="#settings/bill">Set price</a></div>`}
        <div class="progress" title=${per.dayNo + ' of ' + c.days + ' days'}><div style=${{ width: Math.min(100, per.dayNo / c.days * 100).toFixed(1) + '%' }}></div></div>
        <div class="note">Day ${per.dayNo} of ${c.days}</div>
        <${Rows} rows=${[
          ['Projected for the whole ' + word, per.projCost !== null ? money(cfg, per.projCost) : per.projKWh !== null ? fmtKWh(per.projKWh) + ' kWh' : 'needs 3 days of logging'],
          ['Right now', n ? (priced ? money(cfg, n.wallW / 1000 * rate) + ' per hour at ' : '') + Math.round(n.wallW) + ' W' : '–'],
          ['PC on this ' + word, fmtDur(t.on)],
        ]} />
      <//>
      <${BudgetCard} cfg=${cfg} cost=${t.cost} projCost=${per.projCost} />
    </div>

    <${Card} icon="bolt" title="Where the energy went" sub=${'This ' + word + '. GPU, CPU, the rest' + (cfg.monitorWatts > 0 ? ' and the monitor' : '') + ' add up to the total; idle and gaming time are part of it.'} class="mb">
      <div class="tiles">
        ${tiles.map(x => html`<div class="tile" style=${x.c ? { '--c': x.c } : null}>
          <div class="k">${x.c ? html`<i class="key" style=${{ background: x.c }}></i>` : null}${x.name}</div>
          <div class="v">${fmtKWh(x.kwh)}<small>kWh</small></div>
          <div class="n">${[x.part, share(x.kwh) + ' of the total', priced && money(cfg, x.cost)].filter(Boolean).join(' · ')}</div>
        </div>`)}
      </div>
    <//>

    ${data.config.idleTimerOk && html`<${AwayCard} cfg=${cfg} t=${t} word=${word} priced=${priced} />`}

    <div class="grid g2">
      <${Card} icon="calendar" title="Per day" sub="kWh at the wall">
        <${PeriodDays} data=${data} />
      <//>
      <${Card} icon="clock" title="By hour of day" sub=${'kWh this ' + word + ', added up for each hour'}>
        <${BarChart} items=${hourItems} min=${0.05} height=${200} empty="No hourly data for this period yet" />
      <//>
    </div>

    <${Card} icon="chart" title=${isCalendar(cfg) ? 'By month' : 'By bill period'} sub="Everything logged">
      ${!cycles.length ? html`<div class="empty">Nothing logged yet</div>` : html`<div class="table-wrap"><table>
        <tr><th>${isCalendar(cfg) ? 'Month' : 'Period'}</th><th>Days logged</th><th>Hours on</th><th>Hours idle</th>
          <th>CPU kWh</th><th>GPU kWh</th><th>Wall kWh</th>${showCo2 && html`<th>CO₂</th>`}${priced && html`<th>Idle cost</th><th>Cost</th>`}</tr>
        ${cycles.map(([k, x]) => html`<tr>
          <td>${cycleLabel(cfg, cycleAt(cfg, k))}${k === currentK ? ' (so far)' : ''}</td><td>${x.days}</td>
          <td>${x.on.toFixed(1)}</td><td>${x.idleH.toFixed(1)}</td><td>${fmtKWh(x.cpu)}</td><td>${fmtKWh(x.gpu)}</td>
          <td><b>${fmtKWh(x.wall)}</b></td>${showCo2 && html`<td>${fmtCo2(co2(cfg, x.wall))}</td>`}
          ${priced && html`<td>${money(cfg, x.idleCost)}</td><td><b>${money(cfg, x.cost)}</b></td>`}</tr>`)}
      </table></div>`}
    <//>`;
}
