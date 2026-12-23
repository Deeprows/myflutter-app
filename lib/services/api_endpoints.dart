import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// A provider entry in the remotely editable API directory.
///
/// Lower priority numbers run first. The adapter identifies a parser already
/// implemented by the app; responseFormat is descriptive/validation metadata,
/// not executable code downloaded from the config file.
class ApiProviderConfig {
  final String id;
  final String name;
  final String category;
  final String adapter;
  final String responseFormat;
  final String url;
  final bool enabled;
  final int priority;
  final int refreshMinutes;

  const ApiProviderConfig({
    required this.id,
    required this.name,
    required this.category,
    required this.adapter,
    required this.responseFormat,
    required this.url,
    required this.enabled,
    required this.priority,
    required this.refreshMinutes,
  });

  factory ApiProviderConfig.fromJson(Map value) {
    String string(String key, [String fallback = '']) =>
        (value[key] ?? fallback).toString().trim();
    bool boolean(String key, [bool fallback = true]) =>
        value[key] is bool ? value[key] as bool : fallback;
    int integer(String key, [int fallback = 60]) {
      final raw = value[key];
      return raw is num ? raw.toInt().clamp(1, 1440).toInt() : fallback;
    }

    final rawUrl = string('url');
    final uri = Uri.tryParse(rawUrl);
    return ApiProviderConfig(
      id: string('id'),
      name: string('name'),
      category: string('category', 'other').toLowerCase(),
      adapter: string('adapter', 'json').toLowerCase(),
      responseFormat: string('responseFormat', 'json').toLowerCase(),
      url: uri != null && (uri.scheme == 'https' || uri.scheme == 'http')
          ? rawUrl
          : '',
      enabled: boolean('enabled'),
      priority: integer('priority', 100),
      refreshMinutes: integer('refreshMinutes', 60),
    );
  }
}

/// Remote API directory. Edit assets/data/api_endpoints.json to change URLs,
/// switch providers, and add providers using an adapter already supported by
/// the installed app. The last valid file is cached for offline use.
class ApiEndpoints with WidgetsBindingObserver {
  ApiEndpoints._();
  static final ApiEndpoints instance = ApiEndpoints._();

  static const configUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/api_endpoints.json';
  static const _cacheKey = 'cache_api_endpoints_v1';

  Map<String, dynamic> _data = const {};
  bool _loading = false;
  DateTime? _lastFetch;
  bool _observing = false;

  /// Notifies screens/services after a new valid cloud directory is applied.
  final ValueNotifier<int> changed = ValueNotifier<int>(0);

  /// Re-fetch the provider directory when the app returns to the foreground.
  /// The cached directory remains available immediately while the refresh runs.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(init(force: true));
  }

  Future<void> init({bool force = false}) async {
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    if (_loading) return;
    _loading = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (_data.isEmpty && cached != null) _apply(cached);
      final last = _lastFetch;
      if (!force &&
          last != null &&
          DateTime.now().difference(last) < const Duration(minutes: 1)) {
        return;
      }
      _lastFetch = DateTime.now();
      final uri = Uri.parse(configUrl).replace(queryParameters: {
        '_refresh': DateTime.now().millisecondsSinceEpoch.toString(),
      });
      final response = await http.get(uri, headers: const {
        'Cache-Control': 'no-cache, no-store, max-age=0',
        'Pragma': 'no-cache',
      }).timeout(const Duration(seconds: 8));
      final body = utf8.decode(response.bodyBytes);
      if (response.statusCode == 200 && _apply(body)) {
        await prefs.setString(_cacheKey, body);
      }
    } catch (_) {
      // Offline: retain the last known good API directory.
    } finally {
      _loading = false;
    }
  }

  bool _apply(String source) {
    try {
      final value = jsonDecode(source);
      if (value is! Map) return false;
      _data = Map<String, dynamic>.from(value);
      changed.value++;
      return true;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _section(String name) {
    final value = _data[name];
    return value is Map ? Map<String, dynamic>.from(value) : const {};
  }

  /// All valid provider records, ordered by priority (1 is highest).
  List<ApiProviderConfig> get providers {
    final raw = _data['providers'];
    if (raw is! List) return const [];
    final parsed = raw
        .whereType<Map>()
        .map(ApiProviderConfig.fromJson)
        .where((p) => p.id.isNotEmpty && p.name.isNotEmpty && p.url.isNotEmpty)
        .toList()
      ..sort((a, b) {
        final byPriority = a.priority.compareTo(b.priority);
        return byPriority != 0 ? byPriority : a.name.compareTo(b.name);
      });
    return parsed;
  }

  ApiProviderConfig? provider(String id) {
    for (final item in providers) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// Providers that can be consumed by a parser already included in this APK.
  ///
  /// [ApiProviderConfig.fromJson] lower-cases the adapter name, so the match
  /// must be case-insensitive. A case-sensitive match silently returned
  /// nothing for camelCase adapters (iptvNexusChannels, matchoraChannels),
  /// which switched the Nexus and Matchora channels off in the APK.
  List<ApiProviderConfig> providersFor(String adapter) {
    final wanted = adapter.toLowerCase();
    return providers
        .where((p) => p.enabled && p.adapter == wanted && p.url.isNotEmpty)
        .toList();
  }

  /// True unless the directory lists this provider id and marks it disabled.
  /// A missing or unparsable entry never switches a built-in source off.
  bool _providerAllowed(String id) {
    final raw = _data['providers'];
    if (raw is! List) return true;
    for (final item in raw) {
      if (item is Map && (item['id'] ?? '').toString().trim() == id) {
        return item['enabled'] is bool ? item['enabled'] as bool : true;
      }
    }
    return true;
  }

  String providerUrl(String id, String fallback) {
    final item = provider(id);
    return item != null && item.enabled ? item.url : fallback;
  }

  bool _enabled(String section, String key, bool fallback) {
    final value = _section(section)[key];
    return value is bool ? value : fallback;
  }

  String _url(String section, String key, String fallback) {
    final value = _section(section)[key];
    final candidate = value is String ? value.trim() : '';
    final uri = Uri.tryParse(candidate);
    if (candidate.isEmpty || uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return fallback;
    }
    return candidate;
  }

  int _minutes(String section, String key, int fallback) {
    final value = _section(section)[key];
    return value is num ? value.toInt().clamp(5, 1440).toInt() : fallback;
  }

  String get fixturesUrl => providerUrl('fixtures_primary',
      _url('fixtures', 'url', AppConfig.fixturesUrl));
  String get highlightsUrl => providerUrl('highlights_primary',
      _url('highlights', 'url', AppConfig.highlightsUrl));
  String get moviesUrl =>
      providerUrl('movies_primary', _url('movies', 'url', AppConfig.moviesUrl));
  String get tvUrl =>
      providerUrl('tv_primary', _url('tv', 'url', AppConfig.tvUrl));

  bool get matchoraChannelsEnabled =>
      _enabled('matchora', 'channelsEnabled', true) &&
      _providerAllowed('matchora_channels');
  String get matchoraChannelsUrl => providerUrl('matchora_channels',
      _url('matchora', 'channelsUrl', 'https://matchora.st/api/v1/channels'));
  bool get matchoraScheduleEnabled =>
      _enabled('matchora', 'scheduleEnabled', true) &&
      (provider('matchora_schedule')?.enabled ?? true);

  /// Basketball reads the shared Matchora schedule independently of football fixtures.
  bool get matchoraBasketballEnabled =>
      _enabled('matchora', 'basketballEnabled', true);
  String get matchoraScheduleUrl => providerUrl('matchora_schedule',
      _url('matchora', 'scheduleUrl',
          'https://matchora.st/api/v1/schedule?watchable=1'));
  String get matchoraBasketballScheduleUrl =>
      _url('matchora', 'basketballScheduleUrl',
          'https://matchora.st/api/v1/schedule?watchable=1');
  bool get matchoraReplaysEnabled =>
      _enabled('matchora', 'replaysEnabled', true) &&
      _providerAllowed('matchora_replays');

  String get matchoraReplaysUrl {
    final base = matchoraReplaysBase;
    return providerUrl('matchora_replays', '$base/api/v1/replays');
  }

  String get matchoraReplaysBase =>
      _url('matchora', 'replaysBase', 'https://matchora.st')
          .replaceAll(RegExp(r'/+

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');
  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');

  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');
  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');

  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');
  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');

  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
), '');
  String get matchoraReferer =>
      _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled =>
      _enabled('iptvNexus', 'enabled', true) &&
      _providerAllowed('iptv_nexus_channels');
  String get iptvNexusBase =>
      _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
          .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  String get iptvNexusUrl => providerUrl('iptv_nexus_channels',
      '$iptvNexusBase$iptvNexusPath');
  int get iptvNexusRefreshMinutes =>
      provider('iptv_nexus_channels')?.refreshMinutes ??
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);
  bool get iptvNexusHideNsfw =>
      _enabled('iptvNexus', 'hideNsfw', AppConfig.nexusHideNsfw);

  bool get sportsguruEnabled =>
      _enabled('sportsguru', 'enabled', true) &&
      (provider('sportsguru_schedule')?.enabled ?? true);
  String get sportsguruScheduleUrl => providerUrl(
      'sportsguru_schedule',
      _url('sportsguru', 'scheduleUrl', 'https://sportsguru.st/api/schedule'));
  String get sportsguruReferer =>
      _url('sportsguru', 'referer', 'https://sportsguru.st/');

  bool get abisnewsEnabled =>
      _enabled('abisnews', 'enabled', true) &&
      (provider('abisnews_schedule')?.enabled ?? true);
  String get abisnewsScheduleUrl => providerUrl(
      'abisnews_schedule',
      _url('abisnews', 'scheduleUrl', 'https://abisnews.com/api-central.php'));
  String get abisnewsReferer => 'https://abisnews.com/';

  bool get embedMeEnabled =>
      _enabled('embedMe', 'enabled', true) &&
      (provider('embedme_games')?.enabled ?? true);
  String get embedMeGamesUrl => providerUrl('embedme_games',
      _url('embedMe', 'gamesUrl',
          'https://embedme.st/api/v1/games.php?limit=100'));
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get flyembedEnabled =>
      _enabled('flyembed', 'enabled', true) &&
      (provider('flyembed_matches')?.enabled ?? true);
  String get flyembedMatchesUrl => providerUrl(
      'flyembed_matches',
      _url('flyembed', 'matchesUrl',
          'https://flyembed-panel.pages.dev/flyembed/matches'));
  String get flyembedReferer =>
      _url('flyembed', 'referer', 'https://flyembed-panel.pages.dev/');

  bool get scoresEnabled =>
      _enabled('scores', 'enabled', true) && _providerAllowed('espn_scores');
  String get scoresUrl => providerUrl('espn_scores',
      _url('scores', 'url',
          'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard'));
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
