// Settings: colours, the electricity bill, and game tracking. Switches save the moment they're
// clicked; the bill form saves with its button. Every open tab updates straight away.
import { html, useState, useEffect } from './vendor/preact-htm.js';
import { PageTop, Card, saveSettings } from './ui.js';
import { dateKey, parseKey, fmtDay, SOURCE_NAMES, plural } from './lib.js';

const THEMES = [
  { id: 'auto', name: 'Automatic', note: 'Sand by day, Midnight when Windows is dark', colors: ['#f3eee5', '#1b1d24', '#00897b', '#5b9cf0'] },
  { id: 'sand', name: 'Sand', note: 'Warm paper and teal', colors: ['#f3eee5', '#fffdf9', '#00897b', '#d9622b'] },
  { id: 'sage', name: 'Sage', note: 'Cool green and white', colors: ['#ecf0eb', '#ffffff', '#2e7d4f', '#3d7fd0'] },
  { id: 'midnight', name: 'Midnight', note: 'Dark, with blue', colors: ['#111318', '#1b1d24', '#5b9cf0', '#e8722f'] },
];

// Runs a save and reports how it went: [busy, error, run]
function useSave(refresh) {
  const [state, setState] = useState({ busy: false, error: '', ok: false });
  const run = async body => {
    setState({ busy: true, error: '', ok: false });
    try {
      await saveSettings(body);
      await refresh();
      setState({ busy: false, error: '', ok: true });
      return true;
    } catch (e) {
      setState({ busy: false, error: 'Couldn’t save: ' + e.message, ok: false });
      return false;
    }
  };
  return [state, run];
}

const Switch = ({ on, label, onChange, disabled }) => html`
  <button type="button" class="switch" role="switch" aria-checked=${String(on)} aria-label=${label} disabled=${disabled} onClick=${() => onChange(!on)}></button>`;

function Appearance({ config, refresh }) {
  const [st, save] = useSave(refresh);
  const pick = id => {
    document.documentElement.dataset.theme = id;   // show it at once; the save makes it stick
    save({ theme: id });
  };
  return html`<${Card} icon="sliders" title="Colours" sub="Applies to every open dashboard tab" class="mb">
    <div class="themes">
      ${THEMES.map(t => html`<button type="button" class="theme" aria-pressed=${String(config.theme === t.id)} onClick=${() => pick(t.id)}>
        <span class="swatch">${t.colors.map(c => html`<i style=${{ background: c }}></i>`)}</span>
        <span><b>${t.name}</b><br /><span class="note">${t.note}</span></span>
      </button>`)}
    </div>
    ${st.error && html`<p class="error">${st.error}</p>`}
  <//>`;
}

// The bill form keeps its own draft; it follows changes made elsewhere until you start editing.
const draftOf = c => ({
  currency: c.currency, prices: c.prices.map(p => ({ ...p })), billCycleMonths: String(c.billCycleMonths), billCycleStart: c.billCycleStart,
  budget: c.budget > 0 ? String(c.budget) : '', idleMinutes: String(c.idleMinutes), monitorWatts: c.monitorWatts > 0 ? String(c.monitorWatts) : '',
  co2KgPerKWh: c.co2KgPerKWh > 0 ? String(c.co2KgPerKWh) : '',
});

function BillSettings({ config, refresh }) {
  const [draft, setDraft] = useState(() => draftOf(config));
  const [dirty, setDirty] = useState(false);
  const [newRate, setNewRate] = useState('');
  const [newFrom, setNewFrom] = useState(dateKey(new Date()));
  const [err, setErr] = useState('');
  const [st, save] = useSave(refresh);
  const key = JSON.stringify(draftOf(config));
  useEffect(() => { if (!dirty) setDraft(draftOf(config)); }, [key]);
  const set = (k, v) => { setDraft({ ...draft, [k]: v }); setDirty(true); };

  // Adds the typed price; the first price covers every day, so it needs no date.
  const addPrice = () => {
    const rate = parseFloat(newRate);
    if (!(rate >= 0) || !isFinite(rate)) { setErr('Enter the price per kWh as a number, e.g. 8 or 7.5.'); return null; }
    const from = draft.prices.length ? newFrom : '';
    if (draft.prices.length && !from) { setErr('Pick the date the new price applies from.'); return null; }
    const prices = [...draft.prices.filter(p => p.from !== from), { from, rate }].sort((a, b) => a.from.localeCompare(b.from));
    setDraft({ ...draft, prices }); setDirty(true); setNewRate(''); setErr('');
    return prices;
  };
  const submit = async e => {
    e.preventDefault();
    // A price typed but not added yet counts, so "type a price, press Save" just works.
    let prices = draft.prices;
    if (newRate.trim() !== '') { prices = addPrice(); if (!prices) return; }
    const ok = await save({
      currency: draft.currency, prices, billCycleMonths: Number(draft.billCycleMonths), billCycleStart: draft.billCycleStart,
      // Empty boxes mean "off"; idle time falls back to 10 minutes.
      budget: Number(draft.budget) || 0, idleMinutes: Number(draft.idleMinutes) || 10,
      monitorWatts: Number(draft.monitorWatts) || 0, co2KgPerKWh: Number(draft.co2KgPerKWh) || 0,
    });
    if (ok) setDirty(false);
  };

  return html`<${Card} icon="receipt" title="Electricity bill" sub="Price, bill period, budget and what counts" class="mb">
    <form onSubmit=${submit} novalidate>
      <div class="section-title">Price per unit (kWh)</div>
      <p class="help">The price per kWh on your bill. With slabs, use the rate of the highest slab your home reaches:
        the PC's units come on top of everything else. Leave out fixed charges.</p>
      <div class="form-row">
        <label class="field" style="flex:0 1 120px">Currency
          <input value=${draft.currency} maxlength="10" placeholder="e.g. Rs " onInput=${e => set('currency', e.target.value)} /></label>
      </div>
      ${draft.prices.length ? html`<div class="table-wrap"><table>
        <tr><th>Applies from</th><th>Price per kWh</th><th></th></tr>
        ${draft.prices.map((p, i) => html`<tr>
          <td>${p.from ? fmtDay(parseKey(p.from)) + ' ' + p.from.slice(0, 4) : 'the start'}</td><td>${draft.currency + p.rate}</td>
          <td><button type="button" class="ghost" onClick=${() => set('prices', draft.prices.filter((_, j) => j !== i))}>Remove</button></td></tr>`)}
      </table></div>` : html`<p class="note">No price set yet.</p>`}
      <div class="form-row">
        <label class="field">${draft.prices.length ? 'New price per kWh' : 'Price per kWh'}
          <input type="number" min="0" step="any" inputmode="decimal" placeholder="e.g. 8" value=${newRate} onInput=${e => setNewRate(e.target.value)} /></label>
        ${draft.prices.length > 0 && html`<label class="field">Applies from
          <input type="date" value=${newFrom} onInput=${e => setNewFrom(e.target.value)} /></label>`}
        <button type="button" onClick=${addPrice}>Add price</button>
      </div>

      <div class="section-title">Bill period</div>
      <div class="form-row">
        <label class="field">You're billed every
          <select value=${draft.billCycleMonths} onChange=${e => set('billCycleMonths', e.target.value)}>
            <option value="1">month</option><option value="2">2 months</option></select></label>
        <label class="field">A bill period started on
          <input type="date" value=${draft.billCycleStart} onInput=${e => set('billCycleStart', e.target.value)} /></label>
      </div>
      <p class="help">The start date of any bill, such as the last meter reading. Empty = calendar months.</p>

      <div class="section-title">Budget, idle time, monitor and CO₂</div>
      <div class="form-row">
        <label class="field">Budget per bill period
          <input type="number" min="0" step="any" placeholder="0 = off" value=${draft.budget} onInput=${e => set('budget', e.target.value)} /></label>
        <label class="field">Idle after (minutes)
          <input type="number" min="1" max="1440" step="1" value=${draft.idleMinutes} onInput=${e => set('idleMinutes', e.target.value)} /></label>
        <label class="field">Monitor power (W)
          <input type="number" min="0" max="1000" step="any" placeholder="0 = leave out" value=${draft.monitorWatts} onInput=${e => set('monitorWatts', e.target.value)} /></label>
        <label class="field">kg CO₂ per kWh
          <input type="number" min="0" max="5" step="any" placeholder="0 = hide" value=${draft.co2KgPerKWh} onInput=${e => set('co2KgPerKWh', e.target.value)} /></label>
      </div>
      <p class="help">A Windows notification comes when the projected bill goes over the budget, and again if the bill
        reaches it. The PC counts as idle after that long without keyboard or mouse input. The monitor is counted only
        while you're at the PC (often 15–40 W). India's grid emits about 0.7 kg CO₂ per kWh.</p>

      <p class="error" role="alert">${err || st.error}</p>
      <div class="actions">
        ${st.ok && !dirty && html`<span class="saved">Saved</span>`}
        ${dirty && html`<button type="button" class="ghost" onClick=${() => { setDraft(draftOf(config)); setDirty(false); setErr(''); }}>Undo changes</button>`}
        <button type="submit" class="primary" disabled=${st.busy}>Save</button>
      </div>
    </form>
  <//>`;
}

function GameSettings({ games, refresh }) {
  const [st, save] = useSave(refresh);
  const [folder, setFolder] = useState('');
  if (!games) return html`<${Card} icon="game" title="Game tracking"><div class="empty">Loading…</div><//>`;
  const enabled = games.launchers.filter(l => l.enabled).map(l => l.id);
  const folders = games.folders.map(f => f.path);
  const addFolder = async e => {
    e.preventDefault();
    if (folder.trim() && await save({ gamesFolders: [...folders, folder.trim()] })) setFolder('');
  };

  return html`<${Card} icon="game" title="Game tracking" sub="Where games are found. Changes apply at once." class="mb">
    <div class="section-title">Game launchers</div>
    <p class="help">Games installed by these launchers are found automatically, read from the launcher's own list on this PC.</p>
    <div class="list">${games.launchers.map(l => html`<div class="li">
      <${Switch} on=${l.enabled} label=${l.name} disabled=${st.busy}
        onChange=${on => save({ gameLaunchers: on ? [...enabled, l.id] : enabled.filter(x => x !== l.id) })} />
      <div class="grow"><b>${l.name}</b></div>
      <span class="note">${l.enabled ? (l.games ? plural(l.games, 'game') + ' found' : 'no games found') : 'off'}</span>
    </div>`)}</div>

    <div class="section-title">Games folders</div>
    <p class="help">For games that aren't from a launcher. Each folder inside is one game, named after the folder: <b>D:\\Games\\Elden Ring</b> is "Elden Ring". You can use <b>%USERPROFILE%</b>.</p>
    <div class="list">
      ${games.folders.map(f => html`<div class="li">
        <div class="grow">${f.path}${f.path !== f.full && html`<div class="note">${f.full}</div>`}</div>
        ${!f.found && html`<span class="pill over">Not found</span>`}
        <button type="button" class="ghost" disabled=${st.busy} onClick=${() => save({ gamesFolders: folders.filter(x => x !== f.path) })}>Remove</button>
      </div>`)}
      ${!games.folders.length && html`<p class="note">No folders yet.</p>`}
    </div>
    <form class="form-row" onSubmit=${addFolder}>
      <label class="field" style="flex:1 1 320px">Add a folder
        <input value=${folder} placeholder="e.g. D:\\Games" onInput=${e => setFolder(e.target.value)} /></label>
      <button type="submit" disabled=${st.busy || !folder.trim()}>Add folder</button>
    </form>
    <p class="help">Paste the path from File Explorer's address bar. (A browser can't open a folder picker that tells the page the full path.)</p>

    <div class="section-title">Games found (${games.installed.length})</div>
    <p class="help">Stop tracking anything that isn't a game, like a tool that runs all day. Its past record stays.</p>
    <div class="list">
      ${games.installed.map(g => html`<div class="li">
        <div class="grow"><b>${g.name}</b> <span class="tag">${SOURCE_NAMES[g.source] || g.source}</span></div>
        <button type="button" class="ghost" disabled=${st.busy} onClick=${() => save({ gamesIgnored: [...games.ignored, g.name] })}>Don't track</button>
      </div>`)}
      ${!games.installed.length && html`<p class="note">None yet. Turn on a launcher or add a folder.</p>`}
    </div>
    ${games.ignored.length > 0 && html`
      <div class="section-title">Not tracked</div>
      <div class="list">${games.ignored.map(name => html`<div class="li">
        <div class="grow">${name}</div>
        <button type="button" class="ghost" disabled=${st.busy} onClick=${() => save({ gamesIgnored: games.ignored.filter(x => x !== name) })}>Track again</button>
      </div>`)}</div>`}
    <p class="error" role="alert">${st.error}</p>
  <//>`;
}

export function Settings({ data, games, refresh }) {
  const c = data.config;
  return html`
    <${PageTop} title="Settings" sub="Saved to config.json on this PC" />
    <${Appearance} config=${c} refresh=${refresh} />
    <${BillSettings} config=${c} refresh=${refresh} />
    <${GameSettings} games=${games} refresh=${refresh} />
    <${Card} icon="bolt" title="Hardware estimates" sub="Edit these in config.json; see the README for how to tune them">
      <div class="rows">
        <div class="r"><span>CPU power</span><b>${c.cpuIdleWatts} W idle – ${c.cpuMaxWatts} W at full load</b></div>
        <div class="r"><span>Rest of the system</span><b>${c.otherWatts} W</b></div>
        <div class="r"><span>Power supply efficiency</span><b>${Math.round(c.psuEfficiency * 100)}%</b></div>
        <div class="r"><span>Reading every</span><b>${c.sampleSeconds} s</b></div>
        <div class="r"><span>Idle detection</span><b>${c.idleTimerOk ? 'on' : 'not available on this PC'}</b></div>
      </div>
    <//>`;
}
