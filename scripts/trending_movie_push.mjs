// Daily Trending Movies push. Uses the same public TMDB v3 key as the app
// and Firestore to avoid repeating a title to the movies topic.
import { initializeApp, cert } from "firebase-admin/app";
import { getMessaging } from "firebase-admin/messaging";
import { getFirestore, FieldValue } from "firebase-admin/firestore";

const DRY = process.env.DRY_RUN === "1";
const FORCE_SEND = process.env.FORCE_SEND === "1";
const TMDB_KEY = process.env.TMDB_API_KEY || "b83de997ce0ca0406c12cab7f256e43a";
const SERVICE_ACCOUNT = process.env.FIREBASE_SERVICE_ACCOUNT;

export function chooseTrending(results, sentIds = []) {
  const sent = new Set(sentIds.map(String));
  return (Array.isArray(results) ? results : []).find((m) =>
    m && Number.isInteger(m.id) && m.id > 0 &&
    (m.media_type === "movie" || m.media_type === "tv") &&
    !sent.has(String(m.id)) &&
    String(m.title || m.name || "").trim()
  ) || null;
}

export function buildTrendingMessage(movie) {
  const tv = movie.media_type === "tv";
  const title = String(tv ? movie.name : movie.title).trim();
  const poster = movie.poster_path
    ? `https://image.tmdb.org/t/p/w780${movie.poster_path}`
    : "";
  return {
    topic: "movies",
    notification: {
      title: "🔥 Trending now on Deeprowss",
      body: `${title} is trending. Tap to discover and watch.`,
      ...(poster ? { imageUrl: poster } : {}),
    },
    data: {
      type: "movies",
      tab: "movies",
      movieId: String(movie.id),
      tmdbId: String(movie.id),
      mediaType: tv ? "tv" : "movie",
      title,
      ...(poster ? { image: poster } : {}),
    },
    android: {
      priority: "high",
      notification: {
        channelId: "content",
        ...(poster ? { imageUrl: poster } : {}),
      },
    },
  };
}

async function main() {
  if (!TMDB_KEY) throw new Error("TMDB_API_KEY is missing");
  const response = await fetch(
    `https://api.themoviedb.org/3/trending/all/day?api_key=${encodeURIComponent(TMDB_KEY)}&language=en-US&page=1`,
    { headers: { accept: "application/json" }, signal: AbortSignal.timeout(15000) }
  );
  if (!response.ok) throw new Error(`TMDB returned HTTP ${response.status}`);
  const payload = await response.json();
  const results = Array.isArray(payload.results) ? payload.results : [];
  if (!results.length) throw new Error("TMDB returned no trending titles");

  if (!DRY && !SERVICE_ACCOUNT) throw new Error("FIREBASE_SERVICE_ACCOUNT secret is missing");
  let db = null, messaging = null, stateRef = null, state = { ids: [] };
  if (!DRY) {
    const app = initializeApp({ credential: cert(JSON.parse(SERVICE_ACCOUNT)) });
    db = getFirestore(app);
    messaging = getMessaging(app);
    stateRef = db.collection("deeprowss_push_state").doc("trending_movies");
    const snap = await stateRef.get();
    state = snap.exists ? snap.data() : state;
  }

  const movie = chooseTrending(results, FORCE_SEND ? [] : (state.ids || []));
  if (!movie) {
    console.log("No unseen trending titles in today's TMDB list; no duplicate push sent.");
    return;
  }
  const message = buildTrendingMessage(movie);
  if (FORCE_SEND) console.log("FORCE_SEND enabled: sending the current top trending title even if previously announced.");
  if (DRY) {
    console.log("DRY_RUN - would send:");
    console.log(JSON.stringify(message, null, 2));
    return;
  }

  // Record only after FCM accepts the send. A failed send remains eligible.
  const messageId = await messaging.send(message);
  const ids = [...new Set([...(state.ids || []).map(String), String(movie.id)])].slice(-60);
  await stateRef.set({
    ids,
    lastMovieId: String(movie.id),
    lastTitle: String(movie.title || movie.name || ""),
    lastSentAt: FieldValue.serverTimestamp(),
    lastMessageId: messageId,
  }, { merge: true });
  console.log(`SENT trending movie: ${movie.title || movie.name} (TMDB ${movie.id}) - ${messageId}`);
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main().catch((error) => {
    console.error("Trending movie push failed:", error);
    process.exit(1);
  });
}
