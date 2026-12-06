import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/channel.dart';
import '../models/fixture.dart';
import '../models/highlight.dart';
import '../models/movie.dart';
import '../models/matchora_event.dart';
import '../models/ticker.dart';
import '../utils/posted_at.dart';
import 'install_id.dart';
import 'nexus_service.dart';
import 'api_endpoints.dart';
import 'tmdb_service.dart';

/// Loads fixtures and highlights. Order of preference:
/// remote feed (when asked) -> last cached remote copy -> bundled asset.
class FeedService {
  /// True when the last remote download failed and saved/bundled content was
  /// used instead. Read right after a load; the screens show it after a pull.
  bool lastRemoteFailed = false;

  /// Per-feed result of the last remote download (true = failed and a saved
  /// or bundled copy was used). Lets one screen know whether ITS feed was
  /// fresh, even while other screens load their own feeds at the same time.
  final Map<String, bool> _failed = {};
  bool remoteFailedFor(String name) => _failed[name] ?? false;

  Future<List<Fixture>>? _early;
  DateTime _earlyAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Starts the fixtures download at app start (from main), so it runs while
  /// the rest of the app is starting. The Live screen picks it up.
  void prefetchFixtures() {
    if (AppConfig.fixturesUrl.isEmpty) return;
    _early = loadFixtures(remote: true, prefetch: true);
    _earlyAt = DateTime.now();
  }

  Future<List<Fixture>> loadFixtures({
    bool remote = false,
    bool prefetch = false,
  }) async {
    // Use the download started at app start, if it is still recent.
    final early = _early;
    if (remote && !prefetch && early != null) {
      _early = null;
      if (DateTime.now().difference(_earlyAt) < const Duration(seconds: 20)) {
        return early;
      }
    }

    final raw = await _list(
      name: 'fixtures',
      asset: 'assets/data/fixtures.json',
      cacheKey: 'cache_fixtures',
      remoteUrl: ApiEndpoints.instance.fixturesUrl,
      remote: remote,
    );
    return raw.map(Fixture.tryParse).whereType<Fixture>().toList();
  }

  Future<List<Highlight>> loadHighlights({bool remote = false}) async {
    final raw = await _list(
      name: 'highlights',
      asset: 'assets/data/highlights.json',
      cacheKey: 'cache_highlights',
      remoteUrl: ApiEndpoints.instance.highlightsUrl,
      remote: remote,
    );

    final list = raw.map(Highlight.tryParse).whereType<Highlight>().toList();

    // Newest first (date and time), stable for items posted the same day.
    return newestFirst(list, (h) => h.date);
  }

  /// Ticker text: remote (when asked) -> last cached copy -> bundled asset.
  /// Never throws; a broken file just hides the ticker.
  Future<TickerData> loadTicker({bool remote = false}) async {
    const cacheKey = 'cache_ticker';

    try {
      final prefs = await SharedPreferences.getInstance();

      if (AppConfig.tickerUrl.isEmpty) {
        await prefs.remove(cacheKey);
      } else {
        if (remote) {
          try {
            final res = await _download('ticker', AppConfig.tickerUrl);

            if (res != null && res.statusCode == 200) {
              final body = utf8.decode(res.bodyBytes);
              final data = TickerData.parse(jsonDecode(body));

              // An explicit "enabled": false is valid; only unusable
              // content (no items and not disabled) is ignored.
              if (data.visible || !data.enabled) {
                await prefs.setString(cacheKey, body);
                return data;
              }
            }
          } catch (_) {}
        }

        final cached = prefs.getString(cacheKey);

        if (cached != null) {
          final data = TickerData.parse(jsonDecode(cached));

          if (data.visible || !data.enabled) {
            return data;
          }
        }
      }
    } catch (_) {}

    try {
      return TickerData.parse(
        jsonDecode(
          await rootBundle.loadString('assets/data/ticker.json'),
        ),
      );
    } catch (_) {
      return TickerData.empty;
    }
  }

  final _nexus = NexusService();

  static const _embedMeCacheKey = 'cache_embedme_games';
  static const _embedMeCacheAtKey = 'cache_embedme_games_at';

  /// Adds only EmbedMe streams for games that match fixtures published by
  /// Deeprowss. The API may return many unrelated sports/events; those are
  /// deliberately excluded.
  Future<List<Channel>> _loadEmbedMeChannels({
    required List<Fixture> fixtures,
    bool remote = false,
    bool force = false,
  }) async {
    if (fixtures.isEmpty || !ApiEndpoints.instance.embedMeEnabled) return const [];
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt(_embedMeCacheAtKey) ?? 0;
    final cacheFresh = DateTime.now().millisecondsSinceEpoch - cachedAt <
        const Duration(minutes: 2).inMilliseconds;

    if (remote && (force || !cacheFresh)) {
      try {
        final response = await _getFresh(
          ApiEndpoints.instance.embedMeGamesUrl,
          timeout: const Duration(seconds: 20),
        );
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (_embedMeItems(decoded) != null) {
            await prefs.setString(_embedMeCacheKey, jsonEncode(decoded));
            await prefs.setInt(
              _embedMeCacheAtKey,
              DateTime.now().millisecondsSinceEpoch,
            );
            return _parseEmbedMeChannels(decoded, fixtures);
          }
        }
      } catch (_) {
        // Use the last successful API response below.
      }
    }

    try {
      final cached = prefs.getString(_embedMeCacheKey);
      if (cached != null) {
        return _parseEmbedMeChannels(jsonDecode(cached), fixtures);
      }
    } catch (_) {}
    return const [];
  }

  List<dynamic>? _embedMeItems(dynamic payload) {
    if (payload is List) return payload;
    if (payload is Map && payload['data'] is List) {
      return payload['data'] as List;
    }
    if (payload is Map && payload['games'] is List) {
      return payload['games'] as List;
    }
    return null;
  }

  String _normaliseTeam(String value) {
    var name = value.toLowerCase().trim();
    const accents = {
      'á':'a','à':'a','â':'a','ä':'a','ã':'a',
      'é':'e','è':'e','ê':'e','ë':'e',
      'í':'i','ì':'i','î':'i','ï':'i',
      'ó':'o','ò':'o','ô':'o','ö':'o','õ':'o',
      'ú':'u','ù':'u','û':'u','ü':'u',
      'ñ':'n','ç':'c','ý':'y','ÿ':'y',
    };
    accents.forEach((from, to) => name = name.replaceAll(from, to));
    name = name.replaceAll(
      RegExp(r'\b(?:football club|soccer club|fc|cf|afc|sc|ac|as|rcd|cd)\b'),
      ' ',
    );
    name = name.replaceAll(RegExp(r'[^a-z0-9]'), '');
    const aliases = {
      'parissaintgermain':'psg',
      'manchesterunited':'manutd',
      'manutd':'manutd',
      'manchesterutd':'manutd',
      'manchestercity':'mancity',
      'bayernmunich':'bayern',
      'bayernmunchen':'bayern',
      'westhamunited':'westham',
      'tottenhamhotspur':'tottenham',
      'deportivoalaves':'alaves',
      'paderborn07':'paderborn',
      'wolves':'wolverhampton',
      'wolverhamptonwanderers':'wolverhampton',
      'internazionale':'inter',
      'intermilan':'inter',
      'atleticomadrid':'atleticomadrid',
      'athleticclub':'athleticbilbao',
      'athleticbilbao':'athleticbilbao',
    };
    return aliases[name] ?? name;
  }

  bool _sameTeam(String a, String b) {
    final left = _normaliseTeam(a), right = _normaliseTeam(b);
    return left.isNotEmpty && left == right;
  }

  bool _matchesPostedFixture(Map game, List<Fixture> fixtures) {
    final home = game['home'] is Map
        ? (game['home']['name'] ?? '').toString()
        : '';
    final away = game['away'] is Map
        ? (game['away']['name'] ?? '').toString()
        : '';
    if (home.isEmpty || away.isEmpty) return false;

    DateTime? start;
    final rawStart = (game['start_at'] ?? '').toString();
    if (rawStart.isNotEmpty) start = DateTime.tryParse(rawStart)?.toUtc();

    return fixtures.any((fixture) {
      final sameTeams =
          (_sameTeam(fixture.home, home) && _sameTeam(fixture.away, away)) ||
          (_sameTeam(fixture.home, away) && _sameTeam(fixture.away, home));
      if (!sameTeams) return false;
      if (start == null) return true;
      final difference = start!.difference(fixture.kickoff.toUtc()).abs();
      // Allow timezone/feed scheduling differences, but not another meeting
      // between the same clubs on a different date.
      return difference <= const Duration(hours: 18);
    });
  }

  List<Channel> _parseEmbedMeChannels(dynamic payload, List<Fixture> fixtures) {
    final games = _embedMeItems(payload);
    if (games == null) return const [];
    final result = <Channel>[];
    final seenUrls = <String>{};

    for (final raw in games) {
      if (raw is! Map || !_matchesPostedFixture(raw, fixtures)) continue;

      final home = raw['home'] is Map ? raw['home'] as Map : const {};
      final away = raw['away'] is Map ? raw['away'] as Map : const {};
      final homeName = (home['name'] ?? '').toString().trim();
      final awayName = (away['name'] ?? '').toString().trim();
      final gameId = (raw['id'] ?? raw['external_id'] ?? '').toString().trim();
      final embed = raw['embed'] is Map ? raw['embed'] as Map : const {};
      if (embed['available'] == false) continue;

      final streams = <Map>[];
      if (raw['streams'] is List) {
        for (final item in raw['streams'] as List) {
          if (item is Map) streams.add(item);
        }
      }
      final hasStreamUrl = streams.any((stream) =>
          (stream['player_url'] ?? stream['url'] ?? '').toString().trim().isNotEmpty);
      if (!hasStreamUrl && (embed['url'] ?? '').toString().trim().isNotEmpty) {
        streams
          ..clear()
          ..add({'url': embed['url'], 'label': 'Stream'});
      }

      final fixture = fixtures.firstWhere(
        (f) =>
            (_sameTeam(f.home, homeName) && _sameTeam(f.away, awayName)) ||
            (_sameTeam(f.home, awayName) && _sameTeam(f.away, homeName)),
      );
      final logo = (home['logo'] ?? '').toString().trim().isNotEmpty
          ? home['logo'].toString().trim()
          : ((away['logo'] ?? '').toString().trim().isNotEmpty
              ? away['logo'].toString().trim()
              : null);

      var streamIndex = 0;
      for (final stream in streams) {
        final url = (stream['player_url'] ?? stream['url'] ?? '').toString().trim();
        if (url.isEmpty || !seenUrls.add(url)) continue;
        streamIndex++;
        final label = (stream['label'] ?? stream['language'] ?? '').toString().trim();
        final title = label.isEmpty
            ? fixture.title
            : '${fixture.title} · $label';
        final quality = (stream['quality'] ?? '').toString().trim();
        result.add(Channel(
          id: 'embedme:${gameId.isEmpty ? fixture.id : gameId}:$streamIndex',
          name: title,
          url: url,
          category: ChannelCategory.sports,
          logo: logo,
          quality: quality.isEmpty ? null : quality,
          referer: ApiEndpoints.instance.embedMeReferer,
        ));
      }
    }
    return result;
  }

  String get _matchoraUrl => ApiEndpoints.instance.matchoraChannelsUrl;
  String get _matchoraScheduleUrl => ApiEndpoints.instance.matchoraScheduleUrl;
  static const _matchoraScheduleCacheKey = 'cache_matchora_schedule';
  static const _matchoraScheduleCacheAtKey = 'cache_matchora_schedule_at';

  /// Loads event-specific Matchora channels. Cached briefly because live
  /// channel availability and playing status change during matches.
  Future<List<MatchoraEvent>> loadMatchoraSchedule({bool remote = false}) async {
    if (!ApiEndpoints.instance.matchoraScheduleEnabled) return const [];
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt(_matchoraScheduleCacheAtKey) ?? 0;
    final fresh = DateTime.now().millisecondsSinceEpoch - cachedAt <
        const Duration(minutes: 2).inMilliseconds;
    if (remote && !fresh) {
      try {
        final response = await _getFresh(_matchoraScheduleUrl,
            timeout: const Duration(seconds: 20));
        if (response.statusCode == 200) {
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          final events = _parseMatchoraSchedule(decoded);
          if (events.isNotEmpty) {
            await prefs.setString(_matchoraScheduleCacheKey, jsonEncode(decoded));
            await prefs.setInt(_matchoraScheduleCacheAtKey,
                DateTime.now().millisecondsSinceEpoch);
            return events;
          }
        }
      } catch (_) {
        // Use the last successful schedule below.
      }
    }
    try {
      final cached = prefs.getString(_matchoraScheduleCacheKey);
      if (cached != null) return _parseMatchoraSchedule(jsonDecode(cached));
    } catch (_) {}
    return const [];
  }

  List<MatchoraEvent> _parseMatchoraSchedule(dynamic payload) {
    if (payload is! Map || payload['events'] is! List) return const [];
    return (payload['events'] as List)
        .whereType<Map>()
        .map(MatchoraEvent.fromJson)
        .where((event) => event.home.isNotEmpty &&
            event.channels.isNotEmpty)
        .toList();
  }
  static const _sportsguruScheduleCacheKey = 'cache_sportsguru_schedule';
  static const _sportsguruScheduleCacheAtKey = 'cache_sportsguru_schedule_at';

  /// Only extracts Sportsguru sources for fixtures already posted by Deeprowss.
  Future<List<MatchoraEvent>> loadSportsguruSchedule({
    required List<Fixture> fixtures,
    bool remote = false,
  }) async {
    if (fixtures.isEmpty || !ApiEndpoints.instance.sportsguruEnabled) {
      return const [];
    }
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt(_sportsguruScheduleCacheAtKey) ?? 0;
    final fresh = DateTime.now().millisecondsSinceEpoch - cachedAt <
        const Duration(minutes: 2).inMilliseconds;
    if (remote && !fresh) {
      try {
        final response = await _getFresh(
          ApiEndpoints.instance.sportsguruScheduleUrl,
          timeout: const Duration(seconds: 20),
        );
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final body = utf8.decode(response.bodyBytes);
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['events'] is List) {
            await prefs.setString(_sportsguruScheduleCacheKey, body);
            await prefs.setInt(_sportsguruScheduleCacheAtKey,
                DateTime.now().millisecondsSinceEpoch);
            return _parseSportsguruSchedule(decoded, fixtures);
          }
        }
      } catch (_) {
        // Fall back to the last successful schedule.
      }
    }
    try {
      final cached = prefs.getString(_sportsguruScheduleCacheKey);
      if (cached != null) {
        return _parseSportsguruSchedule(jsonDecode(cached), fixtures);
      }
    } catch (_) {}
    return const [];
  }

  List<MatchoraEvent> _parseSportsguruSchedule(
    dynamic payload,
    List<Fixture> fixtures,
  ) {
    if (payload is! Map || payload['events'] is! List) return const [];
    final result = <MatchoraEvent>[];
    final seenUrls = <String>{};
    for (final raw in payload['events'] as List) {
      if (raw is! Map) continue;
      final home = (raw['home'] ?? '').toString().trim();
      final away = (raw['away'] ?? '').toString().trim();
      if (home.isEmpty || away.isEmpty) continue;
      final startsAt = DateTime.tryParse((raw['startsAt'] ?? '').toString());
      if (startsAt == null) continue;
      final kickoff = startsAt.toUtc();
      final matchesPostedFixture = fixtures.any((fixture) {
        final sameTeams =
            (_sameTeam(fixture.home, home) && _sameTeam(fixture.away, away)) ||
            (_sameTeam(fixture.home, away) && _sameTeam(fixture.away, home));
        return sameTeams &&
            kickoff.difference(fixture.kickoff.toUtc()).abs() <=
                const Duration(hours: 24);
      });
      if (!matchesPostedFixture) continue;
      final sources = raw['sources'] is List
          ? (raw['sources'] as List).whereType<Map>().toList()
          : <Map>[];
      sources.sort((a, b) =>
          (b['isPrimary'] == true ? 1 : 0).compareTo(a['isPrimary'] == true ? 1 : 0));
      final channels = <MatchoraChannel>[];
      for (final source in sources) {
        final url = (source['url'] ?? '').toString().trim();
        if (url.isEmpty || !seenUrls.add(url)) continue;
        final label = (source['name'] ?? 'Stream').toString().trim();
        channels.add(MatchoraChannel(
          name: label.isEmpty ? 'Sportsguru' : 'Sportsguru · $label',
          url: url,
          referer: ApiEndpoints.instance.sportsguruReferer,
        ));
      }
      if (channels.isEmpty) continue;
      result.add(MatchoraEvent(
        id: 'sportsguru:' + (raw['id'] ?? '').toString(),
        home: home,
        away: away,
        league: (raw['league'] ?? '').toString(),
        status: (raw['status'] ?? '').toString(),
        minute: '',
        score: '',
        kickoff: kickoff.millisecondsSinceEpoch ~/ 1000,
        channels: channels,
      ));
    }
    return result;
  }

  static const _matchoraCacheKey = 'cache_matchora_channels';
  static const _matchoraCacheAtKey = 'cache_matchora_channels_at';

  /// Matchora groups may contain several playable feeds. Flatten every feed.
  Future<List<Channel>> _loadMatchoraChannels({bool remote = false, bool force = false}) async {
    if (!ApiEndpoints.instance.matchoraChannelsEnabled) return const [];
    final prefs = await SharedPreferences.getInstance();
    final configured = ApiEndpoints.instance.providersFor('matchoraChannels');
    final sources = configured.isNotEmpty
        ? configured
        : <ApiProviderConfig>[
            ApiProviderConfig(
              id: 'matchora_channels',
              name: 'Matchora',
              category: 'tv',
              adapter: 'matchoraChannels',
              responseFormat: 'matchora-channels-v1',
              url: _matchoraUrl,
              enabled: true,
              priority: 10,
              refreshMinutes: 360,
            ),
          ];
    final result = <Channel>[];
    for (final source in sources) {
      final cacheKey = '$_matchoraCacheKey:${source.id}';
      final cacheAtKey = '$_matchoraCacheAtKey:${source.id}';
      final cachedAt = prefs.getInt(cacheAtKey) ?? 0;
      final refreshMinutes = source.refreshMinutes.clamp(2, 1440);
      final fresh = DateTime.now().millisecondsSinceEpoch - cachedAt <
          Duration(minutes: refreshMinutes).inMilliseconds;
      var loaded = false;
      if (remote && (force || !fresh)) {
        try {
          final response = await _getFresh(source.url,
              timeout: const Duration(seconds: 20));
          if (response.statusCode == 200) {
            final body = utf8.decode(response.bodyBytes);
            final decoded = jsonDecode(body);
            final channels = _parseMatchoraChannels(decoded);
            if (channels.isNotEmpty) {
              await prefs.setString(cacheKey, body);
              await prefs.setInt(cacheAtKey,
                  DateTime.now().millisecondsSinceEpoch);
              result.addAll(channels);
              loaded = true;
            }
          }
        } catch (_) {
          // Continue with this provider's last successful cached response.
        }
      }
      if (!loaded) {
        try {
          final cached = prefs.getString(cacheKey) ??
              (source.id == 'matchora_channels'
                  ? prefs.getString(_matchoraCacheKey)
                  : null);
          if (cached != null) result.addAll(_parseMatchoraChannels(jsonDecode(cached)));
        } catch (_) {}
      }
    }
    final unique = <String, Channel>{};
    for (final channel in result) {
      unique.putIfAbsent(channel.url.trim(), () => channel);
    }
    return unique.values.toList();
  }

  List<Channel> _parseMatchoraChannels(dynamic payload) {
    // Matchora's response has appeared in grouped and flat forms. Accept both
    // so an API response-format variation cannot make the entire catalogue
    // disappear from the Android app.
    dynamic root = payload;
    if (root is Map && root['data'] is Map) root = root['data'];
    final rawGroups = root is List
        ? root
        : root is Map && root['channels'] is List
            ? root['channels'] as List
            : root is Map && root['data'] is List
                ? root['data'] as List
                : const [];

    final result = <Channel>[];

    void addFeed(Map item, {String groupName = '', List<String> countries = const [], String groupQuality = ''}) {
      final url = (item['embed_url'] ??
              item['url'] ??
              item['stream_url'] ??
              item['player_url'] ??
              item['iframe_url'] ??
              '')
          .toString()
          .trim();
      final label = (item['label'] ?? item['name'] ?? groupName).toString().trim();
      if (url.isEmpty || label.isEmpty) return;

      final country = (item['country'] ??
              (countries.isNotEmpty ? countries.first : ''))
          .toString()
          .trim();
      final quality = (item['quality'] ?? groupQuality).toString().trim();
      final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
      final id = segments.isEmpty ? url : segments.last;
      result.add(Channel(
        id: 'matchora:$id',
        name: label,
        url: url,
        category: ChannelCategory.sports,
        country: country.isEmpty ? null : country,
        quality: quality.isEmpty ? null : quality,
        referer: ApiEndpoints.instance.matchoraReferer,
      ));
    }

    for (final rawGroup in rawGroups) {
      if (rawGroup is! Map) continue;
      final groupName = (rawGroup['name'] ??
              rawGroup['title'] ??
              rawGroup['channel'] ??
              '')
          .toString()
          .trim();
      final countries = rawGroup['countries'] is List
          ? (rawGroup['countries'] as List).map((e) => e.toString()).toList()
          : const <String>[];
      final groupQuality = (rawGroup['quality'] ?? '').toString().trim();

      final feeds = rawGroup['feeds'] is List
          ? rawGroup['feeds'] as List
          : rawGroup['streams'] is List
              ? rawGroup['streams'] as List
              : rawGroup['sources'] is List
                  ? rawGroup['sources'] as List
                  : rawGroup['channels'] is List
                      ? rawGroup['channels'] as List
                      : null;

      if (feeds != null) {
        for (final item in feeds) {
          if (item is Map) {
            addFeed(
              item,
              groupName: groupName,
              countries: countries,
              groupQuality: groupQuality,
            );
          }
        }
      } else {
        // Flat channel records use their own name and stream URL.
        addFeed(
          rawGroup,
          groupName: groupName,
          countries: countries,
          groupQuality: groupQuality,
        );
      }
    }

    final unique = <String, Channel>{};
    for (final channel in result) {
      unique.putIfAbsent(channel.url.trim(), () => channel);
    }
    return unique.values.toList();
  }

  /// Your own channels first, followed by IPTV Nexus and Matchora feeds.
  Future<List<Channel>> loadChannels(
      {bool remote = false, bool force = false}) async {
    final raw = await _list(
      name: 'tv',
      asset: 'assets/data/tv.json',
      cacheKey: 'cache_tv',
      remoteUrl: ApiEndpoints.instance.tvUrl,
      remote: remote,
    );

    final own = raw.map(Channel.tryParse).whereType<Channel>().toList();

    // Each source loads independently and in parallel: a slow or failing one
    // (e.g. the large Nexus download) can no longer hide the others.
    Future<List<Channel>> safe(Future<List<Channel>> Function() job) async {
      try {
        return await job();
      } catch (_) {
        return const <Channel>[];
      }
    }

    final nexusF = safe(() async {
      if (!NexusService.enabled) return const <Channel>[];
      final list = await _nexus.load(remote: remote, force: force);
      if (remote && _nexus.lastFailed) lastRemoteFailed = true;
      return list;
    });
    final matchoraF =
        safe(() => _loadMatchoraChannels(remote: remote, force: force));
    final embedMeF = safe(() async {
      final fixtures = await loadFixtures(remote: remote);
      return _loadEmbedMeChannels(
        fixtures: fixtures,
        remote: remote,
        force: force,
      );
    });

    final nexus = await nexusF;
    final matchora = await matchoraF;
    final embedMe = await embedMeF;
    final existing = mergeChannels(own, nexus);
    return mergeChannels(mergeChannels(existing, matchora), embedMe);
  }

  Future<List<Movie>> loadMovies({bool remote = false}) async {
    final raw = await _list(
      name: 'movies',
      asset: 'assets/data/movies.json',
      cacheKey: 'cache_movies',
      remoteUrl: ApiEndpoints.instance.moviesUrl,
      remote: remote,
    );

    final parsed = raw.map(Movie.tryParse).whereType<Movie>().toList();

    // Rows that only hold a TMDB id get their name, poster, rating and genres
    // from TMDB (saved copy when offline / not refreshing).
    final fetch = remote && TmdbService.enabled;
    final filled = <Movie>[];
    for (var i = 0; i < parsed.length; i += 8) {
      final chunk = parsed.skip(i).take(8);
      filled.addAll((await Future.wait(chunk.map((m) async {
        if (!m.needsDetails) return m;
        final d = await tmdb.details(m.tmdbId!,
            tv: m.isSeries, fetch: fetch);
        return d == null ? null : m.fillFrom(d);
      })))
          .whereType<Movie>());
    }

    // Rows with no poster: look it up on TMDB (saved copy when offline).
    if (TmdbService.enabled) {
      for (var i = 0; i < filled.length; i += 8) {
        final end = i + 8 > filled.length ? filled.length : i + 8;
        final part = await Future.wait(filled.sublist(i, end).map((m) async {
          if (m.hasImage) return m;
          final p = await tmdb.posterFor(m, fetch: fetch);
          return p.isEmpty ? m : m.withImage(p);
        }));
        filled.replaceRange(i, end, part);
      }
    }

    final seen = <String>{};
    final list = filled.where((m) => seen.add(m.url)).toList();

    // Newest first (date and time), stable for items posted the same day.
    final sorted = newestFirst(list, (m) => m.date);

    // TMDB trending titles go after your own list.
    if (AppConfig.tmdbTrending && TmdbService.enabled) {
      final ids = {for (final m in sorted) if (m.tmdbId != null) m.tmdbId};
      for (final m in await tmdb.trending(fetch: remote)) {
        if (seen.add(m.url) && !ids.contains(m.tmdbId)) sorted.add(m);
      }
    }
    return sorted;
  }

  Future<List<dynamic>> _list({
    required String name,
    required String asset,
    required String cacheKey,
    required String remoteUrl,
    required bool remote,
  }) async {
    if (remote && remoteUrl.isNotEmpty) {
      lastRemoteFailed = true; // until a download succeeds below
      _failed[name] = true;
      try {
        final res = await _download(name, remoteUrl);

        if (res != null && res.statusCode == 200) {
          final data = _decode(utf8.decode(res.bodyBytes));

          if (data.isNotEmpty) {
            final prefs = await SharedPreferences.getInstance();

            await prefs.setString(
              cacheKey,
              jsonEncode(data),
            );

            lastRemoteFailed = false;
            _failed[name] = false;
            return data;
          }
        }
      } catch (_) {
        // fall through to cache / bundled copy
      }
    } else if (remote) {
      lastRemoteFailed = false; // bundled-only mode: nothing to download
      _failed[name] = false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();

      if (remoteUrl.isEmpty) {
        // Bundled-only mode: drop any copy cached from an older remote feed,
        // otherwise it would keep hiding the data shipped in the app.
        await prefs.remove(cacheKey);
      } else {
        final cached = prefs.getString(cacheKey);

        if (cached != null) {
          final data = _decode(cached);

          if (data.isNotEmpty) {
            return data;
          }
        }
      }
    } catch (_) {}

    return _decode(
      await rootBundle.loadString(asset),
    );
  }

  /// Downloads one feed: through your Cloudflare Worker when
  /// [AppConfig.feedBase] is set (so the request is counted), otherwise - or if
  /// the Worker is unreachable - straight from [fallbackUrl] (GitHub).
  Future<http.Response?> _download(String name, String fallbackUrl) async {
    final base = AppConfig.feedBase.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isNotEmpty) {
      try {
        final res = await _getFresh(
          '$base/feed/$name.json',
          timeout: const Duration(seconds: 4),
          headers: {
            'X-Install-Id': await InstallId.get(),
            'X-App-Version': AppConfig.appVersion,
            'X-Platform': 'android',
          },
        );
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) return res;
      } catch (_) {
        // Worker down / blocked: use the direct link below.
      }
    }
    if (fallbackUrl.isEmpty) return null;
    try {
      return await _getFresh(fallbackUrl);
    } catch (_) {
      return null;
    }
  }

  /// Fetches a remote feed while preventing normal HTTP/proxy caching.
  ///
  /// The timestamp is added to the URL so GitHub Raw/CDN/proxy layers
  /// treat each refresh as a new request.
  Future<http.Response> _getFresh(
    String url, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 7),
  }) {
    final original = Uri.parse(url);

    final uri = original.replace(
      queryParameters: {
        ...original.queryParameters,
        '_refresh': DateTime.now().millisecondsSinceEpoch.toString(),
      },
    );

    return http
        .get(
          uri,
          headers: {
            'Cache-Control': 'no-cache, no-store, max-age=0',
            'Pragma': 'no-cache',
            ...headers,
          },
        )
        .timeout(timeout);
  }

  List<dynamic> _decode(String body) {
    final d = jsonDecode(body);

    if (d is List) return d;

    if (d is Map) {
      for (final k in const [
        'fixtures',
        'matches',
        'highlights',
        'movies',
        'channels',
        'items',
      ]) {
        if (d[k] is List) {
          return d[k] as List;
        }
      }
    }

    return const [];
  }
}

final feed = FeedService();
