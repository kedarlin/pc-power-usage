// The dashboard: a sidebar with six pages. It asks the logger for fresh data every few seconds
// (/api/live and /api/games) and right away whenever a setting changes, in this tab or another.
import { html, render, useState, useEffect, useCallback } from './vendor/preact-htm.js';
import { Icon, channel } from './ui.js';
import { fmtTimeSec } from './lib.js';
import { Overview } from './overview.js';
import { Bill } from './bill.js';
import { Games } from './games.js';
import { Apps } from './apps.js';
import { History } from './history.js';
import { Settings } from './settings.js';

const PAGES = [
  { id: 'overview', name: 'Overview', icon: 'home', Page: Overview },
  { id: 'bill', name: 'Bill & budget', icon: 'receipt', Page: Bill },
  { id: 'games', name: 'Games', icon: 'game', Page: Games },
  { id: 'apps', name: 'Apps', icon: 'apps', Page: Apps },
  { id: 'history', name: 'History', icon: 'calendar', Page: History },
  { id: 'settings', name: 'Settings', icon: 'sliders', Page: Settings },
];
// The URL remembers the page (#games), so it can be bookmarked. #live is the old name of Overview.
// Settings has a tab after a slash (#settings/bill); settings.js reads that part.
const pageFromHash = () => {
  const h = location.hash.slice(1).split('/')[0];
  return PAGES.some(p => p.id === h) ? h : 'overview';
};

async function getJson(url) {
  const r = await fetch(url, { cache: 'no-store' });
  if (!r.ok) throw new Error('HTTP ' + r.status);
  return r.json();
}

function App() {
  const [page, setPage] = useState(pageFromHash());
  const [data, setData] = useState(null);
  const [games, setGames] = useState(null);
  const [lastOk, setLastOk] = useState(0);
  const [, tick] = useState(0);

  const refresh = useCallback(async () => {
    try {
      const [live, g] = await Promise.all([getJson('/api/live'), getJson('/api/games').catch(() => null)]);
      setData(live);
      if (g) setGames(g);
      setLastOk(Date.now());
    } catch (e) { /* the sidebar shows it */ }
  }, []);

  useEffect(() => {
    let timer, stopped = false;
    const loop = async () => {
      await refresh();
      if (!stopped) timer = setTimeout(loop, 5000);
    };
    loop();
    const onHash = () => setPage(pageFromHash());
    const onFocus = () => refresh();
    window.addEventListener('hashchange', onHash);
    window.addEventListener('focus', onFocus);
    if (channel) channel.onmessage = () => refresh();
    const clock = setInterval(() => tick(t => t + 1), 1000);
    return () => { stopped = true; clearTimeout(timer); clearInterval(clock); window.removeEventListener('hashchange', onHash); window.removeEventListener('focus', onFocus); };
  }, []);

  // The theme is a setting, so every tab follows it; remembered for the next page load.
  const theme = data ? data.config.theme : null;
  useEffect(() => {
    if (!theme) return;
    document.documentElement.dataset.theme = theme;
    try { localStorage.setItem('theme', theme); } catch (e) { }
  }, [theme]);

  const fresh = lastOk && Date.now() - lastOk < 15000;
  const playing = data && data.now && data.now.playing && data.now.playing.length > 0;
  const current = PAGES.find(p => p.id === page);
  const Page = current.Page;
  return html`<div class="shell">
    <aside class="side">
      <div class="brand"><img class="logo" src="logo.ico" width="32" height="32" alt="" /><span>PC Power</span></div>
      <nav class="nav" aria-label="Pages">
        ${PAGES.map(p => html`<a href=${'#' + p.id} aria-current=${p.id === page ? 'page' : null}>
          <${Icon} name=${p.icon} />${p.name}
          ${p.id === 'games' && playing && html`<i class="badge-dot" title="A game is running"></i>`}</a>`)}
      </nav>
      <div class="side-foot">
        <div class="live"><span class=${'dot ' + (fresh ? 'ok' : lastOk ? 'bad' : 'wait')}></span>
          ${fresh ? 'Live' : lastOk ? 'Not updating' : 'Connecting…'}</div>
        <div>${fresh && data.now ? 'Updated ' + fmtTimeSec(data.now.t) : lastOk ? 'Is the logger running?' : 'Waiting for the logger'}</div>
      </div>
    </aside>
    <main class="content">
      ${data ? html`<${Page} data=${data} games=${games} refresh=${refresh} />`
             : html`<div class="empty">${lastOk ? '' : 'Connecting to the logger…'}</div>`}
    </main>
  </div>`;
}

render(html`<${App} />`, document.getElementById('app'));
