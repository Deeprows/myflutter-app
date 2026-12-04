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


## API providers and endpoints (no new APK)

Edit **`assets/data/api_endpoints.json`** on GitHub to switch the app's data
providers and API addresses. The app downloads this file during startup and
caches the last valid version. Changes take effect the next time the app
refreshes its API directory; no APK rebuild is needed. If the file is offline,
the app uses its last saved copy and then the built-in defaults.

This is the API directory for the Android app. It is separate from
`api_providers.json`, which configures the AI prediction Worker.

| Section | What it controls |
|---|---|
| `fixtures.url` | Your remote match fixtures JSON |
| `highlights.url` | Highlights feed JSON |
| `movies.url` | Movie catalogue JSON |
| `tv.url` | Your manually managed TV channel JSON |
| `matchora.channelsUrl` | Matchora live channel catalogue |
| `matchora.scheduleUrl` | Matchora match schedule and match-specific streams |
| `matchora.channelsEnabled` / `scheduleEnabled` | Turn each Matchora feed on or off |
| `matchora.replaysBase` | Matchora replay service base address |
| `iptvNexus.baseUrl` + `channelsPath` | IPTV Nexus channel API |
| `iptvNexus.enabled` | Turn IPTV Nexus on or off |
| `iptvNexus.refreshMinutes` | How often the Nexus channel list is refreshed |
| `embedMe.gamesUrl` / `enabled` | Additional match-stream API |
| `scores.url` / `enabled` | Live-score API endpoint and switch |

Example:
```json
{
  "matchora": {
    "channelsEnabled": true,
    "channelsUrl": "https://matchora.st/api/v1/channels",
    "scheduleEnabled": true,
    "scheduleUrl": "https://matchora.st/api/v1/schedule?watchable=1",
    "replaysBase": "https://matchora.st",
    "referer": "https://matchora.st/"
  },
  "iptvNexus": {
    "enabled": true,
    "baseUrl": "https://dearbulut.github.io/iptv",
    "channelsPath": "/api/v1/channels.online.json",
    "refreshMinutes": 180
  }
}
```

**How to edit:** open `assets/data/api_endpoints.json` in the GitHub repository,
tap the pencil icon, change only the URL or enabled setting you need, then
commit the file. Keep the JSON syntax valid and use the exact response format
expected by the relevant provider. Switching to a different provider with a
different response format may still require a code update once; this file
changes endpoints and provider switches, not arbitrary API parsers.

**Security:** never place private API keys, passwords, or bearer tokens in this
public JSON file. Put secret credentials behind a secure Cloudflare Worker or
server-side proxy. Do not delete the existing endpoint sections unless you
intend to use the built-in defaults.
