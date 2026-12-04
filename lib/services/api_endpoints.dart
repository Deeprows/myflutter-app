import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Remote API directory. Edit assets/data/api_endpoints.json on GitHub to
/// switch providers and endpoints without publishing a new APK.
///
/// The last valid remote file is cached on-device. If the file is unavailable,
/// the app keeps using the cached or built-in defaults.
class ApiEndpoints {
  ApiEndpoints._();
  static final ApiEndpoints instance = ApiEndpoints._();

  static const configUrl =
      'https://raw.githubusercontent.com/Deeprows/myflutter-app/main/assets/data/api_endpoints.json';
  static const _cacheKey = 'cache_api_endpoints_v1';

  Map<String, dynamic> _data = const {};
  bool _loading = false;
  DateTime? _lastFetch;

  Future<void> init({bool force = false}) async {
    if (_loading) return;
    _loading = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString(_cacheKey);
      if (_data.isEmpty && cached != null) _apply(cached);
      final last = _lastFetch;
      if (!force && last != null &&
          DateTime.now().difference(last) < const Duration(minutes: 5)) {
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
      if (response.statusCode == 200 && _apply(utf8.decode(response.bodyBytes))) {
        await prefs.setString(_cacheKey, utf8.decode(response.bodyBytes));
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
      return true;
    } catch (_) {
      return false;
    }
  }

  Map<String, dynamic> _section(String name) {
    final value = _data[name];
    return value is Map ? Map<String, dynamic>.from(value) : const {};
  }

  String _url(String section, String key, String fallback) {
    final value = _section(section)[key];
    final candidate = value is String ? value.trim() : '';
    if (candidate.isEmpty || Uri.tryParse(candidate)?.hasScheme != true) {
      return fallback;
    }
    return candidate;
  }

  bool _enabled(String section, String key, bool fallback) {
    final value = _section(section)[key];
    return value is bool ? value : fallback;
  }

  int _minutes(String section, String key, int fallback) {
    final value = _section(section)[key];
    return value is num ? value.toInt().clamp(5, 1440).toInt() : fallback;
  }

  String get fixturesUrl => _url('fixtures', 'url', AppConfig.fixturesUrl);
  String get highlightsUrl => _url('highlights', 'url', AppConfig.highlightsUrl);
  String get moviesUrl => _url('movies', 'url', AppConfig.moviesUrl);
  String get tvUrl => _url('tv', 'url', AppConfig.tvUrl);

  bool get matchoraChannelsEnabled => _enabled('matchora', 'channelsEnabled', true);
  String get matchoraChannelsUrl => _url('matchora', 'channelsUrl',
      'https://matchora.st/api/v1/channels');
  bool get matchoraScheduleEnabled => _enabled('matchora', 'scheduleEnabled', true);
  String get matchoraScheduleUrl => _url('matchora', 'scheduleUrl',
      'https://matchora.st/api/v1/schedule?watchable=1');
  String get matchoraReplaysBase => _url('matchora', 'replaysBase', 'https://matchora.st')
      .replaceAll(RegExp(r'/+$'), '');
  String get matchoraReferer => _url('matchora', 'referer', 'https://matchora.st/');

  bool get iptvNexusEnabled => _enabled('iptvNexus', 'enabled', true);
  String get iptvNexusBase => _url('iptvNexus', 'baseUrl', AppConfig.nexusBase)
      .replaceAll(RegExp(r'/+$'), '');
  String get iptvNexusPath {
    final value = _section('iptvNexus')['channelsPath'];
    final path = value is String ? value.trim() : '';
    return path.startsWith('/') ? path : AppConfig.nexusOnlinePath;
  }
  int get iptvNexusRefreshMinutes =>
      _minutes('iptvNexus', 'refreshMinutes', AppConfig.nexusRefreshMinutes);

  bool get embedMeEnabled => _enabled('embedMe', 'enabled', true);
  String get embedMeGamesUrl => _url('embedMe', 'gamesUrl',
      'https://embedme.st/api/v1/games.php?limit=100');
  String get embedMeReferer => _url('embedMe', 'referer', 'https://embedme.st/');

  bool get scoresEnabled => _enabled('scores', 'enabled', true);
  String get scoresUrl => _url('scores', 'url',
      'https://site.api.espn.com/apis/site/v2/sports/soccer/all/scoreboard');
  int get scoresPollSeconds =>
      _minutes('scores', 'pollSeconds', 45).clamp(20, 300).toInt();
}
