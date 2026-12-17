import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/channel.dart';
import '../models/basketball_game.dart';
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
        // EmbedMe may validate its documented query parameters strictly.
        // Unlike GitHub Raw feeds, do not append the generic _refresh parameter.
        final response = await http
            .get(Uri.parse(ApiEndpoints.instance.embedMeGamesUrl), headers: const {
              'Cache-Control': 'no-cache, no-store, max-age=0',
              'Pragma': 'no-cache',
              'Accept': 'application/json',
            })
            .timeout(const Duration(seconds: 20));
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

  List<dynamic>? _embedMeItems(dynamic payload, [int depth = 0]) {
    if (payload is List) return payload;
    if (payload is! Map || depth > 3) return null;
    for (final key in const [
      'games', 'data', 'events', 'matches', 'results', 'items',
    ]) {
      final value = payload[key];
      if (value is List) return value;
      if (value is Map) {
        final nested = _embedMeItems(value, depth + 1);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  String _embedMeTeamName(dynamic value) {
    if (value is String || value is num) return value.toString().trim();
    if (value is Map) {
      for (final key in const [
        'name', 'display_name', 'displayName', 'full_name', 'fullName',
        'short_name', 'shortName', 'title', 'team',
      ]) {
        final candidate = value[key];
        if (candidate is String && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
      }
    }
    return '';
  }

  String _embedMeGameTeam(Map game, bool home) {
    final keys = home
        ? const ['home', 'home_team', 'homeTeam', 'team_home', 'localteam']
        : const ['away', 'away_team', 'awayTeam', 'team_away', 'visitorteam'];
    for (final key in keys) {
      final name = _embedMeTeamName(game[key]);
      if (name.isNotEmpty) return name;
    }
    return '';
  }

  DateTime? _embedMeStart(Map game) {
    dynamic value;
    for (final key in const [
      'start_at', 'starts_at', 'startAt', 'startsAt', 'kickoff',
      'kick_off', 'start_time', 'startTime', 'scheduled_at', 'date',
    ]) {
      if (game[key] != null && game[key].toString().trim().isNotEmpty) {
        value = game[key];
        break;
      }
    }
    if (value is Map) {
      value = value['date'] ?? value['datetime'] ?? value['time'] ?? value['timestamp'];
    }
    if (value is num) {
      final millis = value > 100000000000 ? value.toInt() : (value * 1000).round();
      return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    }
    if (value == null) return null;
    return DateTime.tryParse(value.toString())?.toUtc();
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

  Fixture? _matchingEmbedMeFixture(Map game, List<Fixture> fixtures) {
    final home = _embedMeGameTeam(game, true);
    final away = _embedMeGameTeam(game, false);
    if (home.isEmpty || away.isEmpty) return null;
    final start = _embedMeStart(game);
    final candidates = fixtures.where((fixture) {
      final sameTeams =
          (_sameTeam(fixture.home, home) && _sameTeam(fixture.away, away)) ||
          (_sameTeam(fixture.home, away) && _sameTeam(fixture.away, home));
      if (!sameTeams) return false;
      if (start == null) return true;
      return start.difference(fixture.kickoff.toUtc()).abs() <=
          const Duration(hours: 18);
    }).toList();
    // If the API omits kickoff, only accept an unambiguous team pairing.
    return candidates.length == 1 ? candidates.single : null;
  }

  String _embedMeStreamUrl(Map stream) {
    for (final key in const [
      'player_url', 'playerUrl', 'embed_url', 'embedUrl', 'iframe_url',
      'iframeUrl', 'protected_url', 'protectedUrl', 'gateway_url',
      'gatewayUrl', 'url', 'src', 'href',
    ]) {
      final value = stream[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }

  List<Channel> _parseEmbedMeChannels(dynamic payload, List<Fixture> fixtures) {
    final games = _embedMeItems(payload);
    if (games == null) return const [];
    final result = <Channel>[];
    final seenUrls = <String>{};

    for (final raw in games) {
      if (raw is! Map) continue;
      final fixture = _matchingEmbedMeFixture(raw, fixtures);
      if (fixture == null) continue;

      final homeRaw = raw['home'] ?? raw['home_team'] ?? raw['homeTeam'];
      final awayRaw = raw['away'] ?? raw['away_team'] ?? raw['awayTeam'];
      final home = homeRaw is Map ? homeRaw : const {};
      final away = awayRaw is Map ? awayRaw : const {};
      final gameId = (raw['id'] ?? raw['external_id'] ?? raw['game_id'] ?? '')
          .toString().trim();
      final embed = raw['embed'] is Map ? raw['embed'] as Map : const {};
      if (embed['available'] == false || raw['available'] == false) continue;

      final streams = <Map>[];
      for (final key in const ['streams', 'sources', 'channels']) {
        final value = raw[key];
        if (value is List) {
          for (final item in value) {
            if (item is Map) {
              streams.add(item);
            } else if (item is String && item.trim().isNotEmpty) {
              streams.add({'url': item.trim()});
            }
          }
        }
      }
      if (streams.isEmpty && embed.isNotEmpty) streams.add(embed);
      if (streams.isEmpty) {
        for (final key in const [
          'embed_url', 'embedUrl', 'player_url', 'playerUrl', 'stream_url',
          'streamUrl', 'url',
        ]) {
          final value = raw[key];
          if (value is String && value.trim().isNotEmpty) {
            streams.add({'url': value.trim(), 'label': 'Stream'});
            break;
          }
        }
      }

      final homeLogo = (home['logo'] ?? home['logo_url'] ?? home['image'] ?? '')
          .toString().trim();
      final awayLogo = (away['logo'] ?? away['logo_url'] ?? away['image'] ?? '')
          .toString().trim();
      final logo = homeLogo.isNotEmpty
          ? homeLogo
          : (awayLogo.isNotEmpty ? awayLogo : null);

      var streamIndex = 0;
      for (final stream in streams) {
        final url = _embedMeStreamUrl(stream);
        if (url.isEmpty || !seenUrls.add(url)) continue;
        streamIndex++;
        final label = (stream['label'] ?? stream['name'] ??
                stream['language'] ?? stream['quality'] ?? '')
            .toString().trim();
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

  static const _basketballCacheKey = 'cache_matchora_basketball_schedule';
  static const _basketballCacheAtKey = 'cache_matchora_basketball_schedule_at';

  /// Mirrors the Basketball page on deeprowss.pages.dev: read the shared
  /// Matchora schedule provider and keep only events whose sport is Basketball.
  Future<List<BasketballGame>> loadBasketballGames({bool remote = false}) async {
    if (!ApiEndpoints.instance.matchoraScheduleEnabled) return const [];
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt(_basketballCacheAtKey) ?? 0;
    final fresh = DateTime.now().millisecondsSinceEpoch - cachedAt <
        const Duration(seconds: 45).inMilliseconds;
    if (remote && !fresh) {
      try {
        final response = await _getFresh(
          _matchoraScheduleUrl,
          timeout: const Duration(seconds: 20),
        );
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final body = utf8.decode(response.bodyBytes);
          final decoded = jsonDecode(body);
          final games = _parseBasketballSchedule(decoded);
          await prefs.setString(_basketballCacheKey, body);
          await prefs.setInt(
            _basketballCacheAtKey,
            DateTime.now().millisecondsSinceEpoch,
          );
          return games;
        }
      } catch (_) {
        // Keep the last successful schedule available while offline.
      }
    }
    try {
      final cached = prefs.getString(_basketballCacheKey);
      if (cached != null) return _parseBasketballSchedule(jsonDecode(cached));
    } catch (_) {}
    return const [];
  }

  List<BasketballGame> _parseBasketballSchedule(dynamic payload) {
    final rows = payload is List
        ? payload
        : payload is Map && payload['events'] is List
            ? payload['events'] as List
            : payload is Map && payload['matches'] is List
                ? payload['matches'] as List
                : const [];
    return rows
        .whereType<Map>()
        .where((raw) =>
            (raw['sport'] ?? '').toString().toLowerCase().contains('basketball') &&
            (raw['home'] ?? '').toString().trim().isNotEmpty &&
            (raw['away'] ?? '').toString().trim().isNotEmpty)
        .map(BasketballGame.fromJson)
        .where((game) => game.kickoff > 0)
        .toList()
      ..sort((a, b) => a.kickoff.compareTo(b.kickoff));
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

  static const _abisnewsScheduleCacheKey = 'cache_abisnews_schedule';
  static const _abisnewsScheduleCacheAtKey = 'cache_abisnews_schedule_at';

  /// Adds Abisnews streams only to matching Deeprowss fixtures. The API
  /// publishes event-specific links plus a channel catalogue for readable names.
  Future<List<MatchoraEvent>> loadAbisnewsSchedule({
    required List<Fixture> fixtures,
    bool remote = false,
  }) async {
    if (fixtures.isEmpty || !ApiEndpoints.instance.abisnewsEnabled) {
      return const [];
    }
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt(_abisnewsScheduleCacheAtKey) ?? 0;
    final fresh = DateTime.now().millisecondsSinceEpoch - cachedAt <
        const Duration(minutes: 2).inMilliseconds;
    if (remote && !fresh) {
      try {
        final response = await _getFresh(
          ApiEndpoints.instance.abisnewsScheduleUrl,
          timeout: const Duration(seconds: 20),
        );
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final body = utf8.decode(response.bodyBytes);
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['events'] is List) {
            await prefs.setString(_abisnewsScheduleCacheKey, body);
            await prefs.setInt(_abisnewsScheduleCacheAtKey,
                DateTime.now().millisecondsSinceEpoch);
            return _parseAbisnewsSchedule(decoded, fixtures);
          }
        }
      } catch (_) {
        // Keep using the last successful API response when offline.
      }
    }
    try {
      final cached = prefs.getString(_abisnewsScheduleCacheKey);
      if (cached != null) {
        return _parseAbisnewsSchedule(jsonDecode(cached), fixtures);
      }
    } catch (_) {}
    return const [];
  }

  List<MatchoraEvent> _parseAbisnewsSchedule(
    dynamic payload,
    List<Fixture> fixtures,
  ) {
    if (payload is! Map || payload['events'] is! List) return const [];
    final channelNames = <String, String>{};
    final rawChannels = payload['channels'];
    if (rawChannels is List) {
      for (final raw in rawChannels.whereType<Map>()) {
        final name = (raw['name'] ?? '').toString().trim();
        final url = (raw['url'] ?? '').toString().trim();
        final path = Uri.tryParse(url)?.pathSegments;
        if (name.isNotEmpty && path != null && path.isNotEmpty) {
          channelNames[path.last.toLowerCase()] = name;
        }
      }
    }

    final result = <MatchoraEvent>[];
    for (final raw in payload['events'] as List) {
      if (raw is! Map) continue;
      var eventName = (raw['event'] ?? '').toString().trim();
      if (eventName.contains(':')) {
        eventName = eventName.substring(eventName.indexOf(':') + 1).trim();
      }
      final teams = RegExp(r'^(.+?)\\s+vs\\.?\\s+(.+)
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
,
              caseSensitive: false)
          .firstMatch(eventName);
      if (teams == null) continue;
      final home = teams.group(1)!.trim();
      final away = teams.group(2)!.trim();
      if (home.isEmpty || away.isEmpty) continue;

      final rawTimestamp = raw['timestamp'];
      DateTime? kickoff;
      if (rawTimestamp is num) {
        final value = rawTimestamp.toInt();
        kickoff = DateTime.fromMillisecondsSinceEpoch(
          value > 100000000000 ? value : value * 1000,
          isUtc: true,
        );
      } else {
        final date = (raw['date'] ?? '').toString().trim();
        final time = (raw['time'] ?? '').toString().trim();
        if (date.isNotEmpty && time.isNotEmpty) {
          kickoff = DateTime.tryParse('${date}T${time}:00Z');
        }
      }
      if (kickoff == null) continue;

      final fixtureMatches = fixtures.any((fixture) {
        final sameTeams =
            (_sameTeam(fixture.home, home) && _sameTeam(fixture.away, away)) ||
            (_sameTeam(fixture.home, away) && _sameTeam(fixture.away, home));
        return sameTeams &&
            kickoff!.difference(fixture.kickoff.toUtc()).abs() <=
                const Duration(hours: 24);
      });
      if (!fixtureMatches) continue;

      final rawLinks = raw['links'];
      if (rawLinks is! List) continue;
      final seen = <String>{};
      final channels = <MatchoraChannel>[];
      for (final value in rawLinks) {
        final url = value.toString().trim();
        if (url.isEmpty || !seen.add(url)) continue;
        final path = Uri.tryParse(url)?.pathSegments;
        final key = path != null && path.isNotEmpty ? path.last.toLowerCase() : '';
        final channelName = channelNames[key] ??
            'Stream ${channels.length + 1}';
        channels.add(MatchoraChannel(
          name: 'Abisnews · $channelName',
          url: url,
          referer: ApiEndpoints.instance.abisnewsReferer,
        ));
      }
      if (channels.isEmpty) continue;
      result.add(MatchoraEvent(
        id: 'abisnews:${raw['timestamp'] ?? eventName}',
        home: home,
        away: away,
        league: (raw['sport'] ?? 'Sports').toString().toUpperCase(),
        status: '',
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
