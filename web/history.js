// History: a calendar month or a whole year, from data.days (one row per day, kept forever), and
// a "story" image of it to share. Energy and time only, no money: prices and bill periods change.
import { html, useState, useRef } from './vendor/preact-htm.js';
import { Card, BarChart, TipRow } from './ui.js';
import {
  dateKey, parseKey, pad, fmtKWh, fmtDur, fmtHrs, fmtDay, histSummary, heatLevel, monthStart, daysIn, mondayOffset,
  hourlyCosts, MONTHS, MONTHS_LONG, WEEKDAYS, DAYS,
} from './lib.js';
import { dayTip } from './overview.js';

const Scale = () => html`<div class="scale" aria-hidden="true"><span>Less</span><i class="l0"></i><i class="l1"></i><i class="l2"></i><i class="l3"></i><i class="l4"></i><span>More</span></div>`;

export function History({ data }) {
  const now = new Date();
  const [hist, setHist] = useState({ mode: 'month', y: now.getFullYear(), m: now.getMonth(), sel: dateKey(now) });
  const story = useRef(null);
  const [img, setImg] = useState(null);   // { url, blob, name, canShare }
  const days = new Map(data.days.map(r => [r[0], r]));
  const cfg = data.config;
  const hourly = hourlyCosts(cfg, data.hours || []);
  const sum = histSummary(data.days, hist, now);
  const st = sum.st;
  const isMonth = hist.mode === 'month';
  const first = data.days.length ? parseKey(data.days[0][0]) : now;
  const ym = (y, m) => y * 12 + m;
  const todayKey = dateKey(now);
  const selIn = (y, m) => y === now.getFullYear() && m === now.getMonth() ? todayKey : null;

  const move = step => {
    if (isMonth) { const d = new Date(hist.y, hist.m + step, 1); setHist({ ...hist, y: d.getFullYear(), m: d.getMonth(), sel: selIn(d.getFullYear(), d.getMonth()) }); }
    else setHist({ ...hist, y: hist.y + step });
  };
  const openMonth = m => setHist({ mode: 'month', y: hist.y, m, sel: selIn(hist.y, m) });
  const setMode = mode => {
    if (mode === hist.mode) return;
    if (mode === 'year') { setHist({ ...hist, mode }); return; }
    // Back to a month of the year on show, within the months that have data.
    const v = Math.min(ym(now.getFullYear(), now.getMonth()), Math.max(ym(first.getFullYear(), first.getMonth()), ym(hist.y, hist.m)));
    setHist({ mode, y: Math.floor(v / 12), m: v % 12, sel: selIn(Math.floor(v / 12), v % 12) });
  };
  const prevOff = isMonth ? ym(hist.y, hist.m) <= ym(first.getFullYear(), first.getMonth()) : hist.y <= first.getFullYear();
  const nextOff = isMonth ? ym(hist.y, hist.m) >= ym(now.getFullYear(), now.getMonth()) : hist.y >= now.getFullYear();

  const sub = [];
  if (sum.current) sub.push(isMonth ? `So far: day ${sum.dayNo} of ${sum.n}` : 'So far this year');
  sub.push(st.days === 1 ? 'PC used on 1 day' : `PC used on ${st.days} days`);
  if (sum.cmp) sub.push(sum.cmp);

  const openStory = () => {
    const name = 'pc-power-' + (isMonth ? monthStart(hist.y, hist.m).slice(0, 7) : hist.y) + '.png';
    drawStory(sum, hist, days, now).toBlob(blob => {
      if (!blob) return;
      if (img) URL.revokeObjectURL(img.url);
      const file = new File([blob], name, { type: 'image/png' });
      setImg({ url: URL.createObjectURL(blob), blob, name, canShare: !!(navigator.canShare && navigator.canShare({ files: [file] })) });
      story.current.showModal();
    }, 'image/png');
  };
  const save = () => { const a = document.createElement('a'); a.href = img.url; a.download = img.name; a.click(); };
  const share = async () => {
    try { await navigator.share({ files: [new File([img.blob], img.name, { type: 'image/png' })], title: 'My PC’s energy use' }); } catch (e) { /* closed */ }
  };

  return html`
    <div class="h-bar">
      <div class="h-nav">
        <button type="button" aria-label="Previous" disabled=${prevOff} onClick=${() => move(-1)}>‹</button>
        <h1 class="h-title">${sum.title}</h1>
        <button type="button" aria-label="Next" disabled=${nextOff} onClick=${() => move(1)}>›</button>
      </div>
      <div class="h-actions">
        <div class="seg-ctl" role="group" aria-label="Range">
          <button type="button" aria-pressed=${String(isMonth)} onClick=${() => setMode('month')}>Month</button>
          <button type="button" aria-pressed=${String(!isMonth)} onClick=${() => setMode('year')}>Year</button>
        </div>
        <button type="button" class="primary" onClick=${openStory}>Share as story</button>
      </div>
    </div>
    <div class="sub" style="margin:-8px 0 18px">${sub.join(' · ')}</div>

    <div class="grid g4">
      <${Card} title=${sum.current ? 'Used so far' : 'Used'}>
        <div class="big">${fmtKWh(st.wall)}<small>kWh</small></div>
        <div class="note">${st.days ? '≈ ' + fmtKWh(st.wall / st.days) + ' kWh on a day it was used' : 'nothing logged'}</div>
      <//>
      <${Card} title="PC on">
        <div class="big">${fmtHrs(st.on)}<small>h</small></div>
        <div class="note">${st.days ? '≈ ' + fmtDur(st.on / st.days) + ' a day it was used' : ''}</div>
      <//>
      <${Card} title="Idle">
        <div class="big">${fmtHrs(st.idle)}<small>h</small></div>
        <div class="note">${st.on > 0 ? Math.round(st.idle / st.on * 100) + '% of the time it was on' : ''}</div>
      <//>
      ${isMonth ? html`<${Card} title="Busiest day">
          <div class="big">${st.best ? html`${fmtKWh(st.best[4])}<small>kWh</small>` : '–'}</div>
          <div class="note">${st.best ? (d => DAYS[d.getDay()] + ' ' + fmtDay(d))(parseKey(st.best[0])) : ''}</div>
        <//>` : html`<${Card} title="Busiest month">
          <div class="big">${sum.bestM >= 0 ? html`${fmtKWh(sum.months[sum.bestM].wall)}<small>kWh</small>` : '–'}</div>
          <div class="note">${sum.bestM >= 0 ? MONTHS_LONG[sum.bestM] : ''}</div>
        <//>`}
    </div>

    ${isMonth ? html`
      <div class="grid g32">
        <${Card} icon="calendar" title="Calendar" action=${html`<${Scale} />`}>
          <div class="cal">
            ${['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'].map(d => html`<div class="dow">${d}</div>`)}
            ${Array.from({ length: mondayOffset(hist.y, hist.m) }, () => html`<div></div>`)}
            ${Array.from({ length: sum.n }, (_, i) => {
              const day = i + 1, key = dateKey(new Date(hist.y, hist.m, day)), r = days.get(key), v = r ? r[4] : 0;
              const future = key > todayKey;
              const label = fmtDay(new Date(hist.y, hist.m, day)) + (future ? '' : r ? ': ' + fmtKWh(v) + ' kWh, on for ' + fmtDur(r[1]) : ': not logged');
              return html`<button type="button" class=${'d l' + heatLevel(v, sum.max) + (key === todayKey ? ' today' : '') + (key === hist.sel ? ' sel' : '')}
                title=${label} aria-label=${label} disabled=${future} onClick=${() => setHist({ ...hist, sel: key })}>
                <span class="n">${day}</span><span class="v">${r && v > 0 ? fmtKWh(v) : ''}</span></button>`;
            })}
          </div>
        <//>
        <${DayDetail} data=${data} hist=${hist} />
      </div>
      <${Card} icon="chart" title="Per day" sub="kWh at the wall. Click a bar to open that day.">
        <${BarChart} empty="Nothing logged this month" selected=${hist.sel && hist.sel.slice(0, 7) === monthStart(hist.y, hist.m).slice(0, 7) ? +hist.sel.slice(8) - 1 : -1}
          onPick=${i => setHist({ ...hist, sel: dateKey(new Date(hist.y, hist.m, i + 1)) })}
          items=${Array.from({ length: sum.n }, (_, i) => {
            const d = new Date(hist.y, hist.m, i + 1), r = days.get(dateKey(d));
            return { v: r ? r[4] : 0, label: i === 0 || (i + 1) % 5 === 0 ? String(i + 1) : '', tip: dayTip(cfg, d, r, hourly) };
          })} />
      <//>`
    : html`
      <div class="grid g2">
        <${Card} icon="chart" title="Per month" sub="kWh at the wall. Click a bar to open that month.">
          <${BarChart} maxBar=${40} empty="Nothing logged this year" onPick=${openMonth}
            items=${sum.months.map((s, m) => ({
              v: s.wall, label: MONTHS[m],
              tip: html`<div class="t-head">${MONTHS_LONG[m]} ${hist.y}</div>
                <${TipRow} color="var(--s-wall)" label="Whole PC" value=${fmtKWh(s.wall) + ' kWh'} />
                <${TipRow} label="On for" value=${fmtHrs(s.on) + ' h'} /><${TipRow} label="Idle" value=${fmtHrs(s.idle) + ' h'} />
                <${TipRow} label="Days used" value=${s.days} />`,
            }))} />
        <//>
        <${Card} icon="calendar" title="Every day of the year" action=${html`<${Scale} />`}>
          <div class="minis">${MONTHS.map((_, m) => html`
            <button type="button" class="mini" onClick=${() => openMonth(m)} aria-label=${MONTHS_LONG[m] + ': ' + fmtKWh(sum.months[m].wall) + ' kWh'}>
              <div class="mh"><b>${MONTHS[m]}</b><span>${sum.months[m].wall > 0 ? fmtKWh(sum.months[m].wall) : ''}</span></div>
              <div class="mg">
                ${Array.from({ length: mondayOffset(hist.y, m) }, () => html`<i class="p"></i>`)}
                ${Array.from({ length: daysIn(hist.y, m) }, (_, i) => {
                  const key = dateKey(new Date(hist.y, m, i + 1)), r = days.get(key);
                  return key > todayKey ? html`<i class="f"></i>` : html`<i class=${'l' + heatLevel(r ? r[4] : 0, sum.max)}></i>`;
                })}
              </div>
            </button>`)}
          </div>
        <//>
      </div>`}

    <dialog ref=${story} aria-label="Share as a story">
      <h2>Share as a story</h2>
      <p class="help">Sized for an Instagram story (1080 × 1920). It's made right here in your browser; nothing is uploaded.</p>
      ${img && html`<img class="story-img" src=${img.url} alt="Story image preview" />`}
      <div class="actions">
        <button type="button" onClick=${() => story.current.close()}>Close</button>
        ${img && img.canShare && html`<button type="button" onClick=${share}>Share…</button>`}
        <button type="button" class="primary" onClick=${save}>Save image</button>
      </div>
    </dialog>`;
}

// The picked day: its totals, and for today the hour-by-hour chart.
function DayDetail({ data, hist }) {
  const key = hist.sel;
  if (!key || key.slice(0, 7) !== monthStart(hist.y, hist.m).slice(0, 7)) {
    return html`<${Card} title="Pick a day"><p class="note">Click a day on the calendar to see how much the PC used.</p><//>`;
  }
  const d = parseKey(key);
  const r = data.days.find(x => x[0] === key);
  const isToday = key === dateKey(new Date());
  const title = `${WEEKDAYS[d.getDay()]} ${d.getDate()} ${MONTHS_LONG[d.getMonth()]}`;
  if (!r) return html`<${Card} title=${title} sub=${String(d.getFullYear())}><div class="empty">Nothing logged this day: the PC was off or the logger wasn’t running.</div><//>`;
  const [, on, , , wall, idle = 0] = r;
  const monthWall = histSummary(data.days, { mode: 'month', y: hist.y, m: hist.m }).st.wall;
  const hours = new Array(24).fill(0);
  if (isToday) for (const [date, hour, w] of data.hours || []) if (date === key) hours[hour] += w;
  return html`<${Card} title=${title} sub=${isToday ? 'Today · updating live' : String(d.getFullYear())}>
    <div class="big">${fmtKWh(wall)}<small>kWh</small></div>
    <div class="note">${monthWall > 0 ? Math.round(wall / monthWall * 100) : 0}% of ${MONTHS_LONG[d.getMonth()]}’s use</div>
    <div class="day-stats">
      <div><span>PC on</span><b>${fmtDur(on)}</b></div>
      <div><span>Idle</span><b>${fmtDur(idle)}</b></div>
      <div><span>At the PC</span><b>${fmtDur(Math.max(0, on - idle))}</b></div>
      <div><span>Average draw</span><b>${on > 0 ? Math.round(wall * 1000 / on) : 0} W</b></div>
    </div>
    ${isToday && html`<h3 style="margin:18px 0 8px">Today, hour by hour</h3>
      <${BarChart} height=${150} min=${0.05} empty="No readings yet today" items=${hours.map((v, h) => ({
        v, label: h % 6 === 0 ? pad(h) + ':00' : '',
        tip: html`<div class="t-head">${pad(h)}:00 – ${pad((h + 1) % 24)}:00</div><${TipRow} color="var(--s-wall)" label="Whole PC" value=${fmtKWh(v) + ' kWh'} />`,
      }))} />`}
  <//>`;
}

// ---------- story image (1080 x 1920, Instagram story size) ----------
// Drawn on a canvas, always dark: it's for posting, not for the page's theme. Instagram covers
// roughly the top and bottom 250 px with its own bars, so the important parts sit between.
const SW = 1080, SH = 1920, SX = 90, SIW = SW - 2 * SX;
const SC = {
  text: '#f3f4f6', sub: '#a3acba', muted: '#5f6877', card: 'rgba(255,255,255,0.06)', accent: '#5b9cf0',
  heat: ['#1c212b', '#1c3a68', '#2457a4', '#2f74dc', '#5b9cf0'], future: 'rgba(255,255,255,0.10)',
};
const sFont = (weight, px) => `${weight} ${px}px "Segoe UI", system-ui, sans-serif`;
function sText(g, str, x, y, font, color, align = 'left', spacing = 0) {
  g.font = font; g.fillStyle = color; g.textAlign = align;
  g.letterSpacing = spacing + 'px';
  g.fillText(str, x, y);
  g.letterSpacing = '0px';
}
function sBox(g, x, y, w, h, r, fill, stroke) {
  g.beginPath();
  g.roundRect(x, y, w, h, r);
  if (fill) { g.fillStyle = fill; g.fill(); }
  if (stroke) { g.strokeStyle = stroke; g.lineWidth = 2; g.stroke(); }
}
// A number in a big font followed by its unit in a smaller one.
function sValue(g, value, unit, x, y, px, unitPx) {
  sText(g, value, x, y, sFont(700, px), SC.text);
  const w = g.measureText(value).width;
  sText(g, unit, x + w + unitPx * 0.3, y, sFont(600, unitPx), SC.sub);
}

function drawStory(sum, hist, days, now) {
  const st = sum.st;
  const isMonth = hist.mode === 'month';
  const todayKey = dateKey(now);
  const canvas = document.createElement('canvas');
  canvas.width = SW; canvas.height = SH;
  const g = canvas.getContext('2d');
  g.textBaseline = 'alphabetic';

  const bg = g.createLinearGradient(0, 0, 0, SH);
  bg.addColorStop(0, '#0a0c11'); bg.addColorStop(1, '#0e1a30');
  g.fillStyle = bg; g.fillRect(0, 0, SW, SH);
  const glow = g.createRadialGradient(SW * 0.85, 240, 0, SW * 0.85, 240, 720);
  glow.addColorStop(0, 'rgba(91,156,240,0.28)'); glow.addColorStop(1, 'rgba(91,156,240,0)');
  g.fillStyle = glow; g.fillRect(0, 0, SW, SH);

  sText(g, 'MY PC’S ENERGY USE', SX, 260, sFont(700, 30), SC.accent, 'left', 6);
  sText(g, sum.title, SX, 350, sFont(700, 80), SC.text);
  sValue(g, fmtKWh(st.wall), 'kWh', SX, 570, 220, 64);
  const note = sum.current ? (isMonth ? `so far · day ${sum.dayNo} of ${sum.n}` : 'so far this year') : sum.cmp || `used on ${st.days} days`;
  sText(g, note, SX, 640, sFont(500, 36), SC.sub);

  const stats = [[fmtHrs(st.on), 'h', 'PC on'], [fmtHrs(st.idle), 'h', 'idle'], [st.days ? fmtKWh(st.wall / st.days) : '0', 'kWh', 'a day used']];
  const cw = (SIW - 2 * 24) / 3;
  stats.forEach(([v, unit, label], i) => {
    const x = SX + i * (cw + 24);
    sBox(g, x, 700, cw, 170, 28, SC.card);
    sValue(g, v, unit, x + 30, 790, 54, 30);
    sText(g, label, x + 30, 838, sFont(500, 30), SC.sub);
  });

  let bottom;
  if (isMonth) {
    const { y, m } = hist;
    const gap = 14, cellW = (SIW - 6 * gap) / 7, cellH = 88, top = 975;
    'MTWTFSS'.split('').forEach((c, i) => sText(g, c, SX + i * (cellW + gap) + cellW / 2, 950, sFont(600, 28), SC.muted, 'center'));
    const off = mondayOffset(y, m);
    for (let day = 1; day <= sum.n; day++) {
      const col = (off + day - 1) % 7, row = Math.floor((off + day - 1) / 7);
      const x = SX + col * (cellW + gap), yy = top + row * (cellH + gap);
      const key = dateKey(new Date(y, m, day)), r = days.get(key);
      if (key > todayKey) {
        sBox(g, x + 1, yy + 1, cellW - 2, cellH - 2, 16, null, SC.future);
        sText(g, String(day), x + 16, yy + 38, sFont(600, 26), SC.muted);
        continue;
      }
      const lvl = heatLevel(r ? r[4] : 0, sum.max);
      sBox(g, x, yy, cellW, cellH, 16, SC.heat[lvl]);
      const ink = lvl === 4 ? '#0a0c11' : lvl >= 2 ? 'rgba(255,255,255,0.92)' : lvl === 1 ? SC.sub : SC.muted;
      sText(g, String(day), x + 16, yy + 38, sFont(600, 26), ink);
    }
    bottom = top + Math.ceil((off + sum.n) / 7) * (cellH + gap) - gap;
    if (st.best) {
      const d = parseKey(st.best[0]);
      sText(g, 'Busiest day', SX, bottom + 80, sFont(500, 30), SC.sub);
      sText(g, `${WEEKDAYS[d.getDay()]} ${fmtDay(d)} · ${fmtKWh(st.best[4])} kWh`, SX, bottom + 130, sFont(700, 40), SC.text);
    }
  } else {
    const y = hist.y;
    const colGap = 28, colW = (SIW - 3 * colGap) / 4, cg = 4, cell = (colW - 6 * cg) / 7, top = 945;
    const blockH = 18 + 6 * cell + 5 * cg, rowStep = blockH + 48;
    for (let m = 0; m < 12; m++) {
      const bx = SX + (m % 4) * (colW + colGap), by = top + Math.floor(m / 4) * rowStep;
      sText(g, MONTHS[m], bx, by, sFont(700, 28), SC.text);
      if (sum.months[m].wall > 0) sText(g, fmtKWh(sum.months[m].wall), bx + colW, by, sFont(500, 24), SC.sub, 'right');
      const off = mondayOffset(y, m);
      for (let day = 1; day <= daysIn(y, m); day++) {
        const col = (off + day - 1) % 7, row = Math.floor((off + day - 1) / 7);
        const x = bx + col * (cell + cg), yy = by + 18 + row * (cell + cg);
        const key = dateKey(new Date(y, m, day)), r = days.get(key);
        if (key > todayKey) sBox(g, x + 1, yy + 1, cell - 2, cell - 2, 5, null, SC.future);
        else sBox(g, x, yy, cell, cell, 5, SC.heat[heatLevel(r ? r[4] : 0, sum.max)]);
      }
    }
    bottom = top + 2 * rowStep + blockH;
    if (sum.bestM >= 0) {
      sText(g, 'Busiest month', SX, bottom + 75, sFont(500, 30), SC.sub);
      sText(g, `${MONTHS_LONG[sum.bestM]} · ${fmtKWh(sum.months[sum.bestM].wall)} kWh`, SX, bottom + 125, sFont(700, 40), SC.text);
    }
  }
  sText(g, 'Estimated by a power logger running on my PC', SX, Math.max(bottom + 210, 1780), sFont(500, 26), SC.muted);
  return canvas;
}
