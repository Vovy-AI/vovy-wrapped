// Shared data helpers for every style. window.W comes from data.js (written by wrapped.sh).
// Any field can be missing: people can leave categories out (--exclude), and some Macs can't read everything.
const W = window.W || {};
const isWin = W.os === 'windows';
const OSWORD = isWin ? 'pc' : 'mac';
const DEVICE = W.device || (isWin ? 'PC' : 'Mac');
const fmt = n => Number(n).toLocaleString('en-US');
const h12 = h => h === 0 ? '12am' : h < 12 ? h + 'am' : h === 12 ? '12pm' : (h - 12) + 'pm';
const topApp = (W.topApps || [])[0];
const CC = W.claudeCode;
const S = W.storage;
const P = W.personality || { label: 'The Steady One', reason: 'balanced, focused, slightly suspicious' };
const LONG = P.label.length > 15;
const perDay = W.days && W.appSwitches ? Math.round(W.appSwitches / W.days) : 0;
const DAYS = W.days ? `${W.days} days` : 'this year';
const appIcon = (a, size = 64, extra = '') => a && a.icon
  ? `<img src="${a.icon}" width="${size}" height="${size}" style="display:block;${extra}">`
  : `<div style="width:${size}px;height:${size}px;border-radius:${size * .22}px;background:#dfe6ee;display:grid;place-items:center;font-weight:700;${extra}">${(a && a.name || '?')[0]}</div>`;
const storageRoast = !S ? '' : S.usedPct >= 95 ? 'one more screenshot and it is over'
  : S.usedPct >= 85 ? 'living on the edge' : S.usedPct >= 60 ? 'getting cozy in here' : 'room to hoard more';

// Every stat a card can show, keyed. Each: {v, u, l, roast, app?, glyph}. Missing data = missing key.
const STAT = {};
const add = (k, ok, s) => { if (ok) STAT[k] = s; };
add('top', topApp, topApp && { v: fmt(topApp.hours), u: 'hrs', l: `in ${topApp.name}`, app: topApp, roast: `it was never ${topApp.name}'s fault` });
add('switch', W.appSwitches, { v: fmt(W.appSwitches), u: '', l: `${isWin ? 'window' : 'app'} switches`, glyph: '⇄', roast: `${fmt(perDay)} a day. focus is a myth` });
add('night', W.lateNightApp, W.lateNightApp && { v: fmt(W.lateNightApp.count), u: '', l: `${W.lateNightApp.name} after midnight`, app: W.lateNightApp, roast: 'sleep is a subscription you cancelled' });
add('cc', CC && CC.sessions, CC && { v: fmt(CC.sessions), u: '', l: 'Claude Code sessions', app: W.devApp, glyph: '⌘', roast: `${fmt(CC.prompts)} prompts` });
add('dev', W.devHours >= 10, { v: fmt(W.devHours), u: 'hrs', l: 'in the terminal', app: W.devApp, glyph: '>_', roast: 'touch grass.exe not found' });
add('tabs', W.openTabs >= 30, { v: fmt(W.openTabs), u: '', l: 'tabs open', glyph: '▦', roast: 'none of them will be read' });
add('shots', W.desktop && W.desktop.screenshots >= 5, W.desktop && { v: fmt(W.desktop.screenshots), u: '', l: isWin ? 'screenshots saved' : 'screenshots on desktop', glyph: '▣', roast: 'a museum of things you meant to send' });
add('dl', W.downloads && W.downloads.unopenedGB >= 1, W.downloads && { v: W.downloads.unopenedGB, u: 'GB', l: 'downloads never opened', glyph: '↓', roast: 'hoarding, but digital' });
add('storage', S, S && { v: S.freeGB, u: 'GB left', l: `of ${fmt(S.totalGB)} GB`, glyph: '⛁', roast: storageRoast });
add('uptime', W.uptimeDays >= 7, { v: W.uptimeDays, u: 'days', l: 'since a restart', glyph: '↻', roast: 'it is fine. everything is fine' });
add('dusty', W.apps && W.apps.dusty >= 3, W.apps && { v: W.apps.dusty, u: 'apps', l: `unopened in ${W.apps.days} days`, glyph: '◌', roast: 'installed with such hope' });
add('nm', W.nodeModules >= 10, { v: fmt(W.nodeModules), u: '', l: 'node_modules folders', glyph: '⬢', roast: 'heaviest objects in the universe' });
add('battery', W.batteryCycles >= 100, { v: fmt(W.batteryCycles), u: '', l: 'battery cycles', glyph: '⚡', roast: 'it is tired too' });
add('screen', W.screenHours, { v: fmt(W.screenHours), u: 'hrs', l: 'of screen time', glyph: '◔', roast: '' });

// take(['a','b']) returns the first unused stat from the list, then any unused stat. null when none left.
const USED = new Set();
const ORDER = ['top', 'cc', 'switch', 'night', 'dev', 'tabs', 'shots', 'dl', 'uptime', 'dusty', 'nm', 'battery', 'screen', 'storage'];
function take(prefs = [], fallback = true) {
  const k = [...prefs, ...(fallback ? ORDER : [])].find(k => STAT[k] && !USED.has(k));
  if (!k) return null;
  USED.add(k);
  return { key: k, ...STAT[k] };
}
const takeN = (prefs, n, fallback = true) => Array.from({ length: n }, () => take(prefs, fallback)).filter(Boolean);

const FIXES = W.fixes || [];
const LOGO = 'vovy.png';
