// Settings, in tabs: colours, the electricity bill, game tracking, the PC's hardware, and (in the
// desktop app only) the app itself. Switches save the moment they're clicked; forms save with
// their button. Every open dashboard tab updates straight away.
import { html, useState, useEffect } from './vendor/preact-htm.js';
import { PageTop, Card, saveSettings } from './ui.js';
import { dateKey, parseKey, fmtDay, fmtW, fmtHour, inBand, calibrate, SOURCE_NAMES, plural } from './lib.js';

// The desktop app shows the dashboard in WebView2, which gives the page this message channel to
// the app. In a normal browser it's missing, and so is the App tab.
const desktop = window.chrome && window.chrome.webview;
const GPU_DRIVERS = { nvidia: 'NVIDIA', amd: 'AMD', 'nvidia+amd': 'NVIDIA and AMD' };

const TABS = [
  { id: 'look', name: 'Look' },
  { id: 'bill', name: 'Electricity bill' },
  { id: 'games', name: 'Games' },
  { id: 'pc', name: 'Your PC' },
  { id: 'app', name: 'App', desktopOnly: true },
].filter(t => !t.desktopOnly || desktop);
// The tab is in the URL after the page (#settings/bill), so other pages can link straight to it.
const tabFromHash = () => {
  const t = location.hash.split('/')[1];
  return TABS.some(x => x.id === t) ? t : TABS[0].id;
};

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

// "18:00-22:00 Rs 12, other hours Rs 8", for screen readers.
const bandSummary = (p, cur) => (p.bands || []).map(b => fmtHour(b.from) + ' to ' + fmtHour(b.to) + ' ' + cur + b.rate).concat('other hours ' + cur + p.rate).join(', ');

// The bill form keeps its own draft; it follows changes made elsewhere until you start editing.
const draftOf = c => ({
  currency: c.currency, prices: c.prices.map(p => ({ ...p, bands: (p.bands || []).map(b => ({ ...b })) })), billCycleMonths: String(c.billCycleMonths), billCycleStart: c.billCycleStart,
  budget: c.budget > 0 ? String(c.budget) : '', co2KgPerKWh: c.co2KgPerKWh > 0 ? String(c.co2KgPerKWh) : '',
});

function BillSettings({ config, refresh }) {
  const [draft, setDraft] = useState(() => draftOf(config));
  const [dirty, setDirty] = useState(false);
  const [newRate, setNewRate] = useState('');
  const [newFrom, setNewFrom] = useState(dateKey(new Date()));
  const [band, setBand] = useState({ from: '18', to: '22', rate: '' });
  const [err, setErr] = useState('');
  const [st, save] = useSave(refresh);
  const key = JSON.stringify(draftOf(config));
  useEffect(() => { if (!dirty) setDraft(draftOf(config)); }, [key]);
  const set = (k, v) => { setDraft({ ...draft, [k]: v }); setDirty(true); };

  // Adds the typed price; the first price covers every day, so it needs no date. A new price
  // keeps the newest one's times of day, which usually stay when a tariff's prices change.
  const addPrice = () => {
    const rate = parseFloat(newRate);
    if (!(rate >= 0) || !isFinite(rate)) { setErr('Enter the price per kWh as a number, e.g. 8 or 7.5.'); return null; }
    const from = draft.prices.length ? newFrom : '';
    if (draft.prices.length && !from) { setErr('Pick the date the new price applies from.'); return null; }
    const last = draft.prices[draft.prices.length - 1];
    const bands = last ? (last.bands || []).map(b => ({ ...b })) : [];
    const prices = [...draft.prices.filter(p => p.from !== from), { from, rate, bands }].sort((a, b) => a.from.localeCompare(b.from));
    setDraft({ ...draft, prices }); setDirty(true); setNewRate(''); setErr('');
    return prices;
  };

  // Time-of-use prices: hours of the day with their own price, on the newest price.
  const newest = draft.prices[draft.prices.length - 1];
  const bands = newest ? newest.bands || [] : [];
  const withBands = (prices, list) => prices.map((p, i) => i === prices.length - 1 ? { ...p, bands: list } : p);
  const addBand = (prices = draft.prices) => {
    const cur = prices[prices.length - 1].bands || [];
    const b = { from: +band.from, to: +band.to, rate: parseFloat(band.rate) };
    if (!(b.rate >= 0) || !isFinite(b.rate)) { setErr('Enter the price for those hours as a number, e.g. 12.'); return null; }
    if (b.from === b.to % 24) { setErr('Pick an end time different from the start time.'); return null; }
    if (cur.length >= 12) { setErr('That is the most times of day a price can have (12).'); return null; }
    for (let h = 0; h < 24; h++) {
      if (inBand(b, h) && cur.some(x => inBand(x, h))) { setErr('The hour from ' + fmtHour(h) + ' already has its own price. Remove it first, or pick other hours.'); return null; }
    }
    const next = withBands(prices, [...cur, b].sort((x, y) => x.from - y.from));
    setDraft({ ...draft, prices: next }); setDirty(true); setBand({ ...band, rate: '' }); setErr('');
    return next;
  };
  const removeBand = i => set('prices', withBands(draft.prices, bands.filter((_, j) => j !== i)));

  const submit = async e => {
    e.preventDefault();
    // A price (or a time-of-day price) typed but not added yet counts, so "type it, press Save"
    // just works.
    let prices = draft.prices;
    if (newRate.trim() !== '') { prices = addPrice(); if (!prices) return; }
    if (band.rate.trim() !== '' && prices.length) { prices = addBand(prices); if (!prices) return; }
    const ok = await save({
      currency: draft.currency, prices, billCycleMonths: Number(draft.billCycleMonths), billCycleStart: draft.billCycleStart,
      // Empty boxes mean "off".
      budget: Number(draft.budget) || 0, co2KgPerKWh: Number(draft.co2KgPerKWh) || 0,
    });
    if (ok) setDirty(false);
  };

  return html`<${Card} icon="receipt" title="Electricity bill" sub="Price, bill period, budget and CO₂" class="mb">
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
          <td>${p.from ? fmtDay(parseKey(p.from)) + ' ' + p.from.slice(0, 4) : 'the start'}</td>
          <td>${draft.currency + p.rate}${p.bands && p.bands.length ? html`<span class="note"> · ${p.bands.map(b => fmtHour(b.from) + '–' + fmtHour(b.to) + ' ' + draft.currency + b.rate).join(', ')}</span>` : ''}</td>
          <td><button type="button" class="ghost" onClick=${() => set('prices', draft.prices.filter((_, j) => j !== i))}>Remove</button></td></tr>`)}
      </table></div>` : html`<p class="note">No price set yet.</p>`}
      <div class="form-row">
        <label class="field">${draft.prices.length ? 'New price per kWh' : 'Price per kWh'}
          <input type="number" min="0" step="any" inputmode="decimal" placeholder="e.g. 8" value=${newRate} onInput=${e => setNewRate(e.target.value)} /></label>
        ${draft.prices.length > 0 && html`<label class="field">Applies from
          <input type="date" value=${newFrom} onInput=${e => setNewFrom(e.target.value)} /></label>`}
        <button type="button" onClick=${addPrice}>Add price</button>
      </div>

      ${newest && html`
        <div class="section-title">Prices by time of day <span class="note">(optional)</span></div>
        <p class="help">If your tariff costs more at peak hours or less at night (time-of-use), add those hours and
          their price. Hours you don't list cost ${draft.currency + newest.rate} per kWh. They apply to the newest price${newest.from ? ', from ' + fmtDay(parseKey(newest.from)) + ' ' + newest.from.slice(0, 4) : ''}.</p>
        <div class="band-strip" role="img" aria-label=${bandSummary(newest, draft.currency)}>
          ${Array.from({ length: 24 }, (_, h) => {
            const b = bands.find(x => inBand(x, h)), r = b ? b.rate : newest.rate;
            return html`<i class=${r > newest.rate ? 'hi' : r < newest.rate ? 'lo' : ''} title=${fmtHour(h) + '–' + fmtHour(h + 1) + ': ' + draft.currency + r + ' per kWh'}></i>`;
          })}
        </div>
        <div class="band-axis" aria-hidden="true"><span>00:00</span><span>06:00</span><span>12:00</span><span>18:00</span><span>24:00</span></div>
        ${bands.length > 0 && html`<div class="list parts">
          ${bands.map((b, i) => html`<div class="li">
            <span class="grow">${fmtHour(b.from)} – ${b.to === 24 ? '24:00' : fmtHour(b.to)}${b.to <= b.from ? ' (next day)' : ''}</span>
            <span class="watts">${draft.currency + b.rate} per kWh</span>
            <button type="button" class="ghost" onClick=${() => removeBand(i)}>Remove</button></div>`)}
        </div>`}
        <div class="form-row">
          <label class="field" style="flex:0 1 110px">From
            <select value=${band.from} onChange=${e => setBand({ ...band, from: e.target.value })}>
              ${Array.from({ length: 24 }, (_, h) => html`<option value=${String(h)}>${fmtHour(h)}</option>`)}</select></label>
          <label class="field" style="flex:0 1 110px">Until
            <select value=${band.to} onChange=${e => setBand({ ...band, to: e.target.value })}>
              ${Array.from({ length: 24 }, (_, i) => i + 1).map(h => html`<option value=${String(h)}>${h === 24 ? '24:00' : fmtHour(h)}</option>`)}</select></label>
          <label class="field">Price per kWh for those hours
            <input type="number" min="0" step="any" inputmode="decimal" placeholder="e.g. 12" value=${band.rate} onInput=${e => setBand({ ...band, rate: e.target.value })} /></label>
          <button type="button" onClick=${() => addBand()}>Add hours</button>
        </div>`}

      <div class="section-title">Bill period</div>
      <div class="form-row">
        <label class="field">You're billed every
          <select value=${draft.billCycleMonths} onChange=${e => set('billCycleMonths', e.target.value)}>
            <option value="1">month</option><option value="2">2 months</option></select></label>
        <label class="field">A bill period started on
          <input type="date" value=${draft.billCycleStart} onInput=${e => set('billCycleStart', e.target.value)} /></label>
      </div>
      <p class="help">The start date of any bill, such as the last meter reading. Empty = calendar months.</p>

      <div class="section-title">Budget and CO₂</div>
      <div class="form-row">
        <label class="field">Budget per bill period
          <input type="number" min="0" step="any" placeholder="0 = off" value=${draft.budget} onInput=${e => set('budget', e.target.value)} /></label>
        <label class="field">kg CO₂ per kWh
          <input type="number" min="0" max="5" step="any" placeholder="0 = hide" value=${draft.co2KgPerKWh} onInput=${e => set('co2KgPerKWh', e.target.value)} /></label>
      </div>
      <p class="help">A Windows notification comes when the projected bill goes over the budget, and again if the bill
        reaches it. India's grid emits about 0.7 kg CO₂ per kWh.</p>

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

// ---------- Your PC ----------
// Common parts, each with a typical power to guide the number. A part left empty isn't counted.
const PARTS = [
  { name: 'RAM', hint: 'About 3 W per stick, 5 W for DDR5' },
  { name: 'Storage drives', hint: 'SSD 2–5 W, hard drive 6–9 W each' },
  { name: 'Fans and cooling', hint: '1–3 W per fan, 5–10 W for a liquid cooler pump' },
  { name: 'RGB lighting', hint: 'Light strips and RGB fans, often 5–20 W' },
  { name: 'Keyboard', hint: '1–2 W, up to 5 W with RGB' },
  { name: 'Mouse', hint: 'About 0.5–2 W' },
  { name: 'USB devices', hint: 'Headset, webcam, hub: 1–5 W each' },
];
const isPreset = name => PARTS.some(p => p.name.toLowerCase() === name.toLowerCase());

// The common parts first (with their saved watts, if any), then the user's own.
const partRows = parts => [
  ...PARTS.map(p => {
    const saved = parts.find(x => x.name.toLowerCase() === p.name.toLowerCase());
    return { name: p.name, hint: p.hint, preset: true, watts: saved ? String(saved.watts) : '' };
  }),
  ...parts.filter(x => !isPreset(x.name)).map(x => ({ name: x.name, preset: false, watts: String(x.watts) })),
];

const pcDraftOf = c => ({
  cpuIdleWatts: String(c.cpuIdleWatts), cpuMaxWatts: String(c.cpuMaxWatts), otherWatts: String(c.otherWatts),
  psuPercent: String(Math.round(c.psuEfficiency * 1000) / 10), monitorWatts: c.monitorWatts > 0 ? String(c.monitorWatts) : '',
  idleMinutes: String(c.idleMinutes), sampleSeconds: String(c.sampleSeconds), parts: partRows(c.parts || []),
});

// A number from a form box, or a readable error. An empty box gives `empty`, if there is one.
function readNumber(text, label, min, max, empty) {
  const t = String(text).trim();
  if (t === '' && empty !== undefined) return empty;
  const n = Number(t);
  if (t === '' || !isFinite(n) || n < min || n > max) throw new Error(`${label} must be a number from ${min} to ${max}.`);
  return n;
}

// The form's values as settings to save. Throws a readable error for the first bad box.
function pcSettingsFrom(d) {
  const parts = [];
  for (const r of d.parts) {
    const name = r.name.trim();
    const empty = r.watts.trim() === '';
    if (!r.preset && !name && empty) continue;   // a row added but never filled in
    if (!name) throw new Error('Give each part you added a name.');
    if (empty) {
      if (r.preset) continue;
      throw new Error(`Enter the watts for ${name}, or remove it.`);
    }
    if (parts.some(p => p.name.toLowerCase() === name.toLowerCase())) throw new Error(`${name} is listed twice.`);
    parts.push({ name, watts: readNumber(r.watts, name, 0, 1000) });
  }
  const s = {
    cpuIdleWatts: readNumber(d.cpuIdleWatts, 'CPU power at idle', 0, 500),
    cpuMaxWatts: readNumber(d.cpuMaxWatts, 'CPU power at full load', 1, 1000),
    otherWatts: readNumber(d.otherWatts, 'Everything else', 0, 1000),
    parts,
    psuEfficiency: readNumber(d.psuPercent, 'Power supply efficiency (%)', 51, 100) / 100,
    monitorWatts: readNumber(d.monitorWatts, 'Monitor power', 0, 1000, 0),
    idleMinutes: readNumber(d.idleMinutes, 'Idle after (minutes)', 1, 1440),
    sampleSeconds: readNumber(d.sampleSeconds, 'Reading every (seconds)', 1, 60),
  };
  if (s.cpuMaxWatts < s.cpuIdleWatts) throw new Error('CPU power at full load can’t be lower than at idle.');
  return s;
}

// What the form adds up to at the wall, without the graphics card and monitor (null while a box
// is being typed in and doesn't hold a number yet).
function pcTotals(d) {
  const n = t => (String(t).trim() === '' ? 0 : Number(t));
  const rest = n(d.otherWatts) + d.parts.reduce((a, p) => a + n(p.watts), 0);
  const eff = n(d.psuPercent) / 100;
  const idle = (n(d.cpuIdleWatts) + rest) / eff, full = (n(d.cpuMaxWatts) + rest) / eff;
  return isFinite(idle) && isFinite(full) && eff > 0.5 ? { rest, idle, full } : null;
}

const WattsBox = ({ value, label, placeholder, onInput }) => html`
  <label class="watts"><input type="number" min="0" max="1000" step="any" inputmode="decimal" aria-label=${label}
    placeholder=${placeholder} value=${value} onInput=${e => onInput(e.target.value)} /> W</label>`;

function PcSettings({ data, refresh }) {
  const config = data.config;
  const [draft, setDraft] = useState(() => pcDraftOf(config));
  const [dirty, setDirty] = useState(false);
  const [err, setErr] = useState('');
  const [st, save] = useSave(refresh);
  const key = JSON.stringify(pcDraftOf(config));
  useEffect(() => { if (!dirty) setDraft(pcDraftOf(config)); }, [key]);
  const set = (k, v) => { setDraft({ ...draft, [k]: v }); setDirty(true); };
  const setPart = (i, k, v) => set('parts', draft.parts.map((p, j) => (j === i ? { ...p, [k]: v } : p)));

  const submit = async e => {
    e.preventDefault();
    let body;
    try { body = pcSettingsFrom(draft); } catch (x) { setErr(x.message); return; }
    setErr('');
    if (await save(body)) setDirty(false);
  };
  const now = data.now;
  const totals = pcTotals(draft);

  return html`<${Card} icon="bolt" title="Your PC" sub="What the estimate is built from. Saving applies from the next reading." class="mb">
    <form onSubmit=${submit} novalidate>
      <div class="section-title">Processor (CPU)</div>
      <p class="help">Windows can't report the CPU's power without a driver, so it's estimated from how busy the CPU is,
        between these two figures. Look up your CPU's TDP or package power for full load; desktop CPUs often idle at 10–30 W.</p>
      <div class="form-row">
        <label class="field">Power at idle (W)
          <input type="number" min="0" max="500" step="any" value=${draft.cpuIdleWatts} onInput=${e => set('cpuIdleWatts', e.target.value)} /></label>
        <label class="field">Power at full load (W)
          <input type="number" min="1" max="1000" step="any" value=${draft.cpuMaxWatts} onInput=${e => set('cpuMaxWatts', e.target.value)} /></label>
      </div>

      <div class="section-title">Graphics card (GPU)</div>
      <p class="help">${now && now.gpuOk
        ? html`Measured by the ${GPU_DRIVERS[now.gpuSource] || 'graphics'} driver, so there's nothing to set. Right now: <b>${fmtW(now.gpuW)}</b>.
            ${(now.gpuSource || '').includes('amd') && ' Reading AMD cards is new: if the figure looks wrong next to a power meter or AMD’s own software, please report it on the project’s GitHub page.'}`
        : 'No NVIDIA or AMD graphics card could be read, so the GPU counts as 0 W. Intel graphics can’t be read yet: to count a card, add it as a part below with its typical power.'}</p>

      <div class="section-title">Parts and accessories</div>
      <p class="help">Things the PC powers, inside the case or over USB. Fill in the ones you want counted; an empty box
        isn't counted. The hints are typical figures.</p>
      <div class="list parts">
        ${draft.parts.map((p, i) => html`<div class="li">
          <div class="grow">${p.preset
            ? html`<b>${p.name}</b><div class="note">${p.hint}</div>`
            : html`<input class="part-name" value=${p.name} maxlength="40" placeholder="Name, e.g. Speakers" aria-label="Part name"
                onInput=${e => setPart(i, 'name', e.target.value)} />`}</div>
          <${WattsBox} value=${p.watts} label=${(p.name || 'Part') + ' watts'} placeholder=${p.preset ? '–' : ''} onInput=${v => setPart(i, 'watts', v)} />
          ${p.preset ? html`<span class="part-gap"></span>`
            : html`<button type="button" class="ghost" onClick=${() => set('parts', draft.parts.filter((_, j) => j !== i))}>Remove</button>`}
        </div>`)}
        <div class="li">
          <div class="grow"><b>Everything else</b>
            <div class="note">The motherboard and anything not listed. 40 W is a rough figure for a whole typical PC besides the CPU and GPU, so lower it as you fill in parts above (a motherboard alone is often 20–35 W).</div></div>
          <${WattsBox} value=${draft.otherWatts} label="Everything else watts" placeholder="" onInput=${v => set('otherWatts', v)} />
          <span class="part-gap"></span>
        </div>
      </div>
      <div class="form-row">
        <button type="button" onClick=${() => set('parts', [...draft.parts, { name: '', watts: '', preset: false }])}>Add your own</button>
      </div>

      <div class="section-title">Power supply and monitor</div>
      <div class="form-row">
        <label class="field">Power supply efficiency (%)
          <input type="number" min="51" max="100" step="any" value=${draft.psuPercent} onInput=${e => set('psuPercent', e.target.value)} /></label>
        <label class="field">Monitor power (W)
          <input type="number" min="0" max="1000" step="any" placeholder="0 = leave out" value=${draft.monitorWatts} onInput=${e => set('monitorWatts', e.target.value)} /></label>
      </div>
      <p class="help">The power supply loses some power as heat: an 80 Plus Bronze unit is about 85% efficient, Gold about 88–90%.
        The monitor has its own plug, so it's counted as it is, and only while you're at the PC (often 15–40 W).</p>

      <div class="section-title">Tracking</div>
      <div class="form-row">
        <label class="field">Idle after (minutes)
          <input type="number" min="1" max="1440" step="1" value=${draft.idleMinutes} onInput=${e => set('idleMinutes', e.target.value)} /></label>
        <label class="field">Take a reading every (seconds)
          <input type="number" min="1" max="60" step="1" value=${draft.sampleSeconds} onInput=${e => set('sampleSeconds', e.target.value)} /></label>
      </div>
      <p class="help">${config.idleTimerOk
        ? 'The PC counts as idle after that long without keyboard or mouse input.'
        : 'Idle detection isn’t available on this PC, so the PC never counts as idle.'}</p>
      ${config.idleTimerOk && html`<div class="list"><div class="li">
        <div class="grow"><b>Graphics card busy while you're away</b>
          <div class="note">A Windows notification when the graphics card keeps working for 15 minutes while the PC is idle, such as a game left open. Saves at once.</div></div>
        <${Switch} on=${config.gpuAwakeAlert} label="Graphics card busy while you're away" disabled=${st.busy}
          onChange=${on => save({ gpuAwakeAlert: on })} />
      </div></div>`}
      <div class="list"><div class="li">
        <div class="grow"><b>Power per app</b>
          <div class="note">Shares the power above idle between the programs using the processor and graphics card, for the Apps page. App names stay on this PC. Saves at once.</div></div>
        <${Switch} on=${config.trackApps} label="Power per app" disabled=${st.busy}
          onChange=${on => save({ trackApps: on })} />
      </div></div>

      <${Calibration} data=${data} draft=${draft} apply=${r => { setDraft({ ...draft, cpuMaxWatts: String(r.cpuMaxWatts), otherWatts: String(r.otherWatts) }); setDirty(true); }} />

      ${totals && html`<div class="rows">
        <div class="r"><span>Parts and everything else</span><b>${fmtW(totals.rest)}</b></div>
        <div class="r"><span>At the wall, CPU idle (without GPU and monitor)</span><b>${fmtW(totals.idle)}</b></div>
        <div class="r"><span>At the wall, CPU at full load (without GPU and monitor)</span><b>${fmtW(totals.full)}</b></div>
        ${now && html`<div class="r"><span>Right now, everything</span><b>${fmtW(now.wallW)}</b></div>`}
      </div>`}

      <p class="error" role="alert">${err || st.error}</p>
      <div class="actions">
        ${st.ok && !dirty && html`<span class="saved">Saved</span>`}
        ${dirty && html`<button type="button" class="ghost" onClick=${() => { setDraft(pcDraftOf(config)); setDirty(false); setErr(''); }}>Undo changes</button>`}
        <button type="submit" class="primary" disabled=${st.busy}>Save</button>
      </div>
    </form>
  <//>`;
}

// Wall meter check: two readings (idle, then CPU busy), each paired with the app's own reading at
// that moment, tune CPU full load and "Everything else". The result fills the form; Save keeps it.
function Calibration({ data, draft, apply }) {
  const [meter, setMeter] = useState({ idle: '', busy: '' });
  const [taken, setTaken] = useState({ idle: null, busy: null });
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState('');
  // The GPU's watts jump around from one reading to the next, so a step averages the next three
  // fresh readings (/api/now) rather than trusting the one on screen, which may be seconds old.
  const record = async step => {
    const wall = Number(meter[step]);
    if (!(wall > 0) || wall > 3000) { setErr('Type the watts the meter shows, e.g. 95.'); return; }
    setErr(''); setBusy(step);
    try {
      const got = [];
      let last = 0;
      for (let tries = 0; got.length < 3 && tries < 40; tries++) {
        const r = await fetch('/api/now', { cache: 'no-store' });
        const n = r.ok ? await r.json() : null;
        if (n && n.t !== last) { got.push(n); last = n.t; }
        if (got.length < 3) await new Promise(res => setTimeout(res, 500));
      }
      if (got.length < 3) throw new Error('No new readings from the logger. Is it running?');
      const avg = k => got.reduce((a, n) => a + n[k], 0) / got.length;
      // The app's estimate for the PC alone: the monitor isn't on the meter.
      setTaken(t => ({ ...t, [step]: { wall, cpuUtil: avg('cpuUtil'), gpuW: avg('gpuW'), appW: avg('wallW') - avg('monW') } }));
    } catch (e) { setErr(e.message); }
    setBusy('');
  };
  const cfg = {
    psuEfficiency: Number(draft.psuPercent) / 100, cpuIdleWatts: Number(draft.cpuIdleWatts),
    parts: draft.parts.filter(p => p.watts.trim() !== '').map(p => ({ watts: Number(p.watts) || 0 })),
  };
  const result = taken.idle && taken.busy ? calibrate(cfg, taken.idle, taken.busy) : null;
  // A plain function, not a component: a component made here would remount (and drop focus) on every key.
  const step = (id, n, title, hint) => html`<div class="li">
    <div class="grow"><b>${n}. ${title}</b><div class="note">${hint}</div>
      ${taken[id] && html`<div class="note">Recorded: meter ${fmtW(taken[id].wall)}, app ${fmtW(taken[id].appW)}, CPU ${Math.round(taken[id].cpuUtil)}% busy</div>`}</div>
    <label class="watts"><input type="number" min="1" max="3000" step="any" inputmode="decimal" aria-label=${'Meter reading, ' + title}
      value=${meter[id]} onInput=${e => setMeter({ ...meter, [id]: e.target.value })} /> W</label>
    <button type="button" disabled=${!!busy} onClick=${() => record(id)}>${busy === id ? 'Recording…' : taken[id] ? 'Record again' : 'Record'}</button>
  </div>`;

  return html`<div class="section-title">Check against a wall meter</div>
    <p class="help">Have a plug-in power meter? Plug only the PC into it (not the monitor), then record two readings. Each one
      pairs the meter's watts with the app's next three readings, so keep the step running for about 15 seconds.</p>
    <div class="list parts calib">
      ${step('idle', 1, 'Idle', 'Close heavy apps and wait a minute, then type the meter’s watts.')}
      ${step('busy', 2, 'CPU busy', 'Run a test that loads every core (Cinebench, say) and type the meter’s watts while it runs.')}
    </div>
    ${result && (result.error
      ? html`<p class="error" role="alert">${result.error}</p>`
      : html`<div class="rows">
          <div class="r"><span>CPU power at full load</span><b>${fmtW(Number(draft.cpuMaxWatts))} → ${fmtW(result.cpuMaxWatts)}</b></div>
          <div class="r"><span>Everything else</span><b>${fmtW(Number(draft.otherWatts))} → ${fmtW(result.otherWatts)}</b></div>
          ${result.partsTooHigh && html`<p class="note">The parts you listed add up to more than the meter allows, so Everything else is 0 W. Some part figures are probably too high.</p>`}
          <div class="actions"><button type="button" onClick=${() => apply(result)}>Use these figures</button></div>
        </div>`)}
    <p class="error" role="alert">${err}</p>`;
}

// ---------- App (desktop app only) ----------
// The app answers every message with its state:
// { type: 'app', version, startAtSignIn, closeAction, checking, error }.
function useDesktopApp() {
  const [app, setApp] = useState(null);
  useEffect(() => {
    if (!desktop) return;
    const onMessage = e => { if (e.data && e.data.type === 'app') setApp(e.data); };
    const ask = () => desktop.postMessage({ type: 'getApp' });
    desktop.addEventListener('message', onMessage);
    window.addEventListener('focus', ask);
    ask();
    return () => { desktop.removeEventListener('message', onMessage); window.removeEventListener('focus', ask); };
  }, []);
  return app;
}

// What closing the window does. Same ids as CloseActions in desktop\Program.cs.
const CLOSE_ACTIONS = [
  { id: 'background', name: 'Go to the tray, and keep tracking after Exit',
    note: 'Exit in the tray menu closes the app, but tracking carries on in the background until you sign out or shut down. To stop it, choose Stop tracking and exit in the same menu.' },
  { id: 'tray', name: 'Go to the tray, and stop tracking on Exit',
    note: 'Exit in the tray menu stops tracking too. Nothing runs until you open the app again.' },
  { id: 'quit', name: 'Quit and stop tracking',
    note: 'Closing the window stops tracking and closes the app, so it never stays in the tray.' },
];

function AppSettings({ app }) {
  if (!app) return html`<${Card} icon="home" title="Desktop app"><div class="empty">Loading…</div><//>`;
  return html`<${Card} icon="home" title="Desktop app" sub=${'Version ' + app.version} class="mb">
    <div class="list">
      <div class="li">
        <div class="grow"><b>Launch at sign-in</b>
          <div class="note">Start tracking in the tray whenever you sign in to Windows.</div></div>
        <${Switch} on=${app.startAtSignIn} label="Launch at sign-in"
          onChange=${on => desktop.postMessage({ type: 'setStartAtSignIn', on })} />
      </div>
      <div class="li">
        <div class="grow"><b>When I close the window</b>
          <div class="note">Also in the tray icon's menu.</div>
          <div class="choices" role="radiogroup" aria-label="When I close the window">
            ${CLOSE_ACTIONS.map(a => html`<label class="choice">
              <input type="radio" name="close-action" checked=${app.closeAction === a.id}
                onChange=${() => desktop.postMessage({ type: 'setCloseAction', value: a.id })} />
              <span><b>${a.name}</b>${a.id === 'tray' && html` <span class="muted">(default)</span>`}<span class="note">${a.note}</span></span>
            </label>`)}
          </div></div>
      </div>
      <div class="li">
        <div class="grow"><b>Updates</b>
          <div class="note">Looks for a newer version on GitHub. This is the only time the app goes online.</div></div>
        <button type="button" disabled=${app.checking} onClick=${() => desktop.postMessage({ type: 'checkForUpdates' })}>
          ${app.checking ? 'Checking…' : 'Check for updates'}</button>
      </div>
    </div>
    <p class="help">${app.closeAction === 'quit'
      ? html`Closing this window stops tracking. While the app is open, the tray icon's menu has the same choices.`
      : app.closeAction === 'background'
        ? html`Closing this window keeps tracking in the tray: click the tray icon to open it again. Right-click it and
            choose <b>Exit (tracking keeps running)</b> to close the app and leave tracking on.`
        : html`Closing this window keeps tracking in the tray: click the tray icon to open it again. To stop
            tracking, right-click the tray icon and choose <b>Exit and stop tracking</b>.`}</p>
    <p class="error" role="alert">${app.error || ''}</p>
  <//>`;
}

// ---------- the page ----------
export function Settings({ data, games, refresh }) {
  const [tab, setTab] = useState(tabFromHash);
  const app = useDesktopApp();
  useEffect(() => {
    const onHash = () => setTab(tabFromHash());
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);
  const c = data.config;
  // Every tab stays rendered and only the chosen one shows, so switching tabs keeps unsaved typing.
  return html`
    <${PageTop} title="Settings" sub="Saved to config.json on this PC" />
    <nav class="tabs" aria-label="Settings sections">
      ${TABS.map(t => html`<a href=${'#settings/' + t.id} aria-current=${t.id === tab ? 'page' : null}>${t.name}</a>`)}
    </nav>
    <div hidden=${tab !== 'look'}><${Appearance} config=${c} refresh=${refresh} /></div>
    <div hidden=${tab !== 'bill'}><${BillSettings} config=${c} refresh=${refresh} /></div>
    <div hidden=${tab !== 'games'}><${GameSettings} games=${games} refresh=${refresh} /></div>
    <div hidden=${tab !== 'pc'}><${PcSettings} data=${data} refresh=${refresh} /></div>
    ${desktop && html`<div hidden=${tab !== 'app'}><${AppSettings} app=${app} /></div>`}`;
}
