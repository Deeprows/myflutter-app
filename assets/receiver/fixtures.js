/* Deeprowss receiver · Fixtures page (website, Windows app, Android TV).
   Lists live and upcoming football matches from fixtures.json (the same file the app uses) and
   refreshes whenever that file changes. Every match card also shows the live ESPN scoreboard
   (score, minute / half-time / full-time) matched by league, team names and kick-off time.
   Tapping a match opens a popup: on deeprowss.pages.dev it can play Stream 1 or Stream 2 in the
   receiver player; elsewhere it sends the visitor to the Deeprowss app or to Smart Decoder. */
(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const ROOT = 'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/';
  const API_DIRECTORY_URL = 'https://deeprowss-feed.deeprows.workers.dev/public/data/api_endpoints.json';
  const DEFAULT_MIN = 130;
  const REFRESH_MS = 2 * 60 * 1000;
  const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

  let fixtures = [], cfg = {}, league = 'All', loaded = false, failed = false, modalOpen = false, rendered = '';

  /* ---------- data ---------- */
  let apiDirectory = {};
  async function loadApiDirectory() {
    try {
      const r = await fetch(API_DIRECTORY_URL + '?_refresh=' + Date.now(), { cache: 'no-store', headers: { 'Cache-Control': 'no-cache' } });
      if (r.ok) apiDirectory = await r.json();
    } catch (_) {}
  }
  function providersFor(adapter) {
    return (Array.isArray(apiDirectory.providers) ? apiDirectory.providers : [])
      .filter(p => p && p.enabled === true && p.adapter === adapter &&
        typeof p.url === 'string' && /^https?:\/\//i.test(p.url))
      .sort((a,b) => (Number(a.priority)||100) - (Number(b.priority)||100));
  }
  async function getJsonUrl(url) {
    try {
      const r = await fetch(url + (url.includes('?') ? '&' : '?') + '_f=' + Date.now(), { cache: 'no-store' });
      if (r.ok) return await r.json();
    } catch (_) {}
    return null;
  }
  async function getJson(name) {
    for (const u of [ROOT + name, 'data/' + name, '../data/' + name]) {
      const data = await getJsonUrl(u);
      if (data != null) return data;
    }
    return null;
  }
  async function providerPayloads(adapter, fallbackName) {
    const hasDirectory = Array.isArray(apiDirectory.providers);
    const sources = providersFor(adapter);
    if (sources.length) {
      const rows = await Promise.all(sources.map(p => getJsonUrl(p.url)));
      return rows.filter(x => x != null);
    }
    // Once the central directory is present, an empty/disabled provider list
    // means OFF. Do not silently resurrect the bundled JSON as a fallback.
    if (hasDirectory) return [];
    const legacy = await getJson(fallbackName);
    return legacy == null ? [] : [legacy];
  }
  function parse(raw) {
    if (!raw || typeof raw !== 'object') return null;
    const s = k => String(raw[k] == null ? '' : raw[k]).trim();
    let k = s('kickoff');
    // A time with no zone is read as Nigeria time (+01:00), exactly like the app.
    if (k && !/(Z|[+-]\d{2}:?\d{2})$/i.test(k) && /[T ]/.test(k)) k += '+01:00';
    const t = Date.parse(k);
    if (!s('home') || !s('away') || Number.isNaN(t)) return null;
    const streams = Array.isArray(raw.streams)
      ? raw.streams.map(x => ({ url: String(x && x.url || '').trim(), name: String(x && (x.name || x.label) || '').trim(), referer: String(x && (x.referer || x.referrer) || '').trim(), ua: String(x && (x.ua || x.userAgent || x.user_agent) || '').trim() })).filter(x => x.url)
      : [
          { url: s('url'), name: 'Main stream', referer: s('referer'), ua: s('ua') },
          ...Object.keys(raw).filter(key => /^altUrl\d*$/i.test(key)).sort((a,b) => Number(a.replace(/\D/g,'')) - Number(b.replace(/\D/g,''))).map((key,i) => ({ url: s(key), name: 'Alternative stream ' + (i + 1), referer: s(key.replace(/^altUrl/i,'altReferer')), ua: s(key.replace(/^altUrl/i,'altUa')) }))
        ].filter(x => x.url);
    if (s('url') && !streams.some(x => x.url === s('url'))) {
      streams.unshift({url:s('url'),name:'Main stream',referer:s('referer'),ua:s('ua')});
    }
    return {
      id: s('id') || s('home') + '-' + s('away') + '-' + s('kickoff'),
      home: s('home'), away: s('away'), homeLogo: s('homeLogo'), awayLogo: s('awayLogo'),
      league: s('league') || 'Football', scoreLeague: s('scoreLeague'), start: t, mins: parseInt(s('duration'), 10) || DEFAULT_MIN,
      url: s('url'), altUrl: s('altUrl'), altUrl2: s('altUrl2'), altUrl3: s('altUrl3'), referer: s('referer'), ua: s('ua'),
      altReferer: s('altReferer'), altUa: s('altUa'), altReferer2: s('altReferer2'), altUa2: s('altUa2'), altReferer3: s('altReferer3'), altUa3: s('altUa3'),
      streams
    };
  }
  const providerEnabled = id => {
    const hasDirectory = Array.isArray(apiDirectory.providers);
    const row = (hasDirectory ? apiDirectory.providers : []).find(p => p && p.id === id);
    return row ? row.enabled === true : !hasDirectory;
  };
  const sectionEnabled = (section, key) => !apiDirectory[section] || apiDirectory[section][key] !== false;
  const providerUrl = (id, fallback) => {
    const row = (Array.isArray(apiDirectory.providers) ? apiDirectory.providers : []).find(p => p && p.id === id);
    return row && row.enabled !== false && /^https?:\/\//i.test(String(row.url || '')) ? row.url : fallback;
  };
  const fetchPayload = async url => {
    if (!url || !/^https?:\/\//i.test(url)) return null;
    return getJsonUrl(url);
  };
  const teamKey = value => String(value || '').normalize('NFD').replace(/[\u0300-\u036f]/g,'')
    .toLowerCase().replace(/\b(?:football club|soccer club|fc|cf|afc|sc|ac|as|rcd|cd|club)\b/g,' ')
    .replace(/[^a-z0-9]/g,'');
  const eventTime = value => {
    if (typeof value === 'number') return value > 100000000000 ? value : value * 1000;
    const parsed = Date.parse(String(value || ''));
    return Number.isFinite(parsed) ? parsed : 0;
  };
  const eventMatches = (fixture, home, away, kickoff) => {
    const a = teamKey(fixture.home), b = teamKey(fixture.away), x = teamKey(home), y = teamKey(away);
    if (!a || !b || !x || !y || !((a === x && b === y) || (a === y && b === x))) return false;
    return !kickoff || Math.abs(fixture.start - kickoff) <= 24 * 3600000;
  };
  function appendEventChannels(list, home, away, kickoff, channels) {
    const target = list.find(f => eventMatches(f, home, away, kickoff));
    if (!target) return;
    const seen = new Set(target.streams.map(s => s.url));
    channels.forEach(channel => {
      const url = String(channel.url || '').trim();
      if (!url || !/^https?:\/\//i.test(url) || seen.has(url)) return;
      seen.add(url);
      target.streams.push({
        url, name: String(channel.name || channel.label || 'Live channel'),
        referer: String(channel.referer || ''), ua: String(channel.ua || '')
      });
    });
  }
  async function loadMatchApiChannels(list) {
    const tasks = [];
    const matchora = apiDirectory.matchora || {};
    if (sectionEnabled('matchora','scheduleEnabled') && providerEnabled('matchora_schedule')) {
      const url = providerUrl('matchora_schedule', matchora.scheduleUrl || '');
      tasks.push((async () => {
        const payload = await fetchPayload(url);
        const rows = payload && Array.isArray(payload.events) ? payload.events : (payload && payload.home ? [payload] : []);
        rows.forEach(ev => {
          const channels = (Array.isArray(ev.channels) ? ev.channels : []).map(ch => ({
            name: ch && (ch.name || ch.label) || 'Matchora',
            url: ch && ch.url, referer: ch && (ch.referer || ch.referrer) || matchora.referer || ''
          }));
          appendEventChannels(list, ev.home, ev.away, eventTime(ev.kickoff), channels);
        });
      })());
    }
    const sg = apiDirectory.sportsguru || {};
    if (sectionEnabled('sportsguru','enabled') && providerEnabled('sportsguru_schedule')) {
      const url = providerUrl('sportsguru_schedule', sg.scheduleUrl || '');
      tasks.push((async () => {
        const payload = await fetchPayload(url);
        (payload && Array.isArray(payload.events) ? payload.events : []).forEach(ev => {
          const sources = Array.isArray(ev.sources) ? ev.sources.slice() : [];
          sources.sort((a,b) => (b && b.isPrimary === true ? 1 : 0) - (a && a.isPrimary === true ? 1 : 0));
          appendEventChannels(list, ev.home, ev.away, eventTime(ev.startsAt), sources.map(s => ({
            name: 'Sportsguru · ' + String(s && (s.name || 'Stream') || 'Stream'),
            url: s && s.url, referer: sg.referer || 'https://sportsguru.st/'
          })));
        });
      })());
    }
    const ab = apiDirectory.abisnews || {};
    if (sectionEnabled('abisnews','enabled') && providerEnabled('abisnews_schedule')) {
      const url = providerUrl('abisnews_schedule', ab.scheduleUrl || '');
      tasks.push((async () => {
        const payload = await fetchPayload(url);
        if (!payload || !Array.isArray(payload.events)) return;
        const names = new Map();
        (Array.isArray(payload.channels) ? payload.channels : []).forEach(ch => {
          try { names.set(new URL(ch.url).pathname.split('/').pop().toLowerCase(), String(ch.name || '')); } catch (_) {}
        });
        payload.events.forEach(ev => {
          let title = String(ev.event || '').trim();
          if (title.includes(':')) title = title.slice(title.indexOf(':') + 1).trim();
          const at = title.toLowerCase().indexOf(' vs ');
          if (at <= 0) return;
          const home = title.slice(0,at).trim(), away = title.slice(at+4).trim();
          let kickoff = eventTime(ev.timestamp);
          if (!kickoff) kickoff = eventTime(ev.date && ev.time ? ev.date + 'T' + ev.time + ':00Z' : '');
          const links = Array.isArray(ev.links) ? ev.links : [];
          appendEventChannels(list, home, away, kickoff, links.map((raw,i) => {
            const url = String(raw || '').trim();
            let key = ''; try { key = new URL(url).pathname.split('/').pop().toLowerCase(); } catch (_) {}
            return {name:'Abisnews · ' + (names.get(key) || ('Stream ' + (i+1))),url,referer:ab.referer || 'https://abisnews.com/'};
          }));
        });
      })());
    }
    await Promise.all(tasks);
  }
  async function loadFlyEmbedMatches(list) {
    if (!sectionEnabled('flyembed','enabled') || !providerEnabled('flyembed_matches')) return;
    const section = apiDirectory.flyembed || {};
    const url = providerUrl('flyembed_matches', section.matchesUrl || '');
    const payload = await fetchPayload(url);
    const rows = payload && Array.isArray(payload.matches) ? payload.matches : [];
    rows.forEach(raw => {
      const sport = String(raw.sport || raw.category || '').toLowerCase();
      const leagueName = String(raw.league || '');
      if (sport && !/soccer|football/.test(sport)) return;
      if (!sport && !/(premier|la liga|serie|bundesliga|ligue|champions league|europa|fa cup|efl|copa|world cup|mls|pro league|eredivisie|primeira|scottish|championship|league|afcon|uefa|fifa|libertadores|sudamericana|football|soccer|friendly|qualifying)/i.test(leagueName)) return;
      const home = String(raw.teamOne || '').trim(), away = String(raw.teamTwo || '').trim();
      const id = String(raw.id || '').trim(), stream = String(raw.iframeUrl || '').trim();
      const kickoff = eventTime(String(raw.date || '') + 'T' + String(raw.time || '') + (String(raw.time || '').length === 5 ? ':00' : ''));
      if (!home || !away || !id || !/^https:\/\//i.test(stream) || !kickoff) return;
      const existing = list.find(f => eventMatches(f, home, away, kickoff));
      if (existing) {
        if (!existing.streams.some(s => s.url === stream)) existing.streams.push({url:stream,name:'FlyEmbed',referer:section.referer || 'https://flyembed-panel.pages.dev/'});
      } else {
        list.push({
          id:'flyembed:' + id, home, away,
          homeLogo:String(raw.teamOneLogo || ''), awayLogo:String(raw.teamTwoLogo || ''),
          league:leagueName || 'Football', scoreLeague:'', start:kickoff, mins:DEFAULT_MIN,
          url:stream, altUrl:'', referer:section.referer || 'https://flyembed-panel.pages.dev/', ua:'',
          streams:[{url:stream,name:'FlyEmbed',referer:section.referer || 'https://flyembed-panel.pages.dev/',ua:''}]
        });
      }
    });
  }
  async function load() {
    await loadApiDirectory();
    const [lists, conf] = await Promise.all([providerPayloads('deeprowssFixtures', 'fixtures.json'), getJson('app_config.json')]);
    if (conf) cfg = conf;
    const list = lists.flatMap(x => Array.isArray(x) ? x : (Array.isArray(x.fixtures) ? x.fixtures : []));
    const unique = new Map();
    list.map(parse).filter(Boolean).forEach(f => unique.set(f.id, f));
    const merged = [...unique.values()];
    await Promise.all([loadFlyEmbedMatches(merged), loadMatchApiChannels(merged)]);
    if (merged.length) {
      fixtures = merged; loaded = true; failed = false;
    } else if (!loaded) failed = true;
    render(false);
    espnLoad(false);
  }
  const phase = (f, now) => now < f.start ? 'upcoming' : (now < f.start + f.mins * 60000 ? 'live' : 'ended');
  const visible = now => fixtures.filter(f => phase(f, now) !== 'ended')
    .sort((a, b) => (phase(a, now) === 'live' ? 0 : 1) - (phase(b, now) === 'live' ? 0 : 1) || a.start - b.start);

  /* ---------- ESPN scoreboard: mirror the app's ScoreService ----------
     Use the same all-soccer feed, app_config settings, UTC date lookup,
     team-name matching, 8-hour kickoff tolerance and 12-hour look-back. */
  const ESPN_DEFAULT = 'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard';
  const ESPN_DEFAULT_POLL = 45;
  let espn = new Map(), espnAt = 0, espnBusy = false;

  const scoreTargets = now => fixtures.filter(f => {
    const d = f.start - now;
    return d <= 30 * 60000 && d >= -12 * 3600000;
  });
  const scoreDates = list => {
    const out = new Set();
    const ymdUtc = ms => {
      const d = new Date(ms);
      return d.getUTCFullYear() + String(d.getUTCMonth() + 1).padStart(2, '0') + String(d.getUTCDate()).padStart(2, '0');
    };
    list.forEach(f => {
      out.add(ymdUtc(f.start));
      out.add(ymdUtc(f.start - 86400000));
    });
    return [...out];
  };
  const scorePollMs = () => {
    const n = Number(cfg.scores && cfg.scores.pollSeconds);
    return Math.max(20, Math.min(300, Number.isFinite(n) && n ? n : ESPN_DEFAULT_POLL)) * 1000;
  };
  const scoreFeedUrl = () => {
    const v = cfg.scores && typeof cfg.scores.url === 'string' ? cfg.scores.url.trim() : '';
    return v || ESPN_DEFAULT;
  };
  async function fetchScoreboard(url, date) {
    try {
      const u = new URL(url);
      u.searchParams.set('dates', date);
      const r = await fetch(u.href, { cache: 'no-store', headers: { 'Cache-Control': 'no-cache' } });
      if (!r.ok) return [];
      const j = await r.json();
      return Array.isArray(j.events) ? j.events : [];
    } catch (_) { return []; }
  }
  const scorePlain = s => String(s || '').toLowerCase()
    .replace(/[áàâäãå]/g, 'a').replace(/[ç]/g, 'c').replace(/[éèêë]/g, 'e')
    .replace(/[íìîï]/g, 'i').replace(/[ñ]/g, 'n').replace(/[óòôöõø]/g, 'o')
    .replace(/[úùûü]/g, 'u').replace(/[ý]/g, 'y').replace(/[ß]/g, 'ss')
    .replace(/[š]/g, 's').replace(/[ž]/g, 'z').replace(/[čć]/g, 'c')
    .replace(/[ł]/g, 'l').replace(/[ğ]/g, 'g').replace(/[ı]/g, 'i').replace(/[ş]/g, 's')
    .replace(/[^a-z0-9]+/g, ' ').trim();
  const SCORE_STOP = new Set(['fc','cf','afc','sc','ac','as','ssc','cd','ud','fk','sk','bk','club','the','sv']);
  const SCORE_ALIAS = { man:'manchester', utd:'united', spurs:'tottenham', wolves:'wolverhampton', atleti:'atletico', intl:'international', st:'saint', nottm:'nottingham', notts:'nottingham' };
  const SCORE_SQUAD = new Set(['w','women','u17','u18','u19','u20','u21','u23','ii','b','reserves']);
  function scoreTokens(name) {
    return scorePlain(name).split(' ').filter(t => t && !SCORE_STOP.has(t)).map(t => SCORE_ALIAS[t] || t);
  }
  const scoreTokenMatch = (a,b) => a === b || (a.length >= 3 && b.startsWith(a)) || (b.length >= 3 && a.startsWith(b));
  function scoreTeamMatches(fixtureName, candidates) {
    const ft = scoreTokens(fixtureName);
    if (!ft.length) return false;
    for (const candidate of candidates) {
      const ct = scoreTokens(candidate);
      if (!ct.length) continue;
      if (ft.join(' ') === ct.join(' ')) return true;
      const shorter = ft.length <= ct.length ? ft : ct;
      const longer = ft.length <= ct.length ? ct : ft;
      if (!shorter.every(s => longer.some(l => scoreTokenMatch(s,l)))) continue;
      const extra = longer.filter(l => !shorter.some(s => scoreTokenMatch(s,l)));
      if (extra.some(t => SCORE_SQUAD.has(t))) continue;
      return true;
    }
    return false;
  }
  function scoreEvent(ev) {
    const comp = ev && Array.isArray(ev.competitions) && ev.competitions[0];
    if (!comp || !Array.isArray(comp.competitors)) return null;
    const home = comp.competitors.find(x => x && x.homeAway === 'home');
    const away = comp.competitors.find(x => x && x.homeAway === 'away');
    if (!home || !away) return null;
    const status = comp.status || ev.status || {};
    const type = status.type || {};
    const state = String(type.state || '');
    const name = String(type.name || '').toUpperCase();
    if (state !== 'in' && state !== 'post') return null;
    if (/POSTPON|CANCEL|ABANDON|FORFEIT|SUSPEND|DELAY/.test(name)) return null;
    const displayClock = String(status.displayClock || '').trim();
    const clock = state === 'in'
      ? (name.includes('HALF') && !name.includes('FIRST') && !name.includes('SECOND')
          ? 'HT'
          : (displayClock && displayClock !== "0'" ? displayClock : String(type.shortDetail || '').trim()))
      : (String(type.shortDetail || '').trim() || 'FT');
    const names = c => {
      const t = c && c.team || {};
      return ['displayName','shortDisplayName','name','location','abbreviation']
        .map(k => String(t[k] || '').trim()).filter(Boolean);
    };
    return {
      homeNames: names(home), awayNames: names(away),
      home: parseInt(home.score,10) || 0, away: parseInt(away.score,10) || 0,
      state, clock, date: Date.parse(ev.date || comp.date || '')
    };
  }
  function matchScoreEvents(list, events) {
    const out = new Map();
    for (const f of list) {
      let best = null, bestFlip = false, bestGap = Infinity;
      for (const e of events) {
        const straight = scoreTeamMatches(f.home,e.homeNames) && scoreTeamMatches(f.away,e.awayNames);
        const flipped = !straight && scoreTeamMatches(f.home,e.awayNames) && scoreTeamMatches(f.away,e.homeNames);
        if (!straight && !flipped) continue;
        const gap = Number.isFinite(e.date) ? Math.abs(e.date - f.start) : 0;
        if (gap > 8 * 3600000 || gap >= bestGap) continue;
        best = e; bestFlip = flipped; bestGap = gap;
      }
      if (!best) continue;
      const clock = String(best.clock || '').trim();
      const upper = clock.toUpperCase();
      let detail = '';
      if (best.state === 'in') detail = upper === 'HT' ? 'Half-time' : ('Live · ' + (clock || 'Live now').replace(/'/g, '′'));
      else detail = /pen/i.test(clock) ? 'Full time · pens' : (/aet|extra/i.test(clock) ? 'Full time · AET' : (upper === 'FT' ? 'Full time' : clock));
      out.set(f.id, {
        state: best.state, detail,
        hs: bestFlip ? best.away : best.home,
        aw: bestFlip ? best.home : best.away,
        homeLogo: '', awayLogo: ''
      });
    }
    return out;
  }
  async function espnLoad(force) {
    const scoresCfg = cfg.scores || {};
    if (scoresCfg.enabled === false || scoresCfg.enabled === 'false' || espnBusy) return;
    const now = Date.now(), list = scoreTargets(now);
    if (!list.length) return;
    if (!force && now - espnAt < scorePollMs()) return;
    espnBusy = true;
    try {
      const hasProviderDirectory = Array.isArray(apiDirectory.providers);
      const configured = providersFor('espnScoreboard');
      if (hasProviderDirectory && !configured.length) return;
      const bases = configured.length ? configured.map(p => p.url) : [scoreFeedUrl()];
      const dates = scoreDates(list);
      const boards = await Promise.all(bases.flatMap(base => dates.map(d => fetchScoreboard(base,d))));
      const seen = new Set(), events = [];
      boards.forEach(board => board.forEach(raw => {
        if (!raw || (raw.id && seen.has(raw.id))) return;
        if (raw.id) seen.add(raw.id);
        const parsed = scoreEvent(raw);
        if (parsed) events.push(parsed);
      }));
      const found = matchScoreEvents(list, events);
      for (const base of bases.filter(url => url.includes('/all/'))) {
        for (const f of list) {
          const leagueCode = String(f.scoreLeague || '').trim();
          if (found.has(f.id) || !leagueCode) continue;
          const leagueUrl = base.replace('/all/','/' + leagueCode + '/');
          const more = [];
          for (const date of scoreDates([f])) more.push(...await fetchScoreboard(leagueUrl,date));
          const extra = matchScoreEvents([f],more.map(scoreEvent).filter(Boolean));
          extra.forEach((value,key) => found.set(key,value));
        }
      }
      if (found.size) {
        found.forEach((value,key) => espn.set(key,value));
        rendered = '';
        render(false);
      }
      espnAt = now;
    } catch (_) { espnAt = now; }
    finally { espnBusy = false; }
    tick();
  }
  const espnFor = (f, now) => {
    const m = espn.get(f.id);
    if (!m) return null;
    if (m.state !== 'pre' && now < f.start - 45 * 60000) return null;
    return m;
  };
  const hasScore = m => !!m && m.state !== 'pre' && m.hs != null && m.aw != null;
  const cardPhase = (f, now) => { const m = espnFor(f, now); return m && m.state === 'post' ? 'ended' : (m && m.state === 'in' ? 'live' : phase(f, now)); };

  /* ---------- formatting ---------- */
  const timeOf = ms => new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  function dayKey(ms) { const d = new Date(ms); return d.getFullYear() + '-' + d.getMonth() + '-' + d.getDate(); }
  function dayLabel(ms) {
    const now = Date.now(), d = new Date(ms);
    if (dayKey(ms) === dayKey(now)) return 'Today';
    if (dayKey(ms) === dayKey(now + 86400000)) return 'Tomorrow';
    return d.toLocaleDateString(undefined, { weekday: 'long', day: 'numeric', month: 'long' });
  }
  function countdown(f, now) {
    const ph = phase(f, now);
    if (ph === 'live') { const m = Math.max(1, Math.floor((now - f.start) / 60000)); return 'Live now · ' + m + '\u2032'; }
    const mins = Math.max(0, Math.round((f.start - now) / 60000));
    if (mins < 1) return 'Starting now';
    if (mins < 60) return 'Starts in ' + mins + ' min';
    if (mins < 24 * 60) return 'Starts in ' + Math.floor(mins / 60) + 'h ' + String(mins % 60).padStart(2, '0') + 'm';
    return timeOf(f.start);
  }
  // Footer text: ESPN's live status when it has one, otherwise our own countdown.
  function whenText(f, now) {
    const m = espnFor(f, now);
    if (m && m.note) return m.note;
    if (m && m.state === 'in') return m.detail || 'Live now';
    if (m && m.state === 'post') return m.detail || 'Full time';
    return countdown(f, now);
  }
  function logo(v, name, fb) {
    const ini = '<span class="fx-ini">' + esc(name.trim().charAt(0).toUpperCase()) + '</span>';
    let url = '';
    if (/^\d+$/.test(v)) url = 'https://media.api-sports.io/football/teams/' + v + '.png';
    else if (/^https?:\/\//i.test(v)) url = v;
    else if (/^https?:\/\//i.test(fb || '')) url = fb;
    return '<span class="fx-logo">' + ini + (url ? '<img loading="lazy" decoding="async" referrerpolicy="no-referrer" alt="" src="' + esc(url) + '">' : '') + '</span>';
  }

  /* ---------- styles ---------- */
  const css = document.createElement('style');
  css.textContent = `
  .tiles{grid-template-columns:repeat(5,minmax(0,1fr))}
  @media(max-width:1100px) and (min-width:821px){.tiles .tile small{font-size:13px}.tile b{font-size:24px}}
  @media(max-width:820px){.tiles{grid-template-columns:1fr;gap:10px}.tile{height:78px}.tile svg{top:16px;width:42px;height:42px}.fx-badge{top:50%;right:14px;transform:translateY(-50%)}}
  .fx-badge{position:absolute;right:18px;top:18px;display:none;align-items:center;gap:7px;padding:5px 11px;border-radius:999px;background:#e5484d;color:#fff;font-size:11px;font-weight:900;letter-spacing:.12em}
  .fx-badge.on{display:inline-flex}.fx-badge i{width:7px;height:7px;border-radius:50%;background:#fff;animation:fxp 1.2s infinite}
  @keyframes fxp{50%{opacity:.25}}
  #fixturesView{background-image:linear-gradient(180deg,rgba(5,10,17,.76),rgba(5,10,17,.91)),url('https://res.cloudinary.com/hello-tickets/image/upload/c_limit%2Cf_auto%2Cq_auto%2Cw_1300/v1682598050/ajhi8tx2fabe6oeizrep.jpg');background-size:cover;background-position:center center;background-attachment:fixed;background-repeat:no-repeat}\n  #fixturesView .fx-body{max-width:1400px;margin:0 auto;padding:6px 20px 46px}
  .fx-sub{margin:0 0 4px;padding:4px 2px 0;font-size:15px;color:var(--muted,#8fa0b5)}
  .fx-chips{display:flex;gap:10px;overflow-x:auto;padding:12px 0 6px;scrollbar-width:none}.fx-chips::-webkit-scrollbar{display:none}
  .fx-day{display:flex;align-items:baseline;gap:12px;margin:22px 2px 12px}
  .fx-day h3{margin:0;font-size:22px;font-weight:700}.fx-day span{font-size:13px;color:var(--muted,#8fa0b5);letter-spacing:.06em}
  .fx-day.live h3{color:#ff6b6f}
  .fx-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(310px,1fr));gap:14px}
  .fxcard{position:relative;display:block;width:100%;padding:16px 18px;text-align:left;color:#fff;background:linear-gradient(160deg,#142233f2,#0b131df2);border:1px solid #2c3d52;border-radius:18px;transition:transform .15s,border-color .15s,box-shadow .15s}
  .fxcard:hover,.fxcard:focus-visible{transform:translateY(-4px);border-color:var(--accent,#1db4ea);box-shadow:0 0 0 2px var(--accent,#1db4ea),0 18px 44px #000a;outline:none}
  .fxcard.live{border-color:#e5484d99}
  .fx-top{display:flex;justify-content:space-between;align-items:center;gap:10px;margin-bottom:12px;font-size:11px;font-weight:800;letter-spacing:.1em;text-transform:uppercase;color:var(--accent2,#6fd6fb)}
  .fx-top span:first-child{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-width:0}
  .fx-pill{flex:none;padding:4px 10px;border-radius:999px;background:#ffffff14;color:#e9f0f7;letter-spacing:.06em}
  .fxcard.live .fx-pill{background:#e5484d;color:#fff}
  .fx-team{display:flex;align-items:center;gap:12px;padding:5px 0;font-size:18px;font-weight:700;line-height:1.2}
  .fx-team b{font-weight:700;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
  .fx-sc{margin-left:auto;flex:none;min-width:24px;padding-left:8px;text-align:right;font-size:24px;font-weight:900;line-height:1;font-variant-numeric:tabular-nums;color:#fff}
  .fx-sc.dim{color:#51647a;font-weight:700}
  .fxcard.live .fx-sc:not(.dim){color:var(--accent2,#6fd6fb)}
  .fx-logo{position:relative;flex:none;width:38px;height:38px;border-radius:50%;display:grid;place-items:center;background:#ffffff10;border:1px solid #ffffff18;overflow:hidden}
  .fx-logo img{position:absolute;inset:0;width:100%;height:100%;padding:5px;object-fit:contain}
  .fx-ini{font-size:15px;font-weight:900;color:#9fb2c7}
  .fx-foot{display:flex;justify-content:space-between;align-items:center;gap:10px;margin-top:12px;padding-top:12px;border-top:1px solid #ffffff12;font-size:13px;color:#aebdce}
  .fx-left{display:flex;align-items:center;gap:8px;min-width:0}
  .fx-when{min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
  .fx-src{flex:none;padding:2px 6px;border-radius:5px;background:#ffffff12;color:#8fa0b5;font-size:9.5px;font-weight:900;letter-spacing:.1em}
  .fxcard.live .fx-foot .fx-when{color:#ff8f93;font-weight:800}
  .fx-watch{flex:none;display:inline-flex;align-items:center;gap:6px;padding:6px 12px;border-radius:999px;background:var(--accent,#1db4ea);color:#03121b;font-size:12px;font-weight:900}
  .fx-empty{padding:60px 18px;text-align:center;line-height:1.7;color:var(--muted,#8fa0b5)}
  .fx-skel{height:150px;border-radius:18px;background:linear-gradient(90deg,#0f1a27,#16253a,#0f1a27);background-size:200% 100%;animation:sh 1.2s infinite}
  .fx-sheet{z-index:90;align-items:center}
  .fx-pop{position:relative;width:min(100%,480px);margin:auto;padding:28px 26px 24px;background:#0d1520;border:1px solid #2c3d52;border-radius:26px;box-shadow:0 30px 90px #000c;animation:up .25s ease both;max-height:94dvh;overflow-y:auto}
  .fx-layout{display:grid;grid-template-columns:minmax(0,1.05fr) minmax(0,.95fr);gap:22px;align-items:center}
  .fx-main,.fx-actions{min-width:0}
  .fx-main{padding-right:18px;border-right:1px solid #26384c}
  .fx-actions{display:flex;flex-direction:column;gap:10px;justify-content:center}
  .fx-actions .fx-dl,.fx-actions .fx-connect{margin:0}
  @media(max-width:820px){.fx-layout{display:flex;flex-direction:column;gap:10px}.fx-main,.fx-actions{display:contents}.fx-main{padding-right:0;border-right:0}.fx-main>.fx-match,.fx-main>h2,.fx-main>.fx-meta{order:0}.fx-actions .fx-dl{order:1;margin:0}.fx-main>.fx-opts{order:2}.fx-actions .fx-connect,.fx-actions .fx-ver{order:3}.fx-actions>.fx-meta{order:1}}
  @media(min-width:821px){.fx-pop{width:min(94vw,980px);padding:34px 32px}.fx-match{margin:8px 0 14px}.fx-match .fx-logo{width:62px;height:62px}.fx-pop h2{text-align:center;font-size:25px}.fx-meta{text-align:center;margin-bottom:18px}.fx-opt{padding:14px}.fx-actions .fx-dl{min-height:48px}.fx-actions .fx-connect{min-height:48px}}
  .fx-pop .fx-x{position:absolute;top:10px;right:10px;width:38px;height:38px;padding:0;border-radius:50%;background:#16222f;border:1px solid #2c3d52;color:#fff;font-size:15px}
  .fx-match{display:flex;align-items:center;justify-content:center;gap:14px;margin:4px 0 6px}
  .fx-match .fx-logo{width:52px;height:52px}.fx-match span.vs{font-size:12px;font-weight:900;letter-spacing:.12em;color:#7f90a5}
  .fx-match .fx-big{min-width:78px;text-align:center;font-size:34px;font-weight:900;letter-spacing:.04em;line-height:1;font-variant-numeric:tabular-nums}
  .fx-pop h2{margin:8px 0 4px;text-align:center;font-size:21px;font-weight:800;line-height:1.25}
  .fx-meta{margin:0 0 16px;text-align:center;font-size:13px;color:#8fa0b5}
  .fx-opts{display:grid;gap:10px;margin:0 0 16px}
  .fx-opt{display:flex;gap:13px;align-items:flex-start;padding:13px 14px;border-radius:16px;background:#101b28;border:1px solid #233246}
  .fx-opt .ic{flex:none;width:38px;height:38px;border-radius:12px;display:grid;place-items:center;font-size:19px;background:#1db4ea1f;border:1px solid #1db4ea44}
  .fx-opt>div>b{display:block;font-size:15px;margin-bottom:2px}.fx-opt p{margin:0;font-size:13px;line-height:1.5;color:#aebdce}.fx-opt p b{display:inline;font-size:inherit;color:#fff;font-weight:800}.fx-tip{margin:9px 0 0!important;padding:9px 11px;border-radius:11px;background:#e8365d14;border:1px solid #e8365d44;color:#d6dfeb!important}.fx-tip b{color:#ff9bb0!important}
  .fx-pop .fx-dl{width:100%;min-height:52px;font-size:16px;margin-bottom:10px}
  .fx-stream-choices{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-bottom:12px}
  .fx-stream-choices .fx-dl{margin:0}
  .fx-api-channel-list{display:grid;gap:7px;margin:0 0 12px}
  .fx-api-channel-list>b{font-size:12px;color:#aebdce;letter-spacing:.08em;text-transform:uppercase}
  .fx-api-channel{display:flex;align-items:center;justify-content:space-between;gap:12px;width:100%;min-height:42px;padding:9px 12px;border-radius:11px;background:#101b28;border:1px solid #2c4960;color:#fff;text-align:left;font:700 13px inherit}
  .fx-api-channel strong{color:var(--accent2,#6fd6fb);font-size:14px}
  @media(max-width:420px){.fx-stream-choices{grid-template-columns:1fr 1fr}.fx-stream-choices .fx-dl{font-size:15px}}
  .fx-pop .fx-connect{width:100%;min-height:46px}
  .fx-ver{margin-top:12px;text-align:center;font-size:11px;letter-spacing:.08em;color:#7f90a5}
  @media(max-width:600px){#fixturesView .fx-body{padding:4px 14px 40px}.fx-grid{grid-template-columns:1fr}}
  `;
  css.textContent += '\nhtml.tv .fx-pop,html.desktop-app .fx-pop{width:min(94vw,980px)}html.tv .fx-layout,html.desktop-app .fx-layout{display:grid;grid-template-columns:minmax(0,1.05fr) minmax(0,.95fr);gap:22px}html.tv .fx-main,html.desktop-app .fx-main{padding-right:18px;border-right:1px solid #26384c}html.tv .fx-actions,html.desktop-app .fx-actions{display:flex;flex-direction:column;gap:10px}';
  document.head.appendChild(css);

  /* ---------- compact multi-stream switch + phone player controls ----------
     tv.js updates one Switch 1/N button as the user cycles through every published stream. On phones the
     control stays labelled and easy to tap; match-only channel zapping and seek controls remain hidden. */
  const mm = s => ['body.fixture-streaming', 'body[data-mode=tv]'].map(p => p + ' ' + s).join(',');
  const phone = '@media(max-width:700px),(max-height:480px) and (max-width:1000px)';
  const ctl = document.createElement('style');
  ctl.id = 'fx-player-controls';
  ctl.textContent = `
  .player .controls #mainStream.active,.player .controls #backupStream.active{background:var(--accent);color:var(--ink)}
  .player .controls #mainStream:disabled,.player .controls #backupStream:disabled{opacity:.35}
  body.fixture-streaming .controls .tvonly{display:inline-flex!important}
  body.fixture-streaming .controls .tvonly.nomethod{display:none!important}
  body.fixture-streaming .player .controls #prevCh,body.fixture-streaming .player .controls #nextCh{display:none!important}
  ${phone}{
    body.fixture-streaming .player .controls #rewind,body.fixture-streaming .player .controls #forward,body.fixture-streaming .player .progress{display:none!important}
    ${mm('.player.controls-hidden .controls')}{opacity:1;pointer-events:auto}
  }
  @media(max-width:700px){
    ${mm('.player .controls')}{left:10px;right:10px;bottom:max(7px,env(safe-area-inset-bottom));transform:none;width:auto;max-width:none;display:flex;flex-wrap:wrap;justify-content:center;gap:4px;padding:5px;border-radius:13px;overflow:visible;background:#0a1119ed}
    ${mm('.player .controls::after')}{content:'';order:1;flex:0 0 100%;height:0;margin-top:-6px}
    ${mm('.player .controls button')}{order:2;flex:1 1 34px;min-width:34px;height:35px;line-height:35px;padding:0 5px;border-radius:9px;background:#ffffff12;font-size:11px;text-align:center}
    ${mm('.player .controls button svg')}{margin:0;width:16px;height:16px;vertical-align:-4px}
    ${mm('.player .controls button .lbl')}{display:none}
    ${mm('.player .controls #mainStream')}{order:0;flex:0 0 auto;min-width:94px;height:34px;line-height:34px;padding:0 12px;font-size:12px;font-weight:800;border:1px solid #ffffff26}
    ${mm('.player .controls #backupStream')}{display:none!important}
    ${mm('.player .controls #mainStream .lbl')}{display:inline!important}
    ${mm('.player .controls #tvMethod')}{order:0;flex:0 0 52px}
    ${mm('.player-head')}{padding-top:max(8px,env(safe-area-inset-top));padding-bottom:8px;gap:8px}
    ${mm('.player-head .title')}{font-size:15px;line-height:1.25}
  }
  @media(max-height:480px) and (max-width:1000px){
    ${mm('.player .controls')}{left:50%;right:auto;transform:translateX(-50%);width:max-content;max-width:calc(100% - 16px);flex-wrap:nowrap;overflow-x:auto;gap:4px;padding:5px;border-radius:999px;bottom:max(6px,env(safe-area-inset-bottom))}
    ${mm('.player .controls::after')}{display:none}
    ${mm('.player .controls button')}{order:0;flex:none;height:38px;line-height:38px;padding:0 12px;border-radius:999px;font-size:13px}
    ${mm('.player .controls button .lbl')}{display:none}
    ${mm('.player .controls #mainStream .lbl')}{display:inline!important}
    ${mm('.player .controls button svg')}{margin:0}
    ${mm('.player .controls #tvMethod')}{flex:none}
    ${mm('.player-head')}{padding-top:max(6px,env(safe-area-inset-top));padding-bottom:6px}
  }
  `;
  /* Mobile live-football embeds use their own iframe playback controls. */
  ctl.textContent += '\n@media(max-width:700px) and (pointer:coarse){body.fixture-streaming .player .controls,body.fixture-streaming .player .progress{display:none!important}}';
  document.head.appendChild(ctl);

  /* ---------- home tile ---------- */
  function addTile() {
    const nav = document.querySelector('#landing .tiles');
    if (!nav || $('goFixtures')) return;
    const b = document.createElement('button');
    b.type = 'button'; b.className = 'tile'; b.id = 'goFixtures'; b.dataset.go = 'fixtures';
    b.innerHTML = '<svg viewBox="0 0 24 24"><rect x="3" y="4" width="18" height="17" rx="2"/><path d="M3 9h18M8 2v4M16 2v4M8 14h3M13 14h3M8 18h3"/></svg>' +
      '<span class="fx-badge" id="fxBadge"><i></i><span id="fxBadgeTxt">LIVE</span></span>' +
      '<b>Live Football</b><small>Watch live and upcoming matches</small>';
    b.addEventListener('click', () => { if (window.deeprowssGo) window.deeprowssGo('fixtures'); else location.hash = 'fixtures'; });
    const connect = $('goConnect');
    nav.insertBefore(b, connect || null); // Movies, TV Channels, Fixtures, Connect with App
  }

  /* ---------- page ---------- */
  function leagues(list) { return ['All', ...Array.from(new Set(list.map(f => f.league))).sort()]; }
  function cardHtml(f, now) {
    const ph = cardPhase(f, now), m = espnFor(f, now);
    const pill = m && m.state === 'post' ? 'FT' : (ph === 'live' ? '● LIVE' : esc(timeOf(f.start)));
    return '<button type="button" class="fxcard ' + ph + '" data-id="' + esc(f.id) + '" aria-label="' + esc(f.home + ' vs ' + f.away) + '">' +
      '<div class="fx-top"><span>' + esc(f.league) + '</span><span class="fx-pill">' + pill + '</span></div>' +
      '<div class="fx-team">' + logo(f.homeLogo, f.home, m && m.homeLogo) + '<b>' + esc(f.home) + '</b></div>' +
      '<div class="fx-team">' + logo(f.awayLogo, f.away, m && m.awayLogo) + '<b>' + esc(f.away) + '</b></div>' +
      '<div class="fx-foot"><span></span><span class="fx-watch">▶ Watch</span></div></button>';
  }
  function render(force) {
    const root = $('fxList'); if (!root) return;
    const now = Date.now(), all = visible(now);
    const live = all.filter(f => cardPhase(f, now) === 'live').length;
    const badge = $('fxBadge');
    if (badge) { badge.classList.toggle('on', live > 0); $('fxBadgeTxt').textContent = live + ' LIVE'; }
    const names = leagues(all);
    if (!names.includes(league)) league = 'All';
    const list = league === 'All' ? all : all.filter(f => f.league === league);
    const scoreSig = f => { const m = espnFor(f, now); return m ? [m.state, m.hs, m.aw, m.note].join(':') : ''; };
    const sig = [league, names.join('|'), list.map(f => [f.id, f.home, f.away, f.start, f.league, f.homeLogo, f.awayLogo, cardPhase(f, now), scoreSig(f)].join('~')).join(',')].join('#');
    if (!force && sig === rendered) return;
    rendered = sig;

    const chips = $('fxChips');
    const tools = document.querySelector('#fixturesView .fx-tools');
    const fixturesView = $('fixturesView');
    const restoreReplayPosition = () => {
      if (tools && chips && chips.parentNode) chips.parentNode.insertBefore(tools, chips);
      if (fixturesView) fixturesView.classList.remove('fx-empty-mode');
    };
    chips.innerHTML = names.length > 2 ? names.map(n => '<button type="button" class="chip' + (n === league ? ' on' : '') + '" data-l="' + esc(n) + '">' + esc(n) + '</button>').join('') : '';
    $('fxCount').textContent = all.length ? all.length + (all.length === 1 ? ' match' : ' matches') + (live ? ' · ' + live + ' live now' : '') : '';

    if (!loaded) { restoreReplayPosition(); root.innerHTML = failed ? '<div class="fx-empty">Could not load fixtures.<br>Check your connection and press refresh.</div>' : '<div class="fx-grid"><div class="fx-skel"></div><div class="fx-skel"></div><div class="fx-skel"></div></div>'; return; }
    if (!list.length) {
      root.innerHTML = '<div class="fx-empty">No live or upcoming matches right now.<br>New fixtures appear here as soon as they are added.</div>';
      if (tools) root.appendChild(tools);
      if (fixturesView) fixturesView.classList.add('fx-empty-mode');
      return;
    }
    restoreReplayPosition();

    const groups = [], liveList = list.filter(f => cardPhase(f, now) === 'live');
    if (liveList.length) groups.push({ cls: 'live', title: 'Live now', sub: liveList.length + (liveList.length === 1 ? ' match' : ' matches'), items: liveList });
    const finishedList = list.filter(f => cardPhase(f, now) === 'ended');
    if (finishedList.length) groups.push({ cls: '', title: 'Recently finished', sub: finishedList.length + (finishedList.length === 1 ? ' match' : ' matches'), items: finishedList });
    const byDay = new Map();
    list.filter(f => cardPhase(f, now) === 'upcoming').forEach(f => { const k = dayKey(f.start); if (!byDay.has(k)) byDay.set(k, { cls: '', title: dayLabel(f.start), sub: '', items: [] }); byDay.get(k).items.push(f); });
    byDay.forEach(g => { g.sub = g.items.length + (g.items.length === 1 ? ' match' : ' matches'); groups.push(g); });
    root.innerHTML = groups.map(g => '<div class="fx-day ' + g.cls + '"><h3>' + esc(g.title) + '</h3><span>' + esc(g.sub) + '</span></div><div class="fx-grid">' + g.items.map(f => cardHtml(f, now)).join('') + '</div>').join('');
  }
  function tick() {
    const now = Date.now(), byId = new Map(fixtures.map(f => [f.id, f]));
    let changed = false;
    document.querySelectorAll('#fxList .fx-when').forEach(el => {
      const f = byId.get(el.dataset.id); if (!f) return;
      const card = el.closest('.fxcard');
      if (!card || !card.classList.contains(cardPhase(f, now))) { changed = true; return; }
      el.textContent = whenText(f, now);
    });
    if (changed) render(true); else render(false);
  }

  /* ---------- popup ---------- */
  const modal = document.createElement('div');
  modal.className = 'sheet fx-sheet'; modal.id = 'fxModal';
  modal.setAttribute('role', 'dialog'); modal.setAttribute('aria-modal', 'true'); modal.setAttribute('aria-label', 'Watch this match');
  const appUrl = () => {
    const u = (cfg.update && cfg.update.apkUrl) || (cfg.share && cfg.share.link) || '';
    try { const x = new URL(u); return /^https?:$/.test(x.protocol) ? x.href : ''; } catch (_) { return ''; }
  };
  const openDl = () => { if (window.deeprowssGo) window.deeprowssGo('downloads'); else location.hash = '#downloads'; };
  const where = () => window.deeprowssDesktop ? 'this Windows app' : 'this screen';
  function openModal(f) {
    const url = appUrl(), ver = cfg.update && cfg.update.version, now = Date.now(), live = phase(f, now) === 'live';
    const m = espnFor(f, now), has = hasScore(m);
    const desktopApp = !!window.deeprowssDesktop && window.deeprowssDesktop.platform === 'win32';
    const hasStreams = Array.isArray(f.streams) ? f.streams.some(s => /^https?:\/\//i.test(String(s && s.url || ''))) : /^https?:\/\//i.test(f.url || '');
    const allowAdPlayback = location.hostname === 'deeprowss.pages.dev' && hasStreams;
    const hasAlt = /^https?:\/\//i.test(f.altUrl || '');
    const download = desktopApp ? '' : (url ? '<button type="button" class="fx-dl" id="fxDl">⬇ Download Deeprowss App</button>' : '<p class="fx-meta">The download link is not available right now. Please try again in a moment.</p>');
    const watch = desktopApp && hasStreams
      ? '<button type="button" class="fx-dl" id="fxWatchWindows">▶ Watch here · Premium</button>'
      : (!allowAdPlayback ? '' : '<button type="button" class="fx-dl" id="fxWatchAds">▶ Continue watching with ads</button>');
    modal.innerHTML = '<div class="fx-pop">' +
      '<button type="button" class="fx-x" id="fxX" aria-label="Close">✕</button>' +
      '<div class="fx-layout"><section class="fx-main">' +
      '<div class="fx-match">' + logo(f.homeLogo, f.home, m && m.homeLogo) +
        (has ? '<span class="fx-big">' + esc(m.hs) + ' – ' + esc(m.aw) + '</span>' : '<span class="vs">VS</span>') +
        logo(f.awayLogo, f.away, m && m.awayLogo) + '</div>' +
      '<h2>' + esc(f.home) + ' vs ' + esc(f.away) + '</h2>' +
      '<p class="fx-meta">' + esc(f.league) + ' · ' + (has || live ? esc(whenText(f, now)) : esc(dayLabel(f.start)) + ', ' + esc(timeOf(f.start))) + '</p>' +
      '<div class="fx-opts">' +
        '<div class="fx-opt"><span class="ic">📱</span><div><b>Watch on your phone</b><p>Get the Deeprowss app and open this match from Fixtures. Live streams, scores and match analysis are all there.</p></div></div>' +
        '<div class="fx-opt"><span class="ic">📺</span><div><b>Use the original connection option</b><p>Non-subscribers can still use the existing <b>Connect with App</b> option: open <b>Smart Decoder</b> in the app, tap <b>Send to receiver page</b>, then scan the QR code here. You can also use the other existing viewing options in the app.</p><p class="fx-tip"><b>Direct playback:</b> Windows Premium subscribers can use <b>Watch here</b> to play immediately on this PC. If you are not subscribed, choose <b>Subscribe to watch directly</b> or continue with the original connection option.</p></div></div>' +
      '</div></section><section class="fx-actions">' +
      download + watch +
      (hasStreams && (desktopApp || allowAdPlayback)
        ? '<div class="fx-api-channel-list"><b>Available match channels</b>' +
          f.streams.map((s,i) => '<button type="button" class="fx-api-channel" data-stream-index="' + i + '"><span>' + esc(s.name || (i === 0 ? 'Main stream' : 'Alternative stream ' + (i+1))) + '</span><strong>▶</strong></button>').join('') +
          '</div>'
        : '') +
      '<button type="button" class="secondary fx-connect" id="fxConnect">Connect with App</button>' +
      (ver ? '<div class="fx-ver">LATEST VERSION ' + esc(ver) + '</div>' : '') + '</section></div></div>';
    $('fxX').onclick = closeModal;
    const play = backup => () => { closeModal(); if (window.deeprowssPlayFixture) window.deeprowssPlayFixture(f, backup); else { const s = document.getElementById('playState'); if (s) s.textContent = 'Player is unavailable. Please refresh and try again.'; } };
    const watchAds = $('fxWatchAds'); if (watchAds) watchAds.onclick = play(false);
    modal.querySelectorAll('[data-stream-index]').forEach(button => {
      button.onclick = async () => {
        const index = Number(button.dataset.streamIndex) || 0;
        if (desktopApp) {
          button.disabled = true;
          const allowed = typeof window.deeprowssFixtureAccess === 'function' &&
            await window.deeprowssFixtureAccess();
          if (!allowed) { button.disabled = false; return; }
        }
        closeModal();
        if (!window.deeprowssPlayFixture || !window.deeprowssPlayFixture(f, index)) {
          const state = document.getElementById('playState');
          if (state) state.textContent = 'The selected match channel could not be opened. Please refresh and try again.';
        }
      };
    });
    const watchWindows = $('fxWatchWindows');
    if (watchWindows) watchWindows.onclick = async () => {
      watchWindows.disabled = true;
      watchWindows.textContent = 'Checking Premium…';
      try {
        const allowed = typeof window.deeprowssFixtureAccess === 'function' &&
          await window.deeprowssFixtureAccess();
        if (!allowed) { watchWindows.disabled = false; watchWindows.textContent = '▶ Watch here · Premium'; return; }
        closeModal();
        if (!window.deeprowssPlayFixture || !window.deeprowssPlayFixture(f, false)) {
          const state = document.getElementById('playState');
          if (state) state.textContent = 'The live player could not be opened. Please refresh and try again.';
        }
      } catch (_) {
        watchWindows.disabled = false;
        watchWindows.textContent = 'Try again';
      }
    };
    $('fxConnect').onclick = () => { closeModal(); if (window.deeprowssGo) window.deeprowssGo('connect'); };
    const dl = $('fxDl'); if (dl) dl.onclick = () => openDl();
    modal.classList.add('open'); modalOpen = true;
    setTimeout(() => { const el = $('fxWatchAds') || $('fxDl') || $('fxConnect'); if (el) el.focus(); }, 40);
  }
  function closeModal() { modal.classList.remove('open'); modalOpen = false; }
  modal.addEventListener('click', e => { if (e.target === modal) closeModal(); });
  document.addEventListener('keydown', e => {
    if (!modalOpen) return;
    if (e.key === 'Escape' || e.key === 'Backspace') { e.preventDefault(); e.stopPropagation(); closeModal(); }
  }, true);
  const prevBack = window.deeprowssHandleBack;
  window.deeprowssHandleBack = () => { if (modalOpen) { closeModal(); return true; } return prevBack ? prevBack() : false; };

  /* ---------- home-screen search bridge (used by search.js) ----------
     Searches the same live / upcoming list shown on the Fixtures page. Words such as
     "football", "match" or "live" are treated as "show me everything". */
  const sNorm = v => String(v == null ? '' : v).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9 ]+/g, ' ').replace(/\s+/g, ' ').trim();
  const FX_GENERIC = new Set(['football', 'soccer', 'match', 'matches', 'live', 'fixture', 'fixtures', 'game', 'games', 'vs', 'v', 'today', 'tonight', 'stream', 'streams', 'watch', 'free', 'score', 'scores', 'event', 'events']);
  window.deeprowssFixtureSearch = {
    async search(q) {
      if (!loaded) { try { await load(); } catch (_) {} }
      const now = Date.now();
      const real = sNorm(q).split(' ').filter(w => w && !FX_GENERIC.has(w));
      return visible(now)
        .filter(f => { const hay = sNorm(f.home + ' ' + f.away + ' ' + f.league); return real.every(w => hay.includes(w)); })
        .map(f => Object.assign({}, f, { live: cardPhase(f, now) === 'live' }));
    },
    open(it) {
      const f = fixtures.find(x => x.id === (it && it.id)) || it;
      if (!f) return;
      if (window.deeprowssGo) window.deeprowssGo('fixtures'); else location.hash = '#fixtures';
      setTimeout(() => openModal(f), 260);
    }
  };

  /* ---------- start ---------- */
  addTile();
  document.body.appendChild(modal);
  const list = $('fxList');
  if (list) {
    list.addEventListener('click', e => {
      const c = e.target.closest('.fxcard'); if (!c) return;
      const f = fixtures.find(x => x.id === c.dataset.id); if (f) openModal(f);
    });
    $('fxChips').addEventListener('click', e => {
      const b = e.target.closest('[data-l]'); if (!b) return;
      league = b.dataset.l; render(true);
    });
    $('fxRefresh').onclick = () => { rendered = ''; load(); espnLoad(true); };
  }
  window.addEventListener('hashchange', () => { if (location.hash === '#fixtures') load(); });
  render(true);
  load();
  setInterval(() => { if (!document.hidden) load(); }, REFRESH_MS);
  setInterval(() => { if (!document.hidden) tick(); }, 30000);
  setInterval(() => { if (!document.hidden && location.hash === '#fixtures') espnLoad(false); }, 20000);
})();
