// Pure logic for the per-match GOAL push notifications (no Firebase, no
// network) so it can be unit-tested: scripts/goal_alerts.test.mjs
//
// Every valid fixture in assets/data/fixtures.json gets goal alerts.
// Stream URLs are deliberately irrelevant: a match can be notified even when
// its playback links are supplied separately by an API provider.
//
// Matching of fixture <-> ESPN event follows the same rules as the app's
// lib/services/score_service.dart, so the pushed score is always the score
// printed on the match card.
import { parseKickoff } from "../functions/kickoff.js";

const MIN = 60000;

/** Reads true / "true" / "yes" / "on" / 1 as on. Anything else is off. */
export function isOn(v) {
  if (v === true || v === 1) return true;
  const s = String(v ?? "").trim().toLowerCase();
  return s === "true" || s === "yes" || s === "on" || s === "1";
}

/** Accepts [..] or {fixtures|matches|items: [..]} like the app's feed. */
export function goalFixtures(data) {
  let list = [];
  if (Array.isArray(data)) list = data;
  else if (data && typeof data === "object") {
    for (const key of ["fixtures", "matches", "items"]) {
      if (Array.isArray(data[key])) { list = data[key]; break; }
    }
  }
  const out = [];
  for (const raw of list) {
    if (!raw || typeof raw !== "object") continue;
    const home = String(raw.home ?? "").trim();
    const away = String(raw.away ?? "").trim();
    const kickoffMs = parseKickoff(raw.kickoff);
    if (!home || !away || kickoffMs === null) continue;
    const dur = Number(raw.duration);
    out.push({
      id: String(raw.id ?? "").trim() || `${home}-${away}-${raw.kickoff}`,
      home,
      away,
      league: String(raw.league ?? "").trim(),
      kickoffMs,
      durationMin: Number.isFinite(dur) && dur > 0 ? dur : 130,
      scoreLeague: String(raw.scoreLeague ?? "").trim(),
      // Keep the legacy field for compatibility, but do not make alerts
      // depend on a manually maintained per-fixture flag or stream URL.
      goalPush: true,
    });
  }
  return out;
}

/** Flagged matches that are on now (or about to start). */
export function activeGoalFixtures(fixtures, nowMs) {
  return fixtures.filter(
    (f) =>
      nowMs >= f.kickoffMs - 15 * MIN &&
      nowMs <= f.kickoffMs + (f.durationMin + 45) * MIN,
  );
}

// ------------------------------------------------------------ ESPN parsing

export function parseEvents(json) {
  const out = [];
  const events = json && Array.isArray(json.events) ? json.events : [];
  for (const e of events) {
    try {
      const comp = e?.competitions?.[0];
      const list = comp?.competitors;
      if (!comp || !Array.isArray(list)) continue;
      const home = list.find((c) => c?.homeAway === "home");
      const away = list.find((c) => c?.homeAway === "away");
      if (!home || !away) continue;
      const status = comp.status ?? e.status;
      const type = status?.type ?? {};
      const state = String(type.state ?? "");
      const name = String(type.name ?? "").toUpperCase();
      if (state !== "in" && state !== "post") continue;
      if (/POSTPON|CANCEL|ABANDON|FORFEIT|SUSPEND|DELAY/.test(name)) continue;

      const names = (c) => {
        const t = c.team ?? {};
        return ["displayName", "shortDisplayName", "name", "location", "abbreviation"]
          .map((k) => String(t[k] ?? "").trim())
          .filter(Boolean);
      };
      const plays = (Array.isArray(comp.details) ? comp.details : [])
        .filter((d) => d && d.scoringPlay === true)
        .map((d) => ({
          minute: String(d.clock?.displayValue ?? "").trim(),
          scorer: String(d.athletesInvolved?.[0]?.displayName ?? "").trim(),
          kind: String(d.type?.text ?? "").trim(),
          teamId: String(d.team?.id ?? ""),
        }));

      out.push({
        homeNames: names(home),
        awayNames: names(away),
        homeId: String(home.team?.id ?? ""),
        awayId: String(away.team?.id ?? ""),
        home: Number.parseInt(home.score ?? "", 10) || 0,
        away: Number.parseInt(away.score ?? "", 10) || 0,
        state,
        clock: String(status?.displayClock ?? "").trim(),
        date: Date.parse(e.date ?? comp.date ?? "") || null,
        plays,
      });
    } catch {
      continue;
    }
  }
  return out;
}

// ---------------------------------------------------------- name matching
// Same rules as ScoreService in the app.

const STOP = new Set(["fc", "cf", "afc", "sc", "ac", "as", "ssc", "cd", "ud", "fk", "sk", "bk", "club", "the", "sv"]);
const ALIAS = {
  man: "manchester", utd: "united", spurs: "tottenham", wolves: "wolverhampton",
  atleti: "atletico", intl: "international", st: "saint", nottm: "nottingham",
  notts: "nottingham",
};
const SQUAD = new Set(["w", "women", "u17", "u18", "u19", "u20", "u21", "u23", "ii", "b", "reserves"]);

export function tokens(name) {
  const s = String(name ?? "")
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/ß/g, "ss")
    .replace(/ł/g, "l")
    .replace(/ø/g, "o")
    .replace(/ı/g, "i")
    .replace(/[^a-z0-9]+/g, " ")
    .trim();
  if (!s) return [];
  const out = [];
  for (const t of s.split(" ")) {
    if (!t || STOP.has(t)) continue;
    out.push(ALIAS[t] ?? t);
  }
  return out;
}

const tokenMatch = (a, b) =>
  a === b || (a.length >= 3 && b.startsWith(a)) || (b.length >= 3 && a.startsWith(b));

export function teamMatches(fixtureName, candidates) {
  const ft = tokens(fixtureName);
  if (!ft.length) return false;
  for (const c of candidates) {
    const ct = tokens(c);
    if (!ct.length) continue;
    if (ft.join(" ") === ct.join(" ")) return true;
    const shorter = ft.length <= ct.length ? ft : ct;
    const longer = ft.length <= ct.length ? ct : ft;
    if (!shorter.every((s) => longer.some((l) => tokenMatch(s, l)))) continue;
    const extra = longer.filter((l) => !shorter.some((s) => tokenMatch(s, l)));
    if (extra.some((x) => SQUAD.has(x))) continue;
    return true;
  }
  return false;
}

/** fixture.id -> { home, away, clock, live, finished, plays } (fixture order). */
export function matchFixtures(fixtures, events) {
  const out = {};
  for (const f of fixtures) {
    let best = null;
    let bestFlip = false;
    let bestGap = null;
    for (const e of events) {
      const straight = teamMatches(f.home, e.homeNames) && teamMatches(f.away, e.awayNames);
      const flipped = !straight && teamMatches(f.home, e.awayNames) && teamMatches(f.away, e.homeNames);
      if (!straight && !flipped) continue;
      const gap = e.date == null ? 0 : Math.abs(e.date - f.kickoffMs);
      if (gap > 8 * 60 * MIN) continue;
      if (bestGap === null || gap < bestGap) {
        best = e;
        bestFlip = flipped;
        bestGap = gap;
      }
    }
    if (!best) continue;
    out[f.id] = {
      home: bestFlip ? best.away : best.home,
      away: bestFlip ? best.home : best.away,
      clock: best.clock,
      live: best.state === "in",
      finished: best.state === "post",
      plays: best.plays,
    };
  }
  return out;
}

// ------------------------------------------------------------ goal decision

/**
 * Decides whether a new score means "announce a goal".
 *   prev  = last stored score {home, away} or null (never seen)
 *   cur   = score now {home, away}
 *   ageMs = time since kick-off
 * Returns { next, announce } - `next` is what to store, `announce` is null or
 * { homeGoals, awayGoals }.
 *
 * Never seen before: counts from 0-0 if the match is young (so an early goal
 * is announced), but from the current score when the match is already well
 * under way (so switching goalPush on mid-match does not announce old goals).
 * A score that goes DOWN (goal disallowed / correction) is stored silently.
 */
export function decide(prev, cur, ageMs) {
  const base = prev ?? (ageMs > 15 * MIN ? { home: cur.home, away: cur.away } : { home: 0, away: 0 });
  const dh = cur.home - base.home;
  const da = cur.away - base.away;
  const next = { home: cur.home, away: cur.away };
  if (dh < 0 || da < 0) return { next, announce: null };
  if (dh === 0 && da === 0) return { next, announce: null };
  return { next, announce: { homeGoals: dh, awayGoals: da } };
}

/** FCM message (sent to the "goals" topic). */
export function buildGoalMessage(fixture, score, announce, topic = "goals") {
  const { homeGoals, awayGoals } = announce;
  const total = homeGoals + awayGoals;
  const latest = score.plays?.length ? score.plays[score.plays.length - 1] : null;

  const scoringTeam = homeGoals > 0 && awayGoals === 0 ? fixture.home
    : awayGoals > 0 && homeGoals === 0 ? fixture.away
    : "";
  const title = total === 1 && scoringTeam
    ? `⚽ GOAL! ${scoringTeam}`
    : scoringTeam
      ? `⚽ ${total} goals! ${scoringTeam}`
      : "⚽ Goals!";

  const line = `${fixture.home} ${score.home} - ${score.away} ${fixture.away}`;
  let who = "";
  if (latest) {
    const own = /own/i.test(latest.kind) ? " (og)" : /pen/i.test(latest.kind) ? " (pen)" : "";
    who = [latest.scorer ? `${latest.scorer}${own}` : "", latest.minute].filter(Boolean).join(" ");
  } else if (score.live && score.clock) {
    who = score.clock;
  }
  const body = who ? `${line} • ${who}` : line;

  return {
    topic,
    notification: { title, body },
    data: {
      type: "kickoff", // opens the Live tab on this match when tapped
      event: "goal",
      tab: "live",
      matchIds: fixture.id,
      home: fixture.home,
      away: fixture.away,
      kickoffMs: String(fixture.kickoffMs),
      score: `${score.home}-${score.away}`,
    },
    android: {
      priority: "high",
      ttl: 10 * MIN,
      notification: {
        channelId: "kickoff", // existing heads-up channel
        tag: `goal-${fixture.id}-${score.home + score.away}`,
      },
    },
  };
}

/** Firestore-safe document id for one match. */
export function stateKey(f) {
  return `${f.id}_${f.kickoffMs}`.replace(/[^\w-]/g, "_").slice(0, 400);
}
