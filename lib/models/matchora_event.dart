import 'package:flutter/foundation.dart';

class MatchoraChannel {
  final String name;
  final String url;
  final String country;
  final String language;
  final String quality;
  final bool playing;
  final bool dead;
  final String? referer;

  const MatchoraChannel({
    required this.name,
    required this.url,
    this.country = '',
    this.language = '',
    this.quality = '',
    this.playing = false,
    this.dead = false,
    this.referer,
  });

  factory MatchoraChannel.fromJson(Map raw) => MatchoraChannel(
    name: (raw['name'] ?? raw['label'] ?? raw['title'] ?? 'Unnamed channel').toString().trim(),
    url: (raw['embed_url'] ?? raw['embedUrl'] ?? raw['url'] ??
        raw['stream_url'] ?? raw['player_url'] ?? '').toString().trim(),
    country: (raw['country'] ?? '').toString().trim(),
    language: (raw['lang'] ?? raw['language'] ?? '').toString().trim(),
    quality: (raw['quality'] ?? '').toString().trim(),
    playing: raw['playing'] == true || raw['isPrimary'] == true,
    dead: raw['dead'] == true || raw['available'] == false,
    referer: (raw['referer'] ?? '').toString().trim().isEmpty
        ? null
        : raw['referer'].toString().trim(),
  );
}

class MatchoraEvent {
  final String id;
  final String home;
  final String away;
  final String league;
  final String status;
  final String minute;
  final String score;
  final int kickoff;
  final List<MatchoraChannel> channels;

  const MatchoraEvent({
    required this.id,
    required this.home,
    required this.away,
    required this.league,
    required this.status,
    required this.minute,
    required this.score,
    required this.kickoff,
    required this.channels,
  });

  factory MatchoraEvent.fromJson(Map raw) => MatchoraEvent(
    id: (raw['id'] ?? '').toString(),
    home: (raw['home'] ?? '').toString(),
    away: (raw['away'] ?? '').toString(),
    league: (raw['league'] ?? '').toString(),
    status: (raw['status'] ?? '').toString(),
    minute: (raw['minute'] ?? '').toString(),
    score: (raw['score'] ?? '').toString(),
    kickoff: raw['kickoff'] is num ? (raw['kickoff'] as num).toInt() : 0,
    channels: (raw['channels'] is List ? raw['channels'] as List : const [])
      .whereType<Map>()
      .map(MatchoraChannel.fromJson)
      .where((c) => c.url.isNotEmpty && !c.dead)
      .toList(),
  );
}
