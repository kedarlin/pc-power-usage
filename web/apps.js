// Apps: which programs the power goes to. The logger shares each reading's power above idle
// between the programs using the processor and the graphics card (/api/apps); the base draw of
// a PC that's on is nobody's, and is shown as such.
import { html, useState, useEffect } from './vendor/preact-htm.js';
import { PageTop, Card, Pill, HBars, TipRow, SegBar } from './ui.js';
import {
  dateKey, fmtKWh, fmtEnergy, money, hasPrice, appTotals, appLean, cycleOf, cycleLabel, periodWord, DAY_MS,
} from './lib.js';

const LEAN = { gpu: 'Mostly graphics card', cpu: 'Mostly processor', both: 'Both' };
const SHOWN = 15;
const MIN_KWH = 0.0001;   // apps under 0.1 Wh aren't listed
const watts = w => (w < 10 ? w.toFixed(1) : Math.round(w)) + ' W';

function useApps() {
  const [apps, setApps] = useState(null);
  const [failed, setFailed] = useState(false);
  useEffect(() => {
    let timer, stopped = false;
    const loop = async () => {
      try {
        const r = await fetch('/api/apps', { cache: 'no-store' });
        if (!r.ok) throw new Error('HTTP ' + r.status);
        setApps(await r.json()); setFailed(false);
      } catch (e) { setFailed(true); }
      if (!stopped) timer = setTimeout(loop, 5000);
    };
    loop();
    return () => { stopped = true; clearTimeout(timer); };
  }, []);
  return { apps, failed };
}

export function Apps({ data }) {
  const { apps, failed } = useApps();
  const [range, setRange] = useState('today');
  const [showAll, setShowAll] = useState(false);
  const cfg = data.config, priced = hasPrice(cfg), now = new Date();

  if (!apps) {
    return html`<${PageTop} title="Apps" /><${Card}><div class="empty">
      ${failed ? 'Couldn’t load the apps. If this stays, restart the logger: it may have been started before per-app power was added.' : 'Loading…'}</div><//>`;
  }

  const c = cycleOf(cfg, now);
  const ranges = {
    today: { name: 'Today', from: dateKey(now) },
    week: { name: '7 days', from: dateKey(new Date(now - 6 * DAY_MS)) },
    period: { name: 'This ' + periodWord(cfg), from: dateKey(c.start), sub: cycleLabel(cfg, c) },
  };
  const r = ranges[range];
  const to = dateKey(new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1));
  const tot = appTotals(cfg, data.days, data.hours || [], apps.days, r.from, to);
  const base = Math.max(0, tot.pcKWh - tot.appsKWh);
  const listed = tot.apps.filter(t => t.kwh >= MIN_KWH);
  const list = showAll ? listed : listed.slice(0, SHOWN);

  const nowRows = apps.now.filter(([, cpu, gpu]) => cpu + gpu >= 0.1).map(([name, cpu, gpu]) => ({
    id: name, label: name, v: cpu + gpu, valueText: watts(cpu + gpu),
    tip: html`<div class="t-head">${name}</div>
      <${TipRow} color="var(--s-cpu)" label="Processor" value=${watts(cpu)} />
      <${TipRow} color="var(--s-gpu)" label="Graphics card" value=${watts(gpu)} />`,
  }));

  return html`
    <${PageTop} title="Apps" sub="Which programs the power goes to">
      ${!apps.tracking && html`<${Pill} kind="warn">Turned off<//>`}
    <//>

    ${!apps.tracking && html`<${Card} icon="apps" title="Power per app is turned off" class="mb">
      <p class="note">Nothing new is recorded until it's turned back on. What was recorded before is still shown below.</p>
      <a class="link-btn" href="#settings/pc">Open settings</a>
    <//>`}

    <div class="grid g2">
      <${Card} icon="bolt" title="Right now" sub="Power above idle, at the wall">
        ${nowRows.length ? html`<${HBars} rows=${nowRows} />`
          : html`<div class="empty">${apps.tracking ? 'Nothing busy right now' : 'Turned off'}</div>`}
      <//>
      <${Card} icon="chart" title="Where it went" sub=${r.sub || r.name}>
        <div class="figure"><span class="big">${fmtKWh(tot.pcKWh)}<small>kWh</small></span>
          <span class="note">the PC drew</span></div>
        <${SegBar} label="Apps and base draw" parts=${[
          { name: 'Apps, processor', value: tot.apps.reduce((a, t) => a + t.cpu, 0) * 1000, color: 'var(--s-cpu)' },
          { name: 'Apps, graphics card', value: tot.apps.reduce((a, t) => a + t.gpu, 0) * 1000, color: 'var(--s-gpu)' },
          { name: 'Base draw', value: base * 1000, color: 'var(--muted)' },
        ]} />
        <p class="note">${fmtEnergy(tot.appsKWh)} went to apps. The other ${fmtEnergy(base)} is the base draw:
          the processor and graphics card at idle, the other parts, the power supply's loss on those and the monitor.
          It's what the PC uses just being on, so it isn't counted against any app.</p>
      <//>
    </div>

    <${Card} icon="apps" title="By app" sub=${r.sub || r.name}
      action=${html`<div class="seg-ctl" role="group" aria-label="Range">
        ${Object.entries(ranges).map(([id, x]) => html`<button type="button" aria-pressed=${String(id === range)}
          onClick=${() => { setRange(id); setShowAll(false); }}>${x.name}</button>`)}
      </div>`}>
      ${!listed.length ? html`<div class="empty">Nothing recorded for ${r.name.toLowerCase()} yet</div>` : html`<div class="table-wrap"><table>
        <tr><th>App</th><th>Processor</th><th>Graphics card</th><th>Total</th>${priced && html`<th>Cost</th>`}<th>Mostly</th></tr>
        ${list.map(t => html`<tr>
          <td>${t.name}</td><td>${fmtEnergy(t.cpu)}</td><td>${fmtEnergy(t.gpu)}</td><td><b>${fmtEnergy(t.kwh)}</b></td>
          ${priced && html`<td>${money(cfg, t.cost)}</td>`}
          <td><span class=${'lean ' + appLean(t)}>${LEAN[appLean(t)]}</span></td></tr>`)}
      </table></div>
      ${listed.length > SHOWN && html`<button type="button" class="ghost" onClick=${() => setShowAll(!showAll)}>
        ${showAll ? 'Show fewer' : 'Show all ' + listed.length}</button>`}
      <p class="note">“Mostly graphics card” for a game means the graphics card did most of the work;
        “Mostly processor” can mean the processor is what holds it back. Apps under 0.1 Wh aren't listed, and on past days
        apps under half a watt-hour are added up as “Other apps”.</p>`}
    <//>`;
}
