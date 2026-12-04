import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import '../models/channel.dart';
import 'api_endpoints.dart';

/// IPTV Nexus: static JSON API (no key, no auth).
///
/// `channels.online.json` is large, so it is parsed in a background isolate,
/// reduced to one best + one backup working stream per channel and saved as a
/// small file. Later launches read that file; the big download only happens
/// again after [ApiEndpoints.instance.iptvNexusRefreshMinutes] (or on pull-to-refresh).
class NexusService {
  static bool get enabled => ApiEndpoints.instance.iptvNexusEnabled;

  /// True when at least one provider request failed and cached data was used.
  bool lastFailed = false;

  static const _file = 'nexus_channels.json';

  Future<File> _cacheFile([String? providerId]) async {
    final dir = await getApplicationSupportDirectory();
    if (providerId == null || providerId == 'iptv_nexus_channels') {
      return File('${dir.path}/$_file');
    }
    final safeId = providerId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File('${dir.path}/nexus_channels_$safeId.json');
  }

  Future<List<Channel>> load({bool remote = false, bool force = false}) async {
    if (!enabled) return const [];
    lastFailed = false;
    final configured = ApiEndpoints.instance.providersFor('iptvNexusChannels');
    final sources = configured.isNotEmpty
        ? configured
        : <ApiProviderConfig>[
            ApiProviderConfig(
              id: 'iptv_nexus_channels',
              name: 'IPTV Nexus',
              category: 'tv',
              adapter: 'iptvNexusChannels',
              responseFormat: 'iptv-nexus-channel-list',
              url: ApiEndpoints.instance.iptvNexusUrl,
              enabled: true,
              priority: 20,
              refreshMinutes: ApiEndpoints.instance.iptvNexusRefreshMinutes,
            ),
          ];

    final combined = <Channel>[];
    for (final source in sources) {
      File? file;
      try {
        file = await _cacheFile(source.id);
      } catch (_) {
        // A cache-directory problem must not prevent the live API request.
      }

      var stale = true;
      if (file != null) {
        try {
          if (await file.exists()) {
            final age = DateTime.now().difference(await file.lastModified());
            stale = age.inMinutes >= source.refreshMinutes;
          }
        } catch (_) {}
      }

      if (remote && (force || stale)) {
        try {
          final uri = Uri.parse(source.url).replace(queryParameters: {
            ...Uri.parse(source.url).queryParameters,
            '_refresh': DateTime.now().millisecondsSinceEpoch.toString(),
          });
          final response = await http.get(uri, headers: const {
            'Accept': 'application/json',
            'Cache-Control': 'no-cache, no-store, max-age=0',
            'Pragma': 'no-cache',
          }).timeout(const Duration(seconds: 90));

          if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
            final slim = await compute(slimDown, utf8.decode(response.bodyBytes));
            if (slim.isNotEmpty) {
              if (file != null) {
                await file.writeAsString(jsonEncode(slim), flush: true);
              }
            } else {
              lastFailed = true;
            }
          } else {
            lastFailed = true;
          }
        } catch (_) {
          lastFailed = true;
        }
      }

      try {
        if (file != null && await file.exists()) {
          final data = await compute(_decodeList, await file.readAsString());
          combined.addAll(data.map(Channel.tryParse).whereType<Channel>());
        }
      } catch (_) {
        lastFailed = true;
      }
    }

    final unique = <String, Channel>{};
    for (final channel in combined) {
      unique.putIfAbsent(channel.url.trim(), () => channel);
    }
    return unique.values.toList();
  }
}

List<dynamic> _decodeList(String body) {
  final d = jsonDecode(body);
  return d is List ? d : const [];
}

const _categoryMap = <String, ChannelCategory>{
  'sports': ChannelCategory.sports,
  'movies': ChannelCategory.movies,
  'series': ChannelCategory.movies,
  'classic': ChannelCategory.movies,
  'music': ChannelCategory.music,
  'news': ChannelCategory.news,
  'kids': ChannelCategory.kids,
  'animation': ChannelCategory.kids,
  'entertainment': ChannelCategory.entertainment,
  'comedy': ChannelCategory.entertainment,
  'documentary': ChannelCategory.documentary,
  'science': ChannelCategory.documentary,
  'education': ChannelCategory.documentary,
  'lifestyle': ChannelCategory.lifestyle,
  'culture': ChannelCategory.lifestyle,
  'relax': ChannelCategory.lifestyle,
  'outdoor': ChannelCategory.lifestyle,
  'travel': ChannelCategory.lifestyle,
  'cooking': ChannelCategory.lifestyle,
  'family': ChannelCategory.lifestyle,
  'religious': ChannelCategory.religious,
  'general': ChannelCategory.general,
  'public': ChannelCategory.general,
};

// First match wins, so a channel tagged ["news","business"] becomes News.
const _categoryOrder = [
  'sports',
  'news',
  'kids',
  'animation',
  'movies',
  'series',
  'classic',
  'music',
  'documentary',
  'science',
  'education',
  'entertainment',
  'comedy',
  'lifestyle',
  'culture',
  'relax',
  'outdoor',
  'travel',
  'cooking',
  'family',
  'religious',
  'general',
  'public',
];

String? _s(dynamic v) {
  final s = (v ?? '').toString().trim();
  return s.isEmpty ? null : s;
}

/// Runs in an isolate. Turns the Nexus payload into small Channel-JSON maps
/// (see [Channel.toJson]): one primary and one backup working stream each.
List<Map<String, dynamic>> slimDown(String body) {
  final data = jsonDecode(body);
  final list = data is List
      ? data
      : (data is Map && data['channels'] is List ? data['channels'] as List : const []);

  final out = <Map<String, dynamic>>[];
  for (final raw in list) {
    if (raw is! Map) continue;
    if (ApiEndpoints.instance.iptvNexusHideNsfw && raw['is_nsfw'] == true) continue;

    final name = _s(raw['name']);
    if (name == null) continue;

    // Working streams only, best rank first.
    final streams = <Map>[];
    if (raw['streams'] is List) {
      for (final st in raw['streams'] as List) {
        if (st is! Map || _s(st['url']) == null) continue;
        final h = st['health'];
        final status = (h is Map ? h['status'] : h)?.toString().toLowerCase().trim() ?? '';
        // The online-only endpoint may omit a health object on some records.
        // Keep those records, while still excluding explicitly offline streams.
        if (status.isEmpty ||
            const ['online', 'working', 'healthy', 'ok', 'active'].contains(status)) {
          streams.add(st);
        }
      }
    }
    if (streams.isEmpty) continue;
    streams.sort((a, b) =>
        ((b['rank'] as num?) ?? 0).compareTo((a['rank'] as num?) ?? 0));

    final cats = raw['categories'] is List
        ? (raw['categories'] as List).map((e) => e.toString()).toSet()
        : <String>{};
    var cat = ChannelCategory.other;
    for (final k in _categoryOrder) {
      if (cats.contains(k)) {
        cat = _categoryMap[k]!;
        break;
      }
    }

    final best = streams.first;
    final alt = streams.length > 1 ? streams[1] : null;

    out.add({
      'id': _s(raw['id']),
      'name': name,
      'url': _s(best['url']),
      'category': cat.name,
      'logo': _s(raw['logo']),
      'country': _s(raw['country']),
      'quality': _s(best['quality']) ?? _s(raw['best_quality']),
      'score': raw['score'] is num ? raw['score'] : 0,
      'working': true,
      'referer': _s(best['referrer']),
      'userAgent': _s(best['user_agent']),
      if (alt != null) 'altUrl': _s(alt['url']),
      if (alt != null) 'altReferer': _s(alt['referrer']),
      if (alt != null) 'altUserAgent': _s(alt['user_agent']),
    }..removeWhere((_, v) => v == null));
  }

  // Healthiest first, then A-Z.
  out.sort((a, b) {
    final c = ((b['score'] as num?) ?? 0).compareTo((a['score'] as num?) ?? 0);
    return c != 0
        ? c
        : (a['name'] as String)
            .toLowerCase()
            .compareTo((b['name'] as String).toLowerCase());
  });
  return out;
}

/// Combines channel sources without collapsing channels by name.
/// Only exact duplicate stream URLs are removed. Different URLs remain
/// separate selectable options even when they share the same channel name.
/// Nexus backup URLs are expanded into their own options as well.
List<Channel> mergeChannels(List<Channel> existing, List<Channel> incoming) {
  final merged = <Channel>[];
  final seenUrls = <String>{};

  void add(Channel channel) {
    final url = channel.url.trim();
    if (url.isEmpty || !seenUrls.add(url)) return;
    merged.add(channel);
  }

  for (final channel in [...existing, ...incoming]) {
    add(channel);
    final backupUrl = (channel.altUrl ?? '').trim();
    if (backupUrl.isNotEmpty && backupUrl != channel.url.trim()) {
      add(Channel(
        name: channel.name,
        url: backupUrl,
        category: channel.category,
        id: channel.id == null ? null : '${channel.id}:backup',
        logo: channel.logo,
        country: channel.country,
        quality: channel.quality,
        score: channel.score,
        working: channel.working,
        referer: channel.altReferer,
        userAgent: channel.altUserAgent,
      ));
    }
  }
  return merged;
}
