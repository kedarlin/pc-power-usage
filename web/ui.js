// Shared pieces: icons, cards, the charts, and saving settings. Charts are small SVG components:
// thin marks, rounded data ends, hairline grid, a tooltip on hover, and a legend for 2+ series.
import { html, useState, useRef, useEffect } from './vendor/preact-htm.js';
import { niceAxis, fmtTime, fmtTimeSec, fmtW } from './lib.js';

// ---------- icons (24px line icons) ----------
const ICONS = {
  bolt: 'M13 2 4 14h8l-1 8 9-12h-8l1-8z',
  receipt: 'M6 2h12v20l-3-2-3 2-3-2-3 2V2z M9 7h6 M9 11h6 M9 15h3',
  game: 'M6 11h4 M8 9v4 M15 12h.01 M18 10h.01 M17.3 5H6.7a4 4 0 0 0-4 3.6l-.9 8.1a2.5 2.5 0 0 0 4.6 1.6L7.6 16.5h8.8l1.2 1.8a2.5 2.5 0 0 0 4.6-1.6l-.9-8.1A4 4 0 0 0 17.3 5z',
  calendar: 'M8 2v4 M16 2v4 M3 10h18 M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z',
  sliders: 'M4 21v-7 M4 10V3 M12 21v-9 M12 8V3 M20 21v-5 M20 12V3 M1 14h6 M9 8h6 M17 16h6',
  clock: 'M12 22a10 10 0 1 0 0-20 10 10 0 0 0 0 20z M12 6v6l4 2',
  wallet: 'M20 12V8H6a2 2 0 0 1 0-4h12v4 M4 6v12a2 2 0 0 0 2 2h14v-4 M18 12a2 2 0 0 0 0 4h4v-4z',
  moon: 'M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z',
  trophy: 'M8 21h8 M12 17v4 M7 4h10v5a5 5 0 0 1-10 0V4z M17 6h3v2a3 3 0 0 1-3 3 M7 6H4v2a3 3 0 0 0 3 3',
  folder: 'M4 20h16a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-8l-2-3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2z',
  chart: 'M3 3v18h18 M7 16v-5 M12 16V8 M17 16v-8',
  home: 'M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1v-9.5z',
  apps: 'M4 4h6v6H4z M14 4h6v6h-6z M4 14h6v6H4z M14 14h6v6h-6z',
};
export const Icon = ({ name, size = 18 }) => html`
  <svg width=${size} height=${size} viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"
    stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d=${ICONS[name]} /></svg>`;

// ---------- page header ----------
export const PageTop = ({ title, sub, children }) => html`
  <header class="top">
    <div><h1>${title}</h1>${sub && html`<div class="sub">${sub}</div>`}</div>
    <div class="top-right">${children}</div>
  </header>`;

// ---------- cards ----------
export const Card = ({ icon, title, sub, action, children, class: cls = '' }) => html`
  <section class=${'card ' + cls}>
    ${(title || action) && html`<div class="card-head">
      <div class="card-title">
        ${icon && html`<div class="icon-box"><${Icon} name=${icon} /></div>`}
        <div><h2>${title}</h2>${sub && html`<div class="sub">${sub}</div>`}</div>
      </div>
      ${action}
    </div>`}
    ${children}
  </section>`;

// Label / value rows under a card's main figure. rows: [[label, value, color?], ...]
export const Rows = ({ rows }) => html`
  <div class="rows">
    ${rows.filter(Boolean).map(([k, v, color]) => html`<div class="r">
      <span class="k">${color && html`<i class="key" style=${{ background: color }}></i>`}${k}</span><b>${v}</b></div>`)}
  </div>`;

// A status always has its word and a dot, never colour alone. kind: good | warn | over | ''
export const Pill = ({ kind = '', children }) => html`<span class=${'pill ' + kind}>${children}</span>`;

// One whole split into parts: parts [{ name, value, color }]
export const SegBar = ({ parts, label }) => {
  const total = parts.reduce((a, p) => a + Math.max(0, p.value), 0);
  return html`<div class="seg" role="img" aria-label=${label}>
    ${total > 0 && parts.filter(p => p.value > 0).map(p => html`
      <i style=${{ flex: p.value / total + ' 1 0', background: p.color }} title=${p.name + ': ' + fmtW(p.value)}></i>`)}
  </div>`;
};

// ---------- sizing ----------
export function useWidth() {
  const ref = useRef(null);
  const [w, setW] = useState(0);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    setW(el.clientWidth);
    if (typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(() => setW(el.clientWidth));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  return [ref, w];
}

// Tooltip beside x, flipping to the left in the right half so it never runs off the card.
const Tip = ({ x, w, children }) => html`
  <div class="tooltip" style=${x > w * 0.6 ? { right: (w - x + 14) + 'px' } : { left: (x + 14) + 'px' }}>${children}</div>`;
export const TipRow = ({ color, line, label, value }) => html`
  <div class="t-row">${color && html`<i class=${'key' + (line ? ' line' : '')} style=${{ background: color }}></i>`}${label}<b>${value}</b></div>`;

// Rounded at the data end, square at the baseline.
const barPath = (x, top, bw, bh) => {
  const r = Math.min(4, bh, bw / 2);
  return `M${x},${top + bh} V${top + r} Q${x},${top} ${x + r},${top} H${x + bw - r} Q${x + bw},${top} ${x + bw},${top + r} V${top + bh} Z`;
};

// ---------- column chart ----------
// items: [{ v, label ('' = no axis label), tip (content) }]
// height, min (smallest axis max), maxBar (widest bar), selected (index), onPick(i), empty (text)
export function BarChart({ items, height = 200, min = 0.5, maxBar = 24, selected = -1, onPick, empty, color = 'var(--s-wall)' }) {
  const [ref, W] = useWidth();
  const [hover, setHover] = useState(-1);
  const m = { l: 44, r: 8, t: 10, b: 24 };
  const iw = Math.max(10, W - m.l - m.r), ih = height - m.t - m.b;
  const ax = niceAxis(Math.max(min, ...items.map(it => it.v || 0)));
  const Y = v => m.t + ih - v / ax.max * ih;
  const band = iw / Math.max(1, items.length);
  const bw = Math.max(2, Math.min(maxBar, band - 2));
  const ticks = [];
  for (let v = 0; v <= ax.max + 1e-9; v += ax.step) ticks.push(v);
  const none = !items.some(it => it.v > 0);
  return html`<div class="chart" ref=${ref}>
    ${W > 0 && html`<svg viewBox=${`0 0 ${W} ${height}`} height=${height}>
      ${ticks.map(v => html`
        <line x1=${m.l} x2=${m.l + iw} y1=${Y(v)} y2=${Y(v)} stroke=${v === 0 ? 'var(--axis)' : 'var(--grid)'} stroke-width="1" />
        <text x=${m.l - 8} y=${Y(v) + 4} text-anchor="end">${+v.toFixed(3)}</text>`)}
      ${items.map((it, i) => {
        const cx = m.l + band * i + band / 2;
        const top = Y(it.v || 0), bh = m.t + ih - top;
        const faded = (selected >= 0 && i !== selected) || (hover >= 0 && i !== hover && selected < 0);
        return html`
          ${it.label && html`<text x=${cx} y=${height - 6} text-anchor="middle">${it.label}</text>`}
          ${it.v > 0 && html`<path d=${barPath(cx - bw / 2, top, bw, bh)} fill=${color} fill-opacity=${faded ? 0.45 : 1} />`}`;
      })}
      ${none && empty && html`<text x=${m.l + iw / 2} y=${m.t + ih / 2} text-anchor="middle">${empty}</text>`}
      ${items.map((it, i) => html`<rect x=${m.l + band * i} y=${m.t} width=${band} height=${ih} fill="transparent"
        style=${onPick ? 'cursor:pointer' : ''} onMouseEnter=${() => setHover(i)} onMouseLeave=${() => setHover(-1)}
        onClick=${onPick ? () => onPick(i) : null} />`)}
    </svg>`}
    ${hover >= 0 && items[hover] && items[hover].tip && html`<${Tip} x=${m.l + band * hover + band / 2} w=${W}>${items[hover].tip}<//>`}
  </div>`;
}

// ---------- live line chart (last 30 minutes) ----------
// history: { t: [ms], <key>: [watts] }; series: [{ key, name, color }], the first gets an area wash.
export function LineChart({ history, series, now, sampleSeconds, height = 240 }) {
  const [ref, W] = useWidth();
  const [hx, setHx] = useState(null);
  const m = { l: 40, r: 58, t: 10, b: 24 };
  const iw = Math.max(10, W - m.l - m.r), ih = height - m.t - m.b;
  const x1 = now || Date.now(), x0 = x1 - 30 * 60 * 1000;
  const ax = niceAxis(Math.max(50, ...history[series[0].key]));
  const X = t => m.l + (t - x0) / (x1 - x0) * iw;
  const Y = v => m.t + ih - v / ax.max * ih;
  const gapMs = sampleSeconds * 1000 * 3;
  const n = history.t.length;
  const ticks = [];
  for (let v = 0; v <= ax.max + 1e-9; v += ax.step) ticks.push(v);
  const times = [];
  for (let t = Math.ceil(x0 / 300000) * 300000; t <= x1; t += 300000) { const x = X(t); if (x > m.l + 16 && x < m.l + iw - 16) times.push(t); }
  // A gap (PC asleep, logger restarted) breaks the line instead of bridging it.
  const path = key => {
    let d = '';
    for (let i = 0; i < n; i++) d += (i === 0 || history.t[i] - history.t[i - 1] > gapMs ? 'M' : 'L') + X(history.t[i]).toFixed(1) + ',' + Y(history[key][i]).toFixed(1);
    return d;
  };
  const area = () => {
    let d = '', start = 0;
    for (let i = 0; i <= n; i++) {
      if (i === n || (i > 0 && history.t[i] - history.t[i - 1] > gapMs)) {
        if (i > start) {
          d += `M${X(history.t[start]).toFixed(1)},${Y(0)}`;
          for (let j = start; j < i; j++) d += `L${X(history.t[j]).toFixed(1)},${Y(history[series[0].key][j]).toFixed(1)}`;
          d += `L${X(history.t[i - 1]).toFixed(1)},${Y(0)}Z`;
        }
        start = i;
      }
    }
    return d;
  };
  let hi = -1;
  if (hx !== null && n) {
    const t = x0 + (hx - m.l) / iw * (x1 - x0);
    hi = 0;
    for (let j = 1; j < n; j++) if (Math.abs(history.t[j] - t) < Math.abs(history.t[hi] - t)) hi = j;
  }
  // End labels only when they don't collide; the legend and tooltip cover the rest.
  const ends = n ? series.map(s => ({ s, y: Y(history[s.key][n - 1]), v: history[s.key][n - 1] })) : [];
  const ys = ends.map(e => e.y).sort((a, b) => a - b);
  const labelsFit = ys.every((y, i) => i === 0 || y - ys[i - 1] >= 14);
  const move = e => setHx(e.clientX - e.currentTarget.ownerSVGElement.getBoundingClientRect().left);
  return html`<div class="chart" ref=${ref}>
    ${W > 0 && html`<svg viewBox=${`0 0 ${W} ${height}`} height=${height}>
      ${ticks.map(v => html`
        <line x1=${m.l} x2=${m.l + iw} y1=${Y(v)} y2=${Y(v)} stroke=${v === 0 ? 'var(--axis)' : 'var(--grid)'} stroke-width="1" />
        <text x=${m.l - 8} y=${Y(v) + 4} text-anchor="end">${Math.round(v)}</text>`)}
      ${times.map(t => html`<text x=${X(t)} y=${height - 6} text-anchor="middle">${fmtTime(t)}</text>`)}
      ${n === 0 && html`<text x=${m.l + iw / 2} y=${m.t + ih / 2} text-anchor="middle">Waiting for readings…</text>`}
      ${n > 0 && html`<path d=${area()} fill=${series[0].color} fill-opacity="0.10" />`}
      ${[...series].reverse().map(s => html`<path d=${path(s.key)} fill="none" stroke=${s.color} stroke-width="2" stroke-linejoin="round" stroke-linecap="round" />`)}
      ${ends.map(e => html`<circle cx=${X(history.t[n - 1])} cy=${e.y} r="4" fill=${e.s.color} stroke="var(--surface)" stroke-width="2" />`)}
      ${labelsFit && ends.map(e => html`<text x=${X(history.t[n - 1]) + 10} y=${e.y + 4} style="fill:var(--text-2)">${fmtW(e.v)}</text>`)}
      ${hi >= 0 && html`<g>
        <line x1=${X(history.t[hi])} x2=${X(history.t[hi])} y1=${m.t} y2=${m.t + ih} stroke="var(--axis)" stroke-width="1" />
        ${series.map(s => html`<circle cx=${X(history.t[hi])} cy=${Y(history[s.key][hi])} r="4" fill=${s.color} stroke="var(--surface)" stroke-width="2" />`)}
      </g>`}
      <rect x=${m.l} y=${m.t} width=${iw} height=${ih} fill="transparent" onMouseMove=${move} onMouseLeave=${() => setHx(null)} />
    </svg>`}
    ${hi >= 0 && html`<${Tip} x=${X(history.t[hi])} w=${W}>
      <div class="t-head">${fmtTimeSec(history.t[hi])}</div>
      ${series.map(s => html`<${TipRow} color=${s.color} line label=${s.name} value=${fmtW(history[s.key][hi])} />`)}
    <//>`}
  </div>`;
}

// ---------- horizontal bars ----------
// rows: [{ id, label, v, valueText, tip }]; one series, so no legend: the card title names it.
export function HBars({ rows, selected, onPick }) {
  const [hover, setHover] = useState(null);   // { id, top } of the row under the pointer
  const max = Math.max(...rows.map(r => r.v), 0) || 1;
  const tip = hover && rows.find(r => r.id === hover.id);
  return html`<div class="hbars">
    ${rows.map(r => html`
      <button type="button" class=${'hbar' + (r.id === selected ? ' sel' : '')} onClick=${() => onPick && onPick(r.id)}
        onMouseEnter=${e => setHover({ id: r.id, top: e.currentTarget.offsetTop + e.currentTarget.offsetHeight })}
        onMouseLeave=${() => setHover(null)} aria-label=${r.label + ': ' + r.valueText}>
        <span class="name">${r.label}</span>
        <span class="track"><span class="bar" style=${{ display: 'block', width: (r.v / max * 100).toFixed(1) + '%' }}></span></span>
        <span class="val">${r.valueText}</span>
      </button>`)}
    ${tip && tip.tip && html`<div class="tooltip" style=${{ top: hover.top + 'px', right: '0px' }}>${tip.tip}</div>`}
  </div>`;
}

// ---------- saving settings ----------
// Every open dashboard tab listens on this channel, so a change made in one tab shows in the
// others straight away instead of at their next refresh.
export const channel = typeof BroadcastChannel !== 'undefined' ? new BroadcastChannel('pc-power-dashboard') : null;

// Sends only the settings given; the logger saves them to config.json and applies them at once.
export async function saveSettings(body) {
  const r = await fetch('/api/settings', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  const res = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(res.error || 'HTTP ' + r.status);
  if (channel) channel.postMessage('settings');
}
