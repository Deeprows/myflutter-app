// Sends a push notification when a club scores, ONLY for the matches that
// have  "goalPush": true  in assets/data/fixtures.json. Works when the app is
// closed (it is a normal FCM notification to the "goals" topic).
//
// Runs from GitHub Actions (.github/workflows/goal-alerts.yml). When a flagged
// match is on (or about to start) it stays alive and checks ESPN's free
// scoreboard every ~30 seconds; with nothing flagged it exits at once.
//
//   DRY_RUN=1 node scripts/goal_alerts.mjs   -> prints, sends nothing
//   TEST_GOAL=1                              -> sends one sample goal alert
//                                               ("Test FC 1 - 0 Demo United")
//
// Needs the FIREBASE_SERVICE_ACCOUNT secret (same as the kick-off reminders).
// The last known score of each match is kept in Firestore ("goal_state"), so
// overlapping runs never send the same goal twice.
import { readFileSync, existsSync } from "node:fs";
import { execFileSync } from "node:child_process";
import {
  goalFixtures,
  activeGoalFixtures,
  parseEvents,
  matchFixtures,
  decide,
  buildGoalMessage,
  stateKey,
} from "./goal_alerts_logic.mjs";

const DRY = process.env.DRY_RUN === "1";
const TEST = process.env.TEST_GOAL === "1";
const FILE = process.env.FIXTURES_FILE || "assets/data/fixtures.json";
const CONFIG_FILE = process.env.CONFIG_FILE || "assets/data/app_config.json";
const LOOP_MINUTES = Number(process.env.LOOP_MINUTES || 330);
const POLL_MS = Number(process.env.POLL_SECONDS || 30) * 1000;
const DEFAULT_SCORES_URL = "https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

let messaging = null;
let db = null;
const memState = new Map(); // dry-run / Firestore-down fallback

async function setupFirebase() {
  if (DRY) return;
  const raw = process.env.FIREBASE_SERVICE_ACCOUNT;
  if (!raw) throw new Error("FIREBASE_SERVICE_ACCOUNT secret is missing in this repository");
  const { initializeApp, cert } = await import("firebase-admin/app");
  initializeApp({ credential: cert(JSON.parse(raw)) });
  messaging = (await import("firebase-admin/messaging")).getMessaging();
  db = (await import("firebase-admin/firestore")).getFirestore();
}

function scoresUrl() {
  try {
    const cfg = JSON.parse(readFileSync(CONFIG_FILE, "utf8"));
    const u = String(cfg?.scores?.url ?? "").trim();
    if (u) return u;
  } catch {}
  return DEFAULT_SCORES_URL;
}

let lastFetch = 0;
/** Newest fixtures.json from GitHub (re-read every minute while running). */
function readFixtures(strict = false) {
  let text = null;
  if (!DRY && Date.now() - lastFetch > 60000) {
    lastFetch = Date.now();
    try {
      execFileSync("git", ["fetch", "--quiet", "--depth=1", "origin", "main"], { stdio: "ignore", timeout: 20000 });
      text = execFileSync("git", ["show", `FETCH_HEAD:${FILE}`], { stdio: ["ignore", "pipe", "ignore"] }).toString();
    } catch { text = null; }
  }
  try {
    return goalFixtures(JSON.parse(text ?? readFileSync(FILE, "utf8")));
  } catch (e) {
    console.error(`::error file=${FILE}::${FILE} cannot be read as JSON: ${e.message}`);
    if (strict) process.exit(1);
    return [];
  }
}

// ----------------------------------------------------------------- ESPN

const ymd = (d) =>
  `${d.getUTCFullYear()}${String(d.getUTCMonth() + 1).padStart(2, "0")}${String(d.getUTCDate()).padStart(2, "0")}`;

function datesFor(list) {
  const out = new Set();
  for (const f of list) {
    const k = new Date(f.kickoffMs);
    out.add(ymd(k));
    out.add(ymd(new Date(f.kickoffMs - 24 * 3600 * 1000)));
  }
  return out;
}

async function fetchEvents(base, date) {
  try {
    const u = new URL(base);
    u.searchParams.set("dates", date);
    const res = await fetch(u, { signal: AbortSignal.timeout(10000) });
    if (!res.ok) return [];
    return parseEvents(await res.json());
  } catch {
    return [];
  }
}

async function currentScores(active) {
  const base = scoresUrl();
  const events = [];
  for (const d of datesFor(active)) events.push(...(await fetchEvents(base, d)));
  const found = matchFixtures(active, events);
  // Same fallback as the app: league-specific feed for matches the "all"
  // feed did not list.
  if (base.includes("/all/")) {
    for (const f of active) {
      if (found[f.id] || !f.scoreLeague) continue;
      const url = base.replace("/all/", `/${f.scoreLeague}/`);
      const more = [];
      for (const d of datesFor([f])) more.push(...(await fetchEvents(url, d)));
      Object.assign(found, matchFixtures([f], more));
    }
  }
  return found;
}

// ----------------------------------------------------------- state + send

/** Atomically stores the new score and returns the goal(s) to announce. */
async function advance(f, score, nowMs) {
  const key = stateKey(f);
  const cur = { home: score.home, away: score.away };
  const age = nowMs - f.kickoffMs;
  if (DRY || !db) {
    const r = decide(memState.get(key) ?? null, cur, age);
    memState.set(key, r.next);
    return r.announce;
  }
  const ref = db.collection("goal_state").doc(key);
  try {
    return await db.runTransaction(async (tx) => {
      const snap = await tx.get(ref);
      const prev = snap.exists ? { home: snap.get("home"), away: snap.get("away") } : null;
      const r = decide(prev, cur, age);
      if (!prev || prev.home !== r.next.home || prev.away !== r.next.away) {
        tx.set(ref, { ...r.next, updatedAt: nowMs, expireAt: new Date(nowMs + 3 * 24 * 3600 * 1000) });
      }
      return r.announce;
    });
  } catch (e) {
    // Firestore unavailable: fall back to this run's memory.
    console.warn("Firestore state unavailable, using memory:", e.message);
    const r = decide(memState.get(key) ?? null, cur, age);
    memState.set(key, r.next);
    return r.announce;
  }
}

async function tick(fixtures) {
  const now = Date.now();
  const active = activeGoalFixtures(fixtures, now);
  if (!active.length) return;
  const scores = await currentScores(active);
  for (const f of active) {
    const s = scores[f.id];
    if (!s) continue;
    const announce = await advance(f, s, now);
    if (!announce) continue;
    const message = buildGoalMessage(f, s, announce);
    if (DRY) {
      console.log("[dry-run]", JSON.stringify(message));
      continue;
    }
    try {
      const id = await messaging.send(message);
      console.log(`Sent goal: ${message.notification.title} | ${message.notification.body} (${id})`);
    } catch (e) {
      // Put the old score back so the next check tries this goal again.
      try {
        await db.collection("goal_state").doc(stateKey(f)).set({
          home: s.home - announce.homeGoals,
          away: s.away - announce.awayGoals,
          updatedAt: Date.now(),
          expireAt: new Date(Date.now() + 3 * 24 * 3600 * 1000),
        });
      } catch {}
      throw e;
    }
  }
}

async function sendTest() {
  const f = { id: "test", home: "Test FC", away: "Demo United", league: "Notification test", kickoffMs: Date.now() };
  const message = buildGoalMessage(
    f,
    { home: 1, away: 0, clock: "23'", live: true, finished: false, plays: [{ minute: "23'", scorer: "Test Player", kind: "Goal", teamId: "" }] },
    { homeGoals: 1, awayGoals: 0 },
  );
  if (DRY) return console.log("[dry-run]", JSON.stringify(message));
  console.log("Sent test goal:", await messaging.send(message));
}

async function main() {
  if (TEST) {
    await setupFirebase();
    return sendTest();
  }
  const end = Date.now() + LOOP_MINUTES * 60000;
  let fixtures = readFixtures(true);
  const flagged = fixtures.filter((f) => f.goalPush);
  console.log(`${fixtures.length} valid fixture(s), ${flagged.length} with goalPush = true.`);

  const relevant = (list, now) =>
    list.filter((f) => f.goalPush && now <= f.kickoffMs + (f.durationMin + 45) * 60000 && f.kickoffMs < end + 15 * 60000);

  if (!relevant(fixtures, Date.now()).length) {
    console.log("No flagged match is on soon. Nothing to do.");
    return;
  }
  await setupFirebase();

  for (;;) {
    try {
      await tick(fixtures);
    } catch (e) {
      console.error(`::warning::Goal check failed, will retry: ${e.message}`);
    }
    if (Date.now() >= end) break;
    await sleep(POLL_MS);
    fixtures = readFixtures();
    if (!relevant(fixtures, Date.now()).length) break;
  }
  console.log("Done.");
}

main().catch((e) => { console.error("Goal notifier failed:", e); process.exit(1); });
