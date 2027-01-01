// Sync Matchora's live feed into the canonical fixtures.json.
// All API timestamps are Unix seconds (UTC); never reinterpret them as local time.
import { readFile, writeFile } from "node:fs/promises";

const FILE = "assets/data/fixtures.json";
const ENDPOINTS_FILE = "assets/data/api_endpoints.json";
const endpointConfig = JSON.parse(await readFile(ENDPOINTS_FILE, "utf8"));
if (endpointConfig?.matchora?.scheduleEnabled === false) {
  console.log("Matchora live feed sync is disabled by api_endpoints.json; fixtures.json was not changed.");
  process.exit(0);
}
const API = (process.env.MATCHORA_LIVE_URL || endpointConfig?.matchora?.scheduleUrl || "https://matchora.st/api/v1/live").replace(/\/$/, "");
const WAT_MS = 60 * 60 * 1000;
const now = Date.now();
const nigeriaToday = new Date(now + WAT_MS);
const ymd = d => `${d.getUTCFullYear()}-${String(d.getUTCMonth()+1).padStart(2,"0")}-${String(d.getUTCDate()).padStart(2,"0")}`;
const dates = [ymd(nigeriaToday), ymd(new Date(nigeriaToday.getTime()+86400000))];

function rowsOf(payload) {
  if (Array.isArray(payload)) return payload;
  for (const key of ["events","matches","fixtures","data","items"]) {
    if (Array.isArray(payload?.[key])) return payload[key];
  }
  return [];
}
function unixSeconds(value) {
  if (typeof value === "number" && Number.isFinite(value)) return value > 1e12 ? Math.floor(value/1000) : Math.floor(value);
  if (typeof value === "string" && /^\d{9,13}$/.test(value.trim())) {
    const n = Number(value); return n > 1e12 ? Math.floor(n/1000) : n;
  }
  const parsed = Date.parse(String(value ?? ""));
  return Number.isFinite(parsed) ? Math.floor(parsed/1000) : 0;
}
function safeUrl(value) {
  try { const u = new URL(String(value ?? "")); return u.protocol === "https:" ? u.href : ""; }
  catch { return ""; }
}
function normalise(event) {
  const id = String(event.id ?? event.event_id ?? "").trim();
  const home = String(event.home ?? event.home_team ?? "").trim();
  const away = String(event.away ?? event.away_team ?? "").trim();
  const kickoff = unixSeconds(event.kickoff ?? event.timestamp ?? event.start_time);
  if (!id || !home || !away || !kickoff) return null;
  const sport = String(event.sport ?? event.category ?? "Football").trim();
  if (!/soccer|football|hockey|ice hockey/i.test(sport + " " + String(event.league ?? ""))) return null;
  const live = event.live === true || /^(live|1h|2h|ht|3p|2p|1p|ot|in progress)$/i.test(String(event.status ?? ""));
  const finished = event.finished === true || /^(ft|aet|pen|finished|final|ended|complete|completed)$/i.test(String(event.status ?? ""));
  const status = live ? "live" : finished ? "finished" : String(event.status ?? "upcoming");
  return {
    id: `matchora:${id}`, source: "matchora", providerId: id,
    home, away, league: String(event.league ?? event.competition ?? sport),
    sport, kickoff: new Date(kickoff * 1000).toISOString(),
    duration: /hockey|nhl|ahl|pwhl/i.test(sport + " " + (event.league ?? "")) ? 180 : 130,
    status, live, finished,
    homeLogo: safeUrl(event.home_badge ?? event.homeBadge ?? event.home_logo),
    awayLogo: safeUrl(event.away_badge ?? event.awayBadge ?? event.away_logo),
    url: safeUrl(event.embed_url ?? event.embedUrl),
    altUrl: "", altUrl2: "", altUrl3: "", goalPush: false, manualStreams: [],
  };
}

const imported = new Map();
for (const date of dates) {
  const url = new URL(API);
  url.searchParams.set("date", date);
  url.searchParams.set("_refresh", String(Date.now()));
  const response = await fetch(url, { headers: { accept: "application/json", "cache-control": "no-cache" }, signal: AbortSignal.timeout(20000) });
  if (!response.ok) throw new Error(`Matchora live API returned HTTP ${response.status} for ${date}`);
  const payload = await response.json();
  const rows = rowsOf(payload);
  if (!rows.length && !Array.isArray(payload) && !Object.keys(payload ?? {}).length) throw new Error("Matchora returned an empty/invalid payload");
  for (const event of rows) {
    const item = normalise(event);
    if (item) imported.set(item.id, item);
  }
}

// Keep hand-managed fixtures untouched. Replace only the Matchora-managed rows.
const current = JSON.parse(await readFile(FILE, "utf8"));
if (!Array.isArray(current)) throw new Error("fixtures.json must remain a JSON array");
const manual = current.filter(item => item?.source !== "matchora" && !String(item?.id ?? "").startsWith("matchora:"));
const next = [...manual, ...imported.values()].sort((a,b) => Date.parse(a.kickoff)-Date.parse(b.kickoff));
await writeFile(FILE, JSON.stringify(next, null, 2) + "\n");
console.log(`Matchora live sync: ${imported.size} imported/upserted across ${dates.join(", ")}; ${manual.length} manually managed fixtures preserved.`);
