import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Settings you can change WITHOUT a new APK: support-ad link, movie player /
/// download links, the app-update APK link and the live-chat switch.
///
/// They live in `assets/data/app_config.json` (see REMOTE_CONFIG.md). Order of
/// use: the file on GitHub -> the last copy saved on the phone -> the copy
/// bundled in the APK -> the defaults in [AppConfig]. A key that is missing
/// falls back to the next one, so a half-filled file never breaks the app.
class RemoteConfig with WidgetsBindingObserver {
  RemoteConfig._();
  static final RemoteConfig instance = RemoteConfig._();

  static const _kCache = 'cache_app_config';
  static const _refreshGap = Duration(seconds: 60);

  Map<String, dynamic> _data = const {};
  DateTime? _lastFetch;
  bool _observing = false;
  bool _fetching = false;

  /// Bumps every time new values were applied.
  final ValueNotifier<int> changed = ValueNotifier<int>(0);

  // ------------------------------------------------------------ loading

  /// Reads the saved / bundled copy (fast, local only) and then refreshes from
  /// the network in the background. Never throws.
  Future<void> init() async {
    var loaded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_kCache);
      if (cached != null) loaded = apply(cached);
    } catch (_) {}
    if (!loaded) {
      try {
        apply(await rootBundle.loadString('assets/data/app_config.json'));
      } catch (_) {}
    }
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  /// Downloads the file again (at most once a minute unless [force]).
  Future<void> refresh({bool force = false}) async {
    final url = AppConfig.remoteConfigUrl.trim();
    if (url.isEmpty || _fetching) return;
    final last = _lastFetch;
    if (!force && last != null && DateTime.now().difference(last) < _refreshGap) {
      return;
    }
    _fetching = true;
    _lastFetch = DateTime.now();
    try {
      final original = Uri.parse(url);
      final uri = original.replace(queryParameters: {
        ...original.queryParameters,
        '_refresh': DateTime.now().millisecondsSinceEpoch.toString(),
      });
      final r = await http.get(uri, headers: const {
        'Cache-Control': 'no-cache, no-store, max-age=0',
        'Pragma': 'no-cache',
      }).timeout(const Duration(seconds: 10));
      if (r.statusCode == 200) {
        final body = utf8.decode(r.bodyBytes);
        if (apply(body)) {
          try {
            (await SharedPreferences.getInstance()).setString(_kCache, body);
          } catch (_) {}
        }
      }
    } catch (_) {
      // Offline or GitHub down: keep what we have.
    } finally {
      _fetching = false;
    }
  }

  /// Applies a JSON text (or an already decoded map). Returns false and keeps
  /// the current values when it is not a JSON object.
  bool apply(Object? source) {
    try {
      final decoded = source is String ? jsonDecode(source) : source;
      if (decoded is! Map) return false;
      final candidate = Map<String, dynamic>.from(decoded);
      // Reject empty, unrelated, or malformed documents. Keep the previous
      // known-good configuration instead of replacing it with an empty map.
      const knownSections = {
        'ads', 'movies', 'update', 'chat', 'scores', 'player', 'share',
        'site', 'streamHint', 'bottomBar', 'playerHints', 'downloads',
        'tmdb', 'featureFlags', 'platforms', 'remoteControl', 'design',
      };
      if (!candidate.keys.any(knownSections.contains)) return false;
      final flags = candidate['featureFlags'];
      if (flags != null && flags is! Map) return false;
      final platforms = candidate['platforms'];
      if (platforms != null && platforms is! Map) return false;
      final design = candidate['design'];
      if (design != null && design is! Map) return false;
      _data = candidate;
      changed.value++;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Remote manifest metadata and safe feature switches. These switches only
  /// control capabilities already present in this installed build.
  int get configVersion {
    final value = _section('remoteControl')['configVersion'];
    return value is num ? value.toInt().clamp(1, 2147483647) : 1;
  }

  String get minimumAppVersion =>
      _str('remoteControl', 'minimumAppVersion', '');

  bool featureEnabled(String id, {bool fallback = true}) {
    final value = _section('featureFlags')[id];
    return value is bool ? value : fallback;
  }

  /// Safe visual tokens for restyling already-built screens.
  bool get designEnabled => _bool('design', 'enabled', true);
  String get designPalette => _str('design', 'palette', '');
  Map<String, dynamic> get designColors => _section('design')['colors'] is Map
      ? Map<String, dynamic>.from(_section('design')['colors'] as Map)
      : const {};
  double get designRadius => _number('design', 'radius', 16).clamp(6, 30).toDouble();
  double get designNavigationHeight => _number('design', 'navigationHeight', 72).clamp(56, 92).toDouble();
  double get designNavigationIconSize => _number('design', 'navigationIconSize', 28).clamp(18, 34).toDouble();
  double get designNavigationLabelSize => _number('design', 'navigationLabelSize', 11).clamp(8, 14).toDouble();
  bool get designMiniPlayerVisible => _bool('design', 'miniPlayerVisible', true);
  String get designDensity {
    final value = _str('design', 'density', 'comfortable').toLowerCase();
    return const {'compact', 'comfortable', 'spacious'}.contains(value) ? value : 'comfortable';
  }
  bool get designWelcomeVisible => _bool('design', 'welcomeVisible', true);
  bool get designTickerVisible => _bool('design', 'tickerVisible', true);
  double get designHomeSpacing => _number('design', 'homeSpacing', 26).clamp(8, 48).toDouble();
  bool get designLiveHeaderVisible => _bool('design', 'liveHeaderVisible', true);
  bool get designLiveFiltersVisible => _bool('design', 'liveFiltersVisible', true);
  double get designFixtureRadius => _number('design', 'fixtureRadius', 16).clamp(6, 30).toDouble();
  bool get designMoviesHeroVisible => _bool('design', 'moviesHeroVisible', true);
  bool get designMovieFiltersVisible => _bool('design', 'movieFiltersVisible', true);
  bool get designPlayerControlsVisible => _bool('design', 'playerControlsVisible', true);
  bool get designPlayerRelatedVisible => _bool('design', 'playerRelatedVisible', true);

  List<String> get designHomeSections {
    final raw = _section('design')['homeSections'];
    const allowed = {'live', 'thread', 'decoder'};
    if (raw is! List || raw.isEmpty) return const ['live', 'thread', 'decoder'];
    final seen = <String>{};
    final valid = raw.whereType<String>()
        .map((value) => value.trim().toLowerCase())
        .where((value) => allowed.contains(value) && seen.add(value))
        .toList();
    return valid.isEmpty ? const ['live', 'thread', 'decoder'] : valid;
  }
  double _number(String section, String key, double fallback) {
    final value = _section(section)[key];
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim()) ?? fallback;
    return fallback;
  }
  bool platformEnabled(String id, {bool fallback = true}) {
    final value = _section('platforms')[id];
    return value is bool ? value : fallback;
  }

  /// Forget everything (tests): every getter returns its [AppConfig] default.
  @visibleForTesting
  void reset() => _data = const {};

  // ------------------------------------------------------------- helpers

  Map<String, dynamic> _section(String name) {
    final s = _data[name];
    return s is Map ? Map<String, dynamic>.from(s) : const {};
  }

  /// A string that is present in the file wins, even when it is empty
  /// (e.g. an empty supportUrl switches ads off). Missing = [fallback].
  String _str(String section, String key, String fallback) {
    final v = _section(section)[key];
    return v is String ? v.trim() : fallback;
  }

  int _int(String section, String key, int fallback) {
    final v = _section(section)[key];
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? fallback;
    return fallback;
  }

  bool _bool(String section, String key, bool fallback) {
    final v = _section(section)[key];
    if (v is bool) return v;
    if (v is String) {
      final s = v.trim().toLowerCase();
      if (s == 'true') return true;
      if (s == 'false') return false;
    }
    return fallback;
  }

  String _base(String v) => v.replaceAll(RegExp(r'/+$'), '');

  // --------------------------------------------------------- bottom bar

  /// IDs enabled in the remotely editable bottom navigation. Order in the
  /// JSON is the visible order. Unknown IDs are ignored by the shell.
  List<String> get bottomBarItems {
    final raw = _section('bottomBar')['items'];
    if (raw is! List) {
      return const ['home', 'basketball', 'tv', 'movies', 'thread', 'search'];
    }
    return raw.whereType<Map>()
        .where((item) => item['enabled'] != false)
        .map((item) => (item['id'] ?? '').toString().trim().toLowerCase())
        .where((id) => const {
          'home', 'basketball', 'tv', 'movies', 'thread', 'search'
        }.contains(id))
        .toList();
  }

  // ----------------------------------------------------------------- ads

  bool get adsEnabled => _bool('ads', 'enabled', true);

  /// Empty when ads are switched off, so every `isEmpty` check keeps working.
  String get supportUrl =>
      adsEnabled ? _str('ads', 'supportUrl', AppConfig.supportUrl) : '';

  int get adIntervalMinutes =>
      _int('ads', 'intervalMinutes', AppConfig.adIntervalMinutes);

  int get supportSkipAfterSeconds =>
      _int('ads', 'skipAfterSeconds', AppConfig.supportSkipAfterSeconds);

  // "Or watch ad" unlock (Movies + TV channels)

  bool get adUnlockEnabled =>
      _bool('ads', 'unlockEnabled', AppConfig.adUnlockEnabled);

  /// Seconds the ad must run before Skip Ad appears (at least 5).
  int get adUnlockSeconds {
    final v = _int('ads', 'unlockSeconds', AppConfig.adUnlockSeconds);
    return v < 5 ? 5 : v;
  }

  /// Minutes of access after the ad (at least 1).
  int get adUnlockMinutes {
    final v = _int('ads', 'unlockMinutes', AppConfig.adUnlockMinutes);
    return v < 1 ? 1 : v;
  }

  // -------------------------------------------------------------- movies

  String get embedBase =>
      _base(_str('movies', 'embedBase', AppConfig.embedBase));
  String get altEmbedBase =>
      _base(_str('movies', 'altEmbedBase', AppConfig.altEmbedBase));
  String get downloadBase =>
      _base(_str('movies', 'downloadBase', AppConfig.downloadBase));

  /// Rows in movies.json that still carry a full link on one of these hosts
  /// (e.g. `vsembed.ru`) are switched to [embedBase] automatically.
  List<String> get replaceHosts {
    final v = _section('movies')['replaceHosts'];
    if (v is List) {
      return v
          .map((e) => e.toString().trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const ['vsembed.ru', 'vsembed.su'];
  }

  // -------------------------------------------------------------- update

  /// Direct link to the new .apk. Empty = no update published.
  String get updateApkUrl => _str('update', 'apkUrl', AppConfig.updateUrl);
  String get updateVersion => _str('update', 'version', '');
  String get updateNotes => _str('update', 'notes', '');

  // -------------------------------------------------------------- scores

  /// Real live scores on the fixture cards.
  bool get scoresEnabled => _bool('scores', 'enabled', true);

  /// Seconds between score lookups while the Live screen is open (20-300).
  int get scoresPollSeconds =>
      _int('scores', 'pollSeconds', 45).clamp(20, 300);

  /// Scoreboard feed. Must return ESPN-style JSON (`{"events":[...]}`); the
  /// app adds `?dates=YYYYMMDD`.
  String get scoresUrl => _str('scores', 'url',
      'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard');

  // ------------------------------------------------------- player origin

  /// Website address the built-in players and embeds present themselves as.
  /// Change it in app_config.json (`player.origin`) if the domain changes.
  String get playerOrigin {
    final v = _str('player', 'origin', AppConfig.defaultPlayerOrigin).trim();
    if (!v.startsWith('https://') && !v.startsWith('http://')) {
      return AppConfig.defaultPlayerOrigin;
    }
    return v.endsWith('/') ? v : '$v/';
  }

  /// Site address that EMBED pages (iframe / .php player pages) are shown
  /// under. Defaults to [playerOrigin]; set `player.embedOrigin` in
  /// app_config.json when your stream hosts whitelist a different domain than
  /// the one the m3u8 player uses.
  String get embedPageOrigin {
    final v = _str('player', 'embedOrigin', '').trim();
    if (!v.startsWith('https://') && !v.startsWith('http://')) {
      return playerOrigin;
    }
    return v.endsWith('/') ? v : '$v/';
  }

  /// Second site address tried for embed pages (Reload button): your main
  /// website, or `player.altEmbedOrigin` when set.
  String get altEmbedPageOrigin {
    final v = _str('player', 'altEmbedOrigin', '').trim();
    if (v.startsWith('https://') || v.startsWith('http://')) {
      return v.endsWith('/') ? v : '$v/';
    }
    final w = AppConfig.websiteUrl.trim();
    if (w.isEmpty) return playerOrigin;
    return w.endsWith('/') ? w : '$w/';
  }

  // --------------------------------------------------------------- share

  /// Text sent with the APK when someone taps Share App.
  String get shareMessage => _str('share', 'message',
      'Get ${AppConfig.appName} - live football, highlights, TV and movies');

  /// Your download page / website, added after the message. Empty = no link.
  String get shareLink => _str('share', 'link', websiteUrl);

  /// The full text: "message: link" (or just the message when no link).
  String get shareText {
    final m = shareMessage;
    final l = shareLink;
    if (l.isEmpty) return m;
    return m.isEmpty ? l : '$m: $l';
  }

  // ---------------------------------------------------------------- chat

  bool get chatEnabled => _bool('chat', 'enabled', true);

  /// Website address the match chat presents itself as (Origin / Referer),
  /// for a chat database key limited to the website. Change it in
  /// app_config.json (`chat.origin`) if the domain changes. No trailing slash.
  String get chatOrigin {
    final v = _str('chat', 'origin', AppConfig.defaultChatOrigin).trim();
    if (!v.startsWith('https://') && !v.startsWith('http://')) {
      return AppConfig.defaultChatOrigin;
    }
    return v.replaceFirst(RegExp(r'/+$'), '');
  }

  // --------------------------------------------------------- player hints

  bool get playerHintsEnabled => _bool('playerHints', 'enabled', true);

  /// One remotely editable source for every player type. Unknown/missing
  /// values fall back to sensible built-in copy.
  String playerHint(String type) {
    const defaults = {
      'live': 'Not working? Try another channel • Double-tap the player to reload • Tap ⛶ to bypass ads',
      'highlights': 'Double-tap the screen to play.',
      'movie': 'If the first stream doesn’t work, try an alternative stream.',
    };
    final fallback = defaults[type] ?? '';
    final value = _str('playerHints', type, fallback).trim();
    return value.length > 300 ? value.substring(0, 300) : value;
  }

  // --------------------------------------------------------- stream hint

  static const defaultStreamHint =
      'Double tap the screen to play.\n'
      'Not working? Try another stream number.';

  /// The blue instruction board under the stream buttons on match pages.
  /// `streamHint.enabled: false`, or an empty `streamHint.text`, hides it.
  bool get streamHintVisible =>
      _bool('streamHint', 'enabled', true) && streamHintText.isNotEmpty;

  /// Text of the board. Use \n in the JSON for a new line. Missing = the
  /// built-in text; an empty text hides the board.
  String get streamHintText {
    final v = _str('streamHint', 'text', defaultStreamHint).trim();
    return v.length > 300 ? v.substring(0, 300) : v;
  }

  // ---------------------------------------------------------------- site

  /// Your website address (used where the app needs a website link and no
  /// more specific one is set). Change it in app_config.json (`site.url`).
  String get websiteUrl {
    final v = _str('site', 'url', AppConfig.websiteUrl).trim();
    if (!v.startsWith('https://') && !v.startsWith('http://')) {
      return AppConfig.websiteUrl;
    }
    return v;
  }
}
