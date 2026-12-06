import 'services/remote_config.dart';

/// Central place for the things you are most likely to edit.
class AppConfig {
  static const appName = 'Deeprowss';

  /// True only for the separate Google Play build. The normal APK defaults to false.
  static const isPlayStoreBuild =
      String.fromEnvironment('PLAY_STORE_BUILD', defaultValue: 'false') == 'true';

  /// Set by the build using `--dart-define=APP_VERSION=...`.
  /// Falls back to `dev` when no build-time version is provided.
  static const appVersion =
      String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

  /// Drawer menu links. Leave a value empty to make its menu item show a
  /// "not set up yet" message instead of opening anything.
  static const websiteUrl = 'https://deeprowss.com';

  /// Address the match chat presents itself as (the chat database key may be
  /// limited to your website). Change it WITHOUT an app update: add
  /// `"chat": {"origin": "https://your-new-site.com"}` to app_config.json.
  static const defaultChatOrigin = 'https://footbolive.online/';
  static const joinUrl =
      'https://t.me/deeprows'; // Telegram / WhatsApp / Discord invite link
  static const updateUrl = ''; // direct APK link (app_config.json "update.apkUrl" wins)

  /// Settings you can change any time without a new APK (support-ad link,
  /// movie player / download links, app update link, live-chat switch):
  /// edit assets/data/app_config.json in your GitHub repo (see
  /// REMOTE_CONFIG.md). Empty = only the bundled copy and the defaults below.
  static const remoteConfigUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/app_config.json';

  /// Notice you can change without a new APK: edit assets/data/notice.json in
  /// your GitHub repo (see NOTICE.md). Shown in the menu's "Notice" item and,
  /// when the file says "popup": true, once when the app opens.
  /// Empty = only the bundled assets/data/notice.json is used.
  static const noticeUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/notice.json';

  /// Remote manual image advertisement (JSON; see assets/data/manual_ad.json).
  static const manualAdUrl = isPlayStoreBuild
      ? ''
      : 'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/manual_ad.json';

  /// Score pages opened in the in-app browser.
  static const footballScoreUrl =
      'https://www.livescore.com/en/football/';
  static const cricketScoreUrl =
      'https://www.cricbuzz.com/cricket-match/live-scores';

  /// Origin used as the base URL of the built-in HLS / MP4 / DASH player page.
  /// Some stream hosts only allow requests coming from your own site, so this
  /// mirrors the site the streams were originally played on.
  ///
  /// You can change it WITHOUT an app update: add `"player": {"origin":
  /// "https://your-new-site.com/"}` to app_config.json (see REMOTE_CONFIG.md).
  static const defaultPlayerOrigin = 'https://footbolive.online/';
  static String get playerOrigin => RemoteConfig.instance.playerOrigin;

  /// [playerOrigin] without the trailing slash (embeds, YouTube origin).
  static String get embedOrigin => playerOrigin.replaceFirst(RegExp(r'/+$'), '');

  /// All content lives inside this repo (`assets/data/*.json`) and ships with
  /// the app: `fixtures.json`, `highlights.json`, `movies.json` and `tv.json`.
  /// Edit those files and build a new APK to update the content.
  ///
  /// Optional remote feeds (same shape as the matching asset file). Leave a
  /// value empty to use only the bundled file. If you set one, the app fetches
  /// it on launch / pull-to-refresh and falls back to the bundled copy offline.
  static const fixturesUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/fixtures.json';
  static const highlightsUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/highlights.json';
  static const moviesUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/movies.json';
  static const tvUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/tv.json';

  /// ---- Matchora replays ---------------------------------------------------
  ///
  /// Finished games to watch again. The Highlights screen calls
  /// `<replaysBase>/api/v1/replays` and plays `<replaysBase>/embed/replay/<id>`
  /// in the app player (so the ad shield applies). Empty = Replays pill hidden.
  static const replaysBase = 'https://matchora.st';

  /// ---- IPTV Nexus (static JSON API, no key / auth) ----------------------
  ///
  /// Live channels with health data. The app downloads
  /// `<nexusBase>/api/v1/channels.online.json` (working channels only),
  /// keeps the best working stream per channel and merges the result into
  /// the TV tab after your own `tv.json` channels. Empty = Nexus off.
  static const nexusBase = 'https://dearbulut.github.io/iptv';
  static const nexusOnlinePath = '/api/v1/channels.online.json';

  /// Minimum time between Nexus downloads. Pull-to-refresh ignores it.
  static const nexusRefreshMinutes = 180;

  /// TV tab: play HLS / DASH / direct video links with the native player
  /// (ExoPlayer, real Referer + User-Agent headers, no CORS limits). Embed
  /// pages still use the web player. Set false to use the web player only.
  static const nativeTvPlayer = true;

  /// Hide channels flagged `is_nsfw` by the API.
  static const nexusHideNsfw = true;

  /// Cloudflare feed (traffic monitoring). When set, fixtures, highlights,
  /// movies, TV and the ticker are downloaded from
  /// `<feedBase>/feed/<fixtures|highlights|movies|tv|ticker>.json`
  /// through your Cloudflare Worker (see `cloudflare/README.md`), which fetches
  /// them from GitHub and records anonymous usage. If the Worker is down the
  /// app falls back to the GitHub links above, so keep those set.
  ///
  /// Example: `https://feed.deeprowss.com`.
  /// Empty = download from GitHub only.
  static const feedBase = 'https://deeprowss-feed.deeprows.workers.dev';

  /// Optional hosted copy of the Reels setup (same shape as
  /// `assets/data/reels_channels.json`, which is also the shape of the
  /// Deeprowss browser's `remote/config.json`). Edit that file on GitHub and
  /// Reels change without a new APK. Empty, or unreachable = the copy bundled
  /// in the app is used.
  ///
  /// Example: `https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/reels_channels.json`
  static const reelsConfigUrl = 'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/reels_channels.json';

  /// Hosted copy of `assets/data/payment_accounts.json` (the OPay and USDT
  /// details on the Remove Ads screen). Edit that file on GitHub and the
  /// details change without a new APK. Only a valid file is accepted; if it
  /// is unreachable or invalid, the last good copy, then the bundled one, is
  /// used. Empty = only the bundled copy.
  static const paymentAccountsUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/payment_accounts.json';

  /// Scrolling ticker on the home screen (same shape as
  /// `assets/data/ticker.json`).
  /// Set this to a raw URL to change the ticker text without a new APK.
  static const tickerUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/ticker.json';

  /// ---- Free vs Premium ---------------------------------------------------
  ///
  /// On start the app shows a plans page: FREE (everything, with the
  /// "We Need Your Support" page every [adIntervalMinutes] minutes of use) or
  /// PREMIUM (no ads, manual OPay / USDT payment confirmed on WhatsApp).
  /// Paystack is shown as Coming Soon until its setup is complete. The Worker
  /// handles activation and Decoder numbers; see SUBSCRIPTIONS.md.
  static const plansEnabled = true;

  /// false = the Premium / plans screens, the "Go Premium" menu item and the
  /// "Remove ads - go Premium" button are hidden (everything is still built
  /// and ready). Ads keep working. Set true to bring Premium back.
  static const showSubscriptions = !isPlayStoreBuild;

  /// true = everyone can open the Movies page, but the Play and Download
  /// buttons send people to upgrade unless they are Premium (the logged-in
  /// Gmail has paid). false = movies are open to everyone again.
  static const moviesPremiumOnly = true;

  /// ---- Ad-free tokens ------------------------------------------------------
  ///
  /// true = the menu shows "Remove ads". The person taps "Request token", you
  /// answer on the Worker admin page (`/sub/admin?token=<ADMIN_TOKEN>`), and
  /// the token appears in their app (or you send it by chat). Entering a token
  /// removes ALL ads on that phone for the days you chose. Works while
  /// Premium/payments are hidden; needs [feedBase] and the Worker's D1 `DB`.
  /// See TOKENS.md.
  static const showRemoveAds = !isPlayStoreBuild;

  /// Chat message that is pre-filled when the person messages you for a token
  /// (their ID is added under it). Uses [whatsappUrl], or [joinUrl] if empty.
  static const tokenRequestMessage =
      'I need token to remove ads from deeprowss app';

  /// true: the plans page shows on every launch for people who are not
  /// premium. false: only on the first launch and after a premium ends.
  static const showPlansEveryStart = true;

  /// Shown only until the Worker answers; the real price lives in the
  /// Worker (`PRICE_NGN`, default 2000) so one change updates every phone.
  static const premiumPriceFallbackNgn = 2000;

  /// Yearly price shown until the Worker answers (set PRICE_NGN_YEAR there).
  static const premiumYearPriceFallbackNgn = 20000;

  /// WhatsApp chat for people who cannot pay online (manual activation).
  /// Example: `https://wa.me/2348012345678`. Empty = the button tells the
  /// person it is coming soon. The app adds the person's ID to the message.
  static const whatsappUrl = 'https://wa.me/2347041629630';
  /// ---- Remove-ads payment details (shown on the Premium page) ------------
  static const payBankProvider = 'OPAY';
  static const payBankAccountName = 'Taiwo';
  static const payBankAccountNumber = '9028840867';
  static const payCryptoProvider = 'USDT';
  static const payCryptoNetwork = 'TRC20';
  static const payCryptoAccountName = 'Taiwo';
  static const payCryptoAddress = 'TFijBKULxEJuJwgj9nrEcQHvTuweKQoZ2M';

  /// WhatsApp chat that receives payment receipts (+234 704 162 9630).
  static const receiptWhatsappUrl = 'https://wa.me/2347041629630';

  /// WhatsApp chat behind "Message Admin" on the login / sign-up screen.
  static const adminWhatsappUrl = 'https://wa.me/2347041629630';
  static const whatsappMessage =
      'Hello, I want to pay for Deeprowss Premium manually.';

  /// ---- "We Need Your Support" ad page (free plan) --------------------------
  ///
  /// Appears after [adIntervalMinutes] minutes of real use (the clock only
  /// runs while the app is open on screen and keeps counting across
  /// launches). Premium people never see it. The person opens
  /// [supportUrl] (your ad / smart link); once it has loaded, [supportViewSeconds]
  /// count down and then "Skip Ad" appears. The page never closes by itself.
  /// [supportUrl] empty = no ads at all.
  static const supportUrl = isPlayStoreBuild
      ? ''
      : 'https://www.profitableratecpmnetwork.com/iqv44jk21?key=c2752cc0c9c553ac66e4fb16cdb95f60';
  static const adIntervalMinutes = 10;

  /// "Or watch ad" unlock: a free person can watch one ad page for
  /// [adUnlockSeconds] seconds (Skip Ad appears after that) to unlock Movies
  /// and TV channels for [adUnlockMinutes] minutes. After that the ad comes
  /// back. Premium people never see it. false = the option is hidden.
  static const adUnlockEnabled = !isPlayStoreBuild;
  static const adUnlockSeconds = 40;
  static const adUnlockMinutes = 10;
  static const supportViewSeconds = 6; // seconds after load before Skip Ad appears (never auto-closes)

  /// If the support page cannot load (offline / dead link) nobody is locked
  /// out; the overlay comes back after this many minutes of use.
  static const adRetryMinutes = 3;

  /// The FIRST tap on a fixture, highlight, TV channel or movie in each app
  /// launch shows the overlay; after that it comes back every
  /// [adIntervalMinutes] minutes of use. false = timer only.
  static const supportOnFirstTap = true;

  /// false = the "We Need Your Support" overlay (Click Here + instructions) is
  /// HIDDEN. Instead the ad page ([supportUrl]) opens straight away on the
  /// first tap and shows only a short wait message. true = old overlay back.
  static const supportOverlayVisible = false;

  /// Message on the bar while the ad page is loading.
  static const supportWaitText = 'Ad support timeout: please wait';

  /// NOT USED any more by the ad page: once it has fully loaded it stays on
  /// screen until the person taps Skip Ad (it never closes by itself).
  /// Kept only so older references still compile.
  static const supportAfterLoadSeconds = 10;

  /// Seconds after the ad has fully loaded before "Skip Ad" becomes tappable.
  static const supportSkipAfterSeconds = 6;

  /// The ad page is loaded in the BACKGROUND this many seconds before it is
  /// due (and once when the app starts), so it appears instantly when shown.
  /// 0 = no preloading (the page starts loading only when the ad is due).
  static const adPreloadLeadSeconds = 60;
  static const adPreloadOnStart = true;

  /// Embedded streams: download the embed page, strip ad networks from it and
  /// show it as the main page (so on-screen ad cards can be removed). If it
  /// misbehaves for a host, set this to false to use the plain iframe first.
  static const cleanEmbedFirst = true;

  /// A preloaded page older than this is thrown away and loaded again.
  static const adPreloadMaxAgeSeconds = 240;

  /// The ad page is never cut off while it is loading. Only if it is still
  /// loading after this many seconds is it treated as loaded (so a page that
  /// never reports "finished" can't hold anyone for ever).
  static const supportMaxLoadSeconds = 40;

  /// Show the "Thanks" banner after the ad page closes.
  static const supportThanksBanner = false;

  /// Old 12-hour card-tap rule (not used any more; kept for the unit test).
  static const supportOnCardTap = false;
  static const supportIntervalHours = 12;
  static const supportRetryHours =
      1; // if the support page can't load, ask again after

  /// ---- TMDB (themoviedb.org) -------------------------------------------
  ///
  /// The TMDB id is the single key for a title: it is turned into the player
  /// link and the download link below, and TMDB supplies the name, poster,
  /// rating, genres and release date.
  ///
  /// v3 API key. Override at build time with
  /// `--dart-define=TMDB_API_KEY=...` (the GitHub workflow can pass a repo
  /// secret). Leave empty to switch every TMDB feature off.
  static const tmdbApiKey = String.fromEnvironment(
    'TMDB_API_KEY',
    defaultValue: 'b83de997ce0ca0406c12cab7f256e43a',
  );

  /// Player (embed) links:  <embedBase>/movie/<tmdb id>  and
  ///                        <embedBase>/tv/<tmdb id>
  static const embedBase = 'https://vsembed.su/embed';

  /// Backup player used by the Switch button on every movie / series page:
  ///   <altEmbedBase>/movie/<tmdb id>
  ///   <altEmbedBase>/tv/<tmdb id>/1/1
  static const altEmbedBase = 'https://web.nxsha.app/embed';

  /// ---- Deeprows Browser promotion (movie Download button) -----------------
  ///
  /// Tapping Download on a movie shows a pop-up: get the Deeprows Browser (the
  /// app downloads + installs it, then opens the movie download page in it)
  /// or use the phone's own browser. If the browser is already installed the
  /// page opens straight in it ([partnerOpenDirectIfInstalled]).
  ///
  /// [partnerBrowserApkUrl] must be a DIRECT link to the .apk file (not a web
  /// page). [partnerBrowserPackage] is the browser's Android package name,
  /// e.g. `com.deeprows.browser`. Either empty = no pop-up, Download opens the
  /// phone's browser as before.
  static const partnerBrowserName = 'Deeprows Browser';
  static const partnerBrowserApkUrl = isPlayStoreBuild
      ? ''
      : 'https://archive.org/download/deeprowss-browser/Deeprowss%20Browser.apk';
  static const partnerBrowserPackage = 'com.deeprows.browser';
  static const partnerOpenDirectIfInstalled = true;

  /// Download links:  <downloadBase>/movie/<tmdb id>  and
  ///                  <downloadBase>/tv/<tmdb id>
  static const downloadBase = 'https://web.nxsha.app/dl';

  /// Adds TMDB's trending movies + series (about 40 titles) after the titles
  /// listed in `movies.json`. Set to false to show only your own list.
  static const tmdbTrending = true;

  /// Picking a category pill (Drama, Action, ...) also lists that category's
  /// popular TMDB movies and series after your own titles.
  static const tmdbCategories = true;

  /// Search box in Movies also searches the whole TMDB catalogue.
  static const tmdbSearch = true;

  /// Used when a fixture has no explicit duration (minutes).
  static const defaultMatchMinutes = 96;

  static const userAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';
}
