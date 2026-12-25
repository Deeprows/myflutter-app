# Change things any time (no new APK)

Edit `assets/data/app_config.json` on GitHub: open the file, pencil icon,
change, **Commit changes**. Phones pick it up the next time the app opens or
comes back to the screen (GitHub can take a few minutes to refresh). Offline
phones use the last copy they saved. A key you delete uses the app's built-in
default, so you can never break the app by leaving something out.

```json
{
  "ads":    { "enabled": true, "supportUrl": "https://...", "intervalMinutes": 10, "skipAfterSeconds": 6 },
  "movies": { "embedBase": "https://vsembed.su/embed",
              "altEmbedBase": "https://web.nxsha.app/embed",
              "downloadBase": "https://web.nxsha.app/dl",
              "replaceHosts": ["vsembed.ru", "vsembed.su"] },
  "tmdb":   { "enabled": true, "apiKey": "", "language": "en-US" },
  "update": { "apkUrl": "", "version": "", "notes": "" },
  "chat":   { "enabled": true },
  "scores": { "enabled": true, "pollSeconds": 45,
              "url": "https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard" },
  "share":  { "message": "Get Deeprowss - live football, highlights, TV and movies",
              "link": "https://deeprowss.com" }
}
```

## Support ads
| Field | Meaning |
|---|---|
| `enabled` | `false` = no ads for anyone |
| `supportUrl` | The ad / smart link. Change it any time. Empty = no ads |
| `intervalMinutes` | Minutes of use between ads |
| `skipAfterSeconds` | Seconds after the ad loads before Skip Ad appears |

## Movies
Player links are built from the TMDB id: `<embedBase>/movie/<id>`,
`<embedBase>/tv/<id>`; backup player (Switch button) from `altEmbedBase`;
Download from `<downloadBase>/movie|tv/<id>`. Write the base **without** a
trailing slash and **without** the id. Rows in `movies.json` that still have a
full link on a host listed in `replaceHosts` are moved to `embedBase`
automatically; rows on other hosts are left alone.


## Receiver Movies & Live TV

The hosted receiver page and Windows Cinema load the same movie and channel
library. The receiver refreshes this file every five minutes, reloads the
movie catalogue about every ten minutes, refreshes TMDB recommendations every
fifteen minutes, and refreshes live channels about every thirty minutes.

| TMDB field | Meaning |
|---|---|
| `enabled` | `false` hides TMDB-powered recommendations and detail lookups on the receiver |
| `apiKey` | Optional TMDB v3 key override. Leave empty to use the receiver's built-in key |
| `language` | TMDB language tag, e.g. `en-US`, `fr-FR`, or `ar-SA` |

TMDB powers Trending Now, Top 10, Trending Movies, Latest Trailers, full
movie/series details, cast and crew, similar titles, and catalogue search.
The receiver reads all Deeprowss live channels from `assets/data/tv.json`
and merges in working channels from the IPTV Nexus online feed. Edit
`tv.json` to update your own channel list; the receiver picks up the changes
without rebuilding the Windows app.

The Windows desktop app opens this same receiver URL, so the hosted page is
the single source for the desktop and receiver movie / live TV interface.

## Update app
Put the **direct** link to the new `.apk` in `update.apkUrl` (it must end up
downloading the file, not show a web page). When someone taps **Update App**
in the menu the download starts right away with a progress bar, then Android's
installer opens. `version` and `notes` are optional labels for you. Empty
`apkUrl` = the button says "No update available right now". The new APK must be
signed with the same key as the installed one or Android refuses to install it.

## Live scores
Every match in `fixtures.json` is looked up by team names and kick-off time in
a free public football scoreboard (ESPN, no key). While the Live screen is open
the app checks every `pollSeconds` seconds; a found match shows the real score
and clock (`72'`, Half-time, Full-time) on its card. Matches not found keep the
normal countdown / timer. `"enabled": false` switches it off. `url` can point
to your own proxy as long as it returns ESPN-style JSON (`{"events": [...]}`).
Tips: write team names normally ("Manchester City" or "Man City" both work).
If a match never gets a score, add `"scoreLeague": "eng.1"` (ESPN's league
code) to that fixture so the app also asks that league's scoreboard. Make
`duration` long enough for the whole match, because the Live list sections are
still sorted by it.

## Share App
The menu's **Share App** sends the app's own APK file through the phone's share
sheet (Xender, SHAREit, WhatsApp...). `message` and `link` make the text that
goes with it: `message: link`. Put your download page in `link`. Empty `link`
= message only. Some apps (e.g. Xender) send only the file and ignore the text.

## Live chat
`"chat": { "enabled": false }` hides the match chat on football pages. Set
`true` to bring it back.


## API provider directory (no rebuild for supported adapters)

The API directory now has a provider registry in
`assets/data/api_endpoints.json`. It keeps the existing named settings for
backward compatibility, and adds a `providers` array. The app reads this
file at startup and caches the last valid copy.

### Provider fields

Every entry in `providers` has these fields:

| Field | Purpose |
|---|---|
| `id` | Unique permanent identifier; do not reuse an ID for a different feed |
| `name` | Human-readable provider name |
| `category` | `fixtures`, `scores`, `tv`, `matchStreams`, `movies`, `highlights`, etc. |
| `adapter` | Parser/integration already included in the app |
| `responseFormat` | Short description of the API response format |
| `url` | Full HTTP(S) endpoint |
| `enabled` | `true` to use it, `false` to switch it off |
| `priority` | Lower number means higher priority |
| `refreshMinutes` | Preferred refresh/cache interval |

### Current supported adapters

- `deeprowssFixtures` — Deeprowss fixture JSON format
- `deeprowssHighlights` — Deeprowss highlights JSON format
- `deeprowssMovies` — Deeprowss movie catalogue JSON format
- `deeprowssChannels` — Deeprowss manually maintained TV channel JSON format
- `matchoraChannels` — Matchora-compatible channel catalogue with `channels[].feeds[].embed_url`; multiple providers using this format are combined
- `matchoraSchedule` — Matchora-compatible match schedule and event stream format
- `iptvNexusChannels` — IPTV Nexus channel-list format
- `embedMeGames` — EmbedMe games/match-stream response format
- `espnScoreboard` — ESPN-compatible scoreboard response; multiple feeds are queried and their results combined
- `matchoraReplays` — Matchora-compatible replay response with a `replays` array and optional `next` cursor
- `matchoraSchedule` — Matchora multi-sport schedule response with an `events` array; the receiver Basketball page filters `sport: Basketball` and opens the returned match embed

### Adding another provider

1. Open [`assets/data/api_endpoints.json`](https://github.com/Deeprows/myflutter-app/edit/main/assets/data/api_endpoints.json).
2. Add a new object inside the `providers` array. Give it a unique `id`.
3. Choose an adapter whose response format the new website already supports.
4. Add its full endpoint URL, category, priority, refresh interval and `enabled: true`.
5. Commit the JSON file. The app will pick up the new configuration on its next API-directory refresh.

Example: an additional scoreboard endpoint that returns the same ESPN-style
`{"events":[...]}` structure:

```json
{
  "id": "another_scores_feed",
  "name": "Another Live Score Provider",
  "category": "scores",
  "adapter": "espnScoreboard",
  "responseFormat": "espn-scoreboard-v1",
  "url": "https://api.example.com/scoreboard",
  "enabled": true,
  "priority": 20,
  "refreshMinutes": 1
}
```

For a second channel catalogue that returns the same Matchora channel format,
use `"adapter": "matchoraChannels"`. Its feeds are combined with the other
enabled providers using that adapter.

### Important compatibility rule

The registry is expandable, but it does not download executable parsers.
A new website can be added without rebuilding only when its response matches
an adapter already supported by this installed app. If it uses a different
JSON structure, authentication flow, pagination method or special signing,
the app needs a one-time parser/integration update first. After that update,
its endpoint and enable/disable settings can be changed from this JSON file.

For safety, only HTTP(S) endpoint URLs are accepted. Do not put private API
keys, passwords or bearer tokens in this public file. Put secret credentials
behind a secure server-side proxy or Cloudflare Worker. Keep IDs unique and
JSON syntax valid. Lower priority numbers are tried first.


### Windows EXE and Android TV receiver

The browser-based receiver now reads the same remote `assets/data/api_endpoints.json`
directory as the Flutter app for supported receiver adapters:

- Matchora-compatible channel catalogues (`matchoraChannels`), combined by stream URL.
- IPTV Nexus-compatible channel lists (`iptvNexusChannels`), combined by stream URL.
- Deeprowss fixture arrays (`deeprowssFixtures`), combined by fixture ID.
- ESPN-compatible scoreboards (`espnScoreboard`), queried across all enabled feeds and combined before matching.
- Deeprowss movie catalogue arrays (`deeprowssMovies`), combined by movie ID or URL.
- Matchora-compatible replay pages (`matchoraReplays`), using the provider's pagination cursor.
- Matchora multi-sport schedule (`matchoraSchedule`): the receiver now has a dedicated Basketball home tile and schedule page, filters basketball events by their `sport` field, shows live/upcoming status, scores, league and channel counts, and opens the Matchora match embed.

The Android TV receiver opens the hosted receiver website, so it receives receiver
updates through the GitHub Pages deployment; changing the JSON directory does not
require reinstalling the Android TV APK. The Windows EXE uses its bundled receiver
files as a local/offline fallback and can also load the shared remote API directory.
The Windows package workflow is triggered when the API directory or receiver files
change, so its next packaged installer includes the latest local fallback.

Basketball schedules and any non-Matchora schedule formats still require a dedicated receiver parser and schedule view. The registry does not make an incompatible API response work automatically; add a provider only when it matches one of the listed adapters.


## Deeprowss Remote Control manifest

The hosted configuration is delivered through the stable Cloudflare endpoint:

`https://deeprowss-feed.deeprows.workers.dev/public/data/app_config.json`

The Flutter app loads its last-known-good copy immediately, refreshes the hosted
copy in the background, and retries when the app resumes. A network failure or
invalid JSON must never replace a valid cached configuration.

The root-level controls are:

| Key | Purpose |
|---|---|
| `remoteControl.configVersion` | Integer revision for the configuration document |
| `remoteControl.minimumAppVersion` | Minimum compatible app version label |
| `remoteControl.updatePolicy` | Describes the compatible-update policy; it does not install native code |
| `featureFlags` | Boolean switches for capabilities that have been wired to read them |
| `platforms` | Boolean availability values for each supported platform |

Example:

```json
{
  "remoteControl": {
    "configVersion": 2,
    "minimumAppVersion": "1.0.0",
    "updatePolicy": "silent-compatible"
  },
  "featureFlags": {
    "liveTv": true,
    "basketball": true,
    "movies": true,
    "highlights": true,
    "thread": true,
    "search": true,
    "scores": true,
    "replays": true,
    "subscriptions": true,
    "playerHints": true
  },
  "platforms": {
    "android": true,
    "androidTv": true,
    "windows": true,
    "webReceiver": true,
    "webos": true,
    "tizen": true
  }
}
```

The client exposes typed-safe accessors for feature and platform values. The
following controls are connected in the Flutter app:

- `liveTv`, `basketball`, `movies`, `thread`, and `search` filter bottom navigation.
- `highlights` and `movies` also guard their direct navigation/notification entry points.
- `scores` stops live-score polling without hiding fixtures.
- `replays` disables Matchora replay requests and clears the replay cache while leaving ordinary highlights available.
- `subscriptions` hides Premium and Remove Ads purchase surfaces; it does not bypass or weaken server-side entitlement checks.
- `playerHints` controls player instruction overlays.

Unknown flags default to the caller's safe fallback. Never use these flags to
download or execute code. New parsers, native player integrations, permissions,
and OS-level capabilities still require a signed platform update.

For the receiver and Windows Cinema, hosted web assets can update after the
site deployment; Android TV's hosted receiver view benefits from the same
deployment. The Windows packaged offline fallback changes with its next
installer build.

### Native application updates by platform

- **Windows installed EXE (NSIS):** the app checks GitHub Releases in the
  background, downloads a compatible update without interrupting use, and
  installs it the next time the user exits Deeprowss. No update dialog is
  required. Portable builds cannot safely replace their running executable
  and remain manual-update builds.
- **Android phone / Android TV APK:** remote content and supported settings
  update automatically. A new native APK still has to pass through Android's
  package installer, which requires user confirmation on ordinary devices.
  The app can download the APK and open the installer, but cannot silently
  install arbitrary updates without managed-device privileges or an approved
  store update flow.
- **Hosted web receiver:** deployed HTML, CSS and JavaScript changes are
  available without reinstalling the app. WebOS and Tizen native package
  updates remain subject to their platform installation/store rules.

A silent Windows update is only available after a newer signed installer and
its GitHub release metadata have been published. Keep the Windows package
version higher than the installed version for the updater to detect it.


## Remote visual redesign (no app rebuild)

The Flutter app supports a remotely delivered design-token layer in app_config.json. Change the palette, shared colours and Material corner radius; cached values apply at startup and new values apply when the hosted configuration refreshes.

Example:

```json
{
  "design": {
    "enabled": true,
    "palette": "Ocean Blue",
    "radius": 20,
    "colors": {
      "background": "#071426",
      "panel": "#0D1D33",
      "card": "#122744",
      "cardDeep": "#09182A",
      "accent": "#35A7FF",
      "accentSoft": "#91D2FF",
      "text": "#FFFFFF",
      "muted": "#B8C8D9",
      "dim": "#8296AE",
      "line": "#334A66",
      "green": "#35C77A",
      "onAccent": "#06121E",
      "isLight": false
    }
  }
}
```

Built-in palette names are supported; individual colour overrides are optional. Radius is safely clamped. Set design.enabled to false to restore the user's selected built-in theme. Shared Material theme styling and the screens that use Ui palette tokens update without rebuilding.

The same design section can also control the already-built navigation layout without a rebuild:
- `density`: `compact`, `comfortable` or `spacious`.
- `navigationHeight`: 56–92 logical pixels.
- `navigationIconSize`: 18–34 logical pixels.
- `navigationLabelSize`: 8–14 logical pixels.
- `miniPlayerVisible`: true or false.

The home page can also be rearranged using `homeSections` (allowed IDs: `live`, `thread`, `decoder`), and its welcome block, ticker and vertical spacing can be controlled with `welcomeVisible`, `tickerVisible` and `homeSpacing` (8–48 logical pixels). An empty or invalid section list falls back to the default three cards so the home page remains usable.

These settings are allowlisted and range-limited. Example:
```json
"design": {
  "enabled": true,
  "density": "compact",
  "navigationHeight": 64,
  "navigationIconSize": 24,
  "navigationLabelSize": 10,
  "miniPlayerVisible": false,
  "welcomeVisible": true,
  "tickerVisible": false,
  "homeSpacing": 18,
  "homeSections": ["decoder", "live", "thread"]
}
```

This is not arbitrary remote UI: new screens, structural layout changes, navigation logic, custom widgets and native capabilities still require a signed app release. The hosted receiver website can be redesigned separately and published without reinstalling Android TV or Windows clients that load that hosted page. The receiver also refreshes this safe design manifest on a five-minute interval and when it returns to the foreground or reconnects online. It caches the last valid manifest locally for offline startup; it only applies allowlisted colour tokens, radius, density and spacing values, never remote HTML or JavaScript.


### Live Events and Movies layout controls

The following allowlisted values can be changed remotely under `design`:

- `liveHeaderVisible`: show or hide the Live Events header and its summary.
- `liveFiltersVisible`: show or hide the All / Live / Upcoming / Ended filter row.
- `fixtureRadius`: fixture-card corner radius, clamped to 6–30 logical pixels.
- `moviesHeroVisible`: show or hide the Movies hero/search header.
- `movieFiltersVisible`: show or hide the Movies / Series / genre filter row.
- `playerControlsVisible`: show or hide the built-in stream/action controls in the standard and movie player layouts.
- `playerRelatedVisible`: show or hide related TV channel suggestions in the standard player layout.

These controls only rearrange or hide already-built UI. They do not remove content, entitlement checks, or native capabilities.
