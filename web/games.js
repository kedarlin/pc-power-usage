// Games: what's running, play time this month and in total, the electricity each game used,
// sessions, and every game found.
import { html, useState } from './vendor/preact-htm.js';
import { PageTop, Card, Rows, Pill, HBars, TipRow } from './ui.js';
import {
  dateKey, fmtKWh, fmtDur, fmtWhen, fmtDay, money, hasPrice, gameTotals, currentSession, playStats, monthStart,
  sessCost, plural, daysIn, MONTHS_LONG, DAYS, SOURCE_NAMES, sessLimit, limitText, LIMIT_WORDS,
} from './lib.js';

// What held a game back, as a small tag with the figures on hover.
const Limit = ({ limit }) => limit
  ? html`<span class=${'lean ' + limit.kind} title=${limitText(limit)}>${LIMIT_WORDS[limit.kind]}</span>` : '–';

const SESSIONS_SHOWN = 8;

// Hours as "12 h 30 m" with small units, for the big figures.
const Dur = ({ hours }) => {
  const mins = Math.round(hours * 60), h = Math.floor(mins / 60), m = mins % 60;
  return h ? html`${h.toLocaleString('en')}<small>h</small> ${m}<small>m</small>` : html`${m}<small>m</small>`;
};

export function Games({ data, games }) {
  const [sel, setSel] = useState(null);       // game whose sessions are listed; null = all
  const [showAll, setShowAll] = useState(false);
  const cfg = data.config, priced = hasPrice(cfg), now = new Date();

  if (!games) {
    return html`<${PageTop} title="Games" /><${Card}><div class="empty">
      Loading… If this stays, restart the logger: it may have been started before game tracking was added.</div><//>`;
  }
  const list = gameTotals(cfg, games);
  const played = list.filter(t => t.sessions);
  const sources = games.folders.length + games.launchers.filter(l => l.enabled).length;
  const pick = name => { setSel(sel === name ? null : name); setShowAll(false); };

  // Now playing
  const playing = games.playing;
  const cur = playing.length === 1 ? currentSession(games, playing[0]) : null;
  const curCost = cur && priced ? money(cfg, sessCost(cfg, cur)) : null;
  const lastPlayed = played.slice().sort((a, b) => (a.last < b.last ? 1 : -1))[0];

  // This month, against last month
  const y = now.getFullYear(), m = now.getMonth();
  const month = playStats(cfg, games, monthStart(y, m), monthStart(y, m + 1));
  // Same days of last month, so a month in progress isn't compared with a whole one.
  const prevTo = dateKey(new Date(y, m - 1, Math.min(now.getDate(), daysIn(y, m - 1)) + 1));
  const prev = playStats(cfg, games, monthStart(y, m - 1), prevTo);

  // All time
  const total = played.reduce((a, t) => ({ hours: a.hours + t.hours, kwh: a.kwh + t.kwh, cost: a.cost + t.cost }), { hours: 0, kwh: 0, cost: 0 });
  let pcShare = null;
  if (games.sessions.length) {
    const from = games.sessions[0][1].slice(0, 10);
    const pcKWh = data.days.reduce((a, r) => a + (r[0] >= from ? r[4] : 0), 0);
    if (pcKWh > 0) pcShare = Math.min(100, Math.round(total.kwh / pcKWh * 100));
  }

  const bars = played.slice().sort((a, b) => b.kwh - a.kwh).map(t => ({
    id: t.name, label: t.name, v: t.kwh, valueText: fmtKWh(t.kwh) + ' kWh',
    tip: html`<div class="t-head">${t.name}</div>
      <${TipRow} color="var(--s-wall)" label="Electricity" value=${fmtKWh(t.kwh) + ' kWh'} />
      <${TipRow} label="Played" value=${fmtDur(t.hours)} />
      <${TipRow} label="Average power" value=${Math.round(t.avgW) + ' W'} />
      ${priced && html`<${TipRow} label="Cost per hour" value=${money(cfg, t.costPerHour)} />
        <${TipRow} label="Cost" value=${money(cfg, t.cost)} />`}`,
  }));

  let sessions = games.sessions.slice().reverse();
  if (sel) sessions = sessions.filter(s => s[0] === sel);
  const ongoing = new Set(playing.map(p => currentSession(games, p)).filter(Boolean));

  return html`
    <${PageTop} title="Games" sub="How long each game runs and what it costs to play">
      ${playing.length > 0 && html`<${Pill} kind="good">Playing ${playing.join(', ')}<//>`}
      <a class="chip" href="#settings/games">${plural(list.filter(t => t.installed).length, 'game')} tracked</a>
    <//>

    ${sources === 0 && html`<${Card} icon="folder" title="Set up game tracking" class="mb">
      <p class="note">Turn on your game launchers or add the folder your games are installed in, and play time is recorded from then on.</p>
      <a class="link-btn" href="#settings/games">Open settings</a>
    <//>`}

    <div class="grid g3">
      <${Card} icon="game" title="Now playing">
        ${playing.length ? html`
          <div class="figure"><span class="big" style="font-size:24px">${playing.join(', ')}</span></div>
          <div class="note">${cur ? 'since ' + cur[1].slice(11, 16) : playing.length > 1 ? 'running together' : 'just started'}</div>
          <${Rows} rows=${[
            ['This session', cur ? fmtDur(cur[3]) : 'under a minute'],
            ['PC drawing now', data.now ? Math.round(data.now.wallW) + ' W' : '–'],
            cur && ['Electricity so far', fmtKWh(cur[4]) + ' kWh' + (curCost ? ' · ' + curCost : '')],
            cur && sessLimit(cur) && ['Held back by, so far', html`<${Limit} limit=${sessLimit(cur)} />`],
          ]} />`
        : html`
          <div class="figure"><span class="big" style="font-size:24px">Nothing running</span></div>
          <div class="note">${lastPlayed ? 'Last: ' + lastPlayed.name + ', ' + fmtWhen(lastPlayed.last) : 'Start a game and it shows here within seconds'}</div>
          <${Rows} rows=${[
            ['Games tracked', list.filter(t => t.installed).length],
            games.installed.length > 0 && ['From', [...new Set(games.installed.map(g => SOURCE_NAMES[g.source] || g.source))].join(', ')],
          ]} />`}
      <//>

      <${Card} icon="calendar" title=${'Played in ' + MONTHS_LONG[m]}>
        <div class="figure"><span class="big"><${Dur} hours=${month.hours} /></span>
          ${prev.hours > 0 && html`<span class="delta">${month.hours >= prev.hours ? '▲' : '▼'} ${Math.abs(Math.round((month.hours - prev.hours) / prev.hours * 100))}%</span>
            <span class="note">vs the same days of ${MONTHS_LONG[(m + 11) % 12]}</span>`}</div>
        <${Rows} rows=${[
          ['Sessions', month.sessions],
          ['Most played', month.top ? month.top.name : '–'],
          ['Electricity', fmtKWh(month.kwh) + ' kWh' + (priced ? ' · ' + money(cfg, month.cost) : '')],
          ['Average session', month.sessions ? fmtDur(month.hours / month.sessions) : '–'],
        ]} />
      <//>

      <${Card} icon="trophy" title="All time">
        <div class="figure"><span class="big"><${Dur} hours=${total.hours} /></span>
          <span class="note">${played.length ? 'since ' + fmtWhen(games.sessions[0][1]) : 'since tracking began'}</span></div>
        <${Rows} rows=${[
          ['Games played', played.length],
          ['Electricity', fmtKWh(total.kwh) + ' kWh'],
          priced && ['Cost', money(cfg, total.cost)],
          ['Share of all PC use', pcShare === null ? '–' : pcShare + '%'],
        ]} />
      <//>
    </div>

    <div class="grid g32">
      <${Card} icon="bolt" title="Electricity by game" sub="kWh the PC used while each game ran. Click a game to see its sessions.">
        ${bars.length ? html`<${HBars} rows=${bars} selected=${sel} onPick=${pick} />`
          : html`<div class="empty">Nothing yet: a game shows up here after it has run for a minute.</div>`}
      <//>
      <${Card} icon="clock" title=${sel ? sel : 'Sessions'} sub=${sel ? 'Sessions of this game' : 'Latest first'}
        action=${sel && html`<button type="button" class="ghost" onClick=${() => setSel(null)}>All games</button>`}>
        ${!sessions.length ? html`<div class="empty">${sel ? 'No sessions of this game yet.' : 'No sessions yet.'}</div>` : html`
          <div class="agenda">${(showAll ? sessions : sessions.slice(0, SESSIONS_SHOWN)).map(s => {
            const d = new Date(s[1]);
            const live = ongoing.has(s), limit = sessLimit(s);
            return html`<div class="item">
              <div class="when"><b>${s[1].slice(11, 16)}</b><span>${DAYS[d.getDay()]} ${fmtDay(d)}</span></div>
              <div class="what"><b>${s[0]}</b><span>${fmtDur(s[3])} · ${fmtKWh(s[4])} kWh${live ? '' : ' · until ' + s[2].slice(11, 16)}</span>
                ${limit && html`<span><${Limit} limit=${limit} /></span>`}</div>
              ${live ? html`<${Pill} kind="good">Playing<//>` : priced && html`<span class="pill plain">${money(cfg, sessCost(cfg, s))}</span>`}
            </div>`;
          })}</div>
          ${sessions.length > SESSIONS_SHOWN && html`<div style="margin-top:12px">
            <button type="button" class="ghost" onClick=${() => setShowAll(!showAll)}>${showAll ? 'Show fewer' : 'Show all ' + sessions.length + ' sessions'}</button></div>`}`}
      <//>
    </div>

    <${Card} icon="game" title="Your games" sub="Every game found, and every game played. A deleted game keeps its record.">
      ${!list.length ? html`<div class="empty">No games found yet. <a class="link-btn" href="#settings/games">Check the game settings</a></div>` : html`
        <div class="table-wrap"><table>
          <tr><th>Game</th><th>Played</th><th>Sessions</th><th>Last played</th><th>Average power</th>
            ${priced && html`<th>Cost per hour</th>`}<th>kWh</th>${priced && html`<th>Cost</th>`}<th>Held back by</th></tr>
          ${list.map(t => html`<tr class=${'click' + (t.name === sel ? ' sel' : '') + (t.sessions ? '' : ' off')} onClick=${() => pick(t.name)}>
            <td><b>${t.name}</b> ${t.source && html`<span class="tag">${SOURCE_NAMES[t.source] || t.source}</span>`}
              ${t.playing ? html` <${Pill} kind="good">Playing<//>` : !t.installed ? html` <span class="pill plain">Uninstalled</span>` : ''}</td>
            <td>${t.sessions ? fmtDur(t.hours) : 'Not played yet'}</td>
            <td>${t.sessions || '–'}</td>
            <td>${t.last ? fmtWhen(t.last) : '–'}</td>
            <td>${t.avgW !== null ? Math.round(t.avgW) + ' W' : '–'}</td>
            ${priced && html`<td>${t.costPerHour !== null ? money(cfg, t.costPerHour) : '–'}</td>`}
            <td>${t.sessions ? fmtKWh(t.kwh) : '–'}</td>
            ${priced && html`<td>${t.sessions ? money(cfg, t.cost) : '–'}</td>`}
            <td><${Limit} limit=${t.limit} /></td>
          </tr>`)}
        </table></div>`}
      <p class="foot">A game counts while any of its programs is running, minimized too. Sessions under a minute are left
        out, and a session counts on the day it started. The electricity is what the whole PC used while the game ran;
        two games running at once share it.</p>
      <p class="foot"><b>Held back by</b> is what set the pace while a game ran, from how busy the graphics card and the
        busiest processor core were at each reading: <b>Graphics card</b> when the card was flat out (95% or more),
        else <b>Processor</b> when one core nearly was (75% or more; games lean on one main thread, which Windows moves
        between cores), else <b>Frame cap or light load</b>. The one that held at least half the time is shown, or <b>Mixed</b>. Hover for the figures. It needs an NVIDIA or AMD card,
        and it's a hint, not a benchmark.</p>
    <//>`;
}
