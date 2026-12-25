import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/replay.dart';
import 'api_endpoints.dart';
import 'remote_config.dart';

/// Talks to Matchora's `GET /api/v1/replays`.
///  * [fetch]  - one page; `before` is the `next` cursor of the previous page.
///  * The plain first page (no date / search) is cached so the tab opens
///    instantly and still works offline.
class ReplayService {
  static const _cacheKey = 'cache_replays';
  static const _timeout = Duration(seconds: 12);

  bool get enabled =>
      RemoteConfig.instance.featureEnabled('replays') &&
      ApiEndpoints.instance.matchoraReplaysEnabled;

  Uri _uri({String? date, String? query, String? before}) {
    final endpoint = ApiEndpoints.instance.matchoraReplaysUrl;
    final q = <String, String>{
      if (date != null && date.isNotEmpty) 'date': date,
      if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
      if (before != null && before.isNotEmpty) 'before': before,
    };
    return Uri.parse(endpoint)
        .replace(queryParameters: q.isEmpty ? null : q);
  }

  /// Throws when the server can't be reached or answers with an error.
  Future<ReplayPage> fetch({String? date, String? query, String? before}) async {
    if (!enabled) {
      await clearCache();
      return const ReplayPage([], null);
    }
    final res = await http.get(
      _uri(date: date, query: query, before: before),
      headers: {
        'Accept': 'application/json',
        'User-Agent': AppConfig.userAgent,
      },
    ).timeout(_timeout);
    if (res.statusCode != 200) {
      throw http.ClientException('replays: HTTP ${res.statusCode}');
    }
    final body = utf8.decode(res.bodyBytes);
    final page = ReplayPage.parse(jsonDecode(body));

    final plain = (date == null || date.isEmpty) &&
        (query == null || query.trim().isEmpty) &&
        (before == null || before.isEmpty);
    if (plain && page.items.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cacheKey, body);
      } catch (_) {}
    }
    return page;
  }

  /// Remove saved replay content when its provider is switched off.
  Future<void> clearCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cacheKey);
    } catch (_) {}
  }

  /// Last saved first page, or null. Disabled providers never expose cache.
  Future<ReplayPage?> cachedFirstPage() async {
    if (!enabled) {
      await clearCache();
      return null;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final body = prefs.getString(_cacheKey);
      if (body == null) return null;
      final page = ReplayPage.parse(jsonDecode(body));
      return page.items.isEmpty ? null : page;
    } catch (_) {
      return null;
    }
  }
}
