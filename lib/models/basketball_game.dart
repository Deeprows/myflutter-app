class BasketballGame {
  final String id;
  final String home;
  final String away;
  final String league;
  final String status;
  final String minute;
  final String score;
  final int kickoff;
  final String homeBadge;
  final String awayBadge;
  final String embedUrl;
  final int channelCount;
  final bool live;
  final bool finished;

  const BasketballGame({
    required this.id,
    required this.home,
    required this.away,
    required this.league,
    required this.status,
    required this.minute,
    required this.score,
    required this.kickoff,
    required this.homeBadge,
    required this.awayBadge,
    required this.embedUrl,
    required this.channelCount,
    required this.live,
    required this.finished,
  });

  factory BasketballGame.fromJson(Map raw) {
    String value(String key) => (raw[key] ?? '').toString().trim();
    final status = value('status');
    final live = raw['live'] == true ||
        RegExp(r'^(LIVE|1H|2H|HT|Q[1-4]|OT|IN|BREAK)$', caseSensitive: false)
            .hasMatch(status);
    final finished = raw['finished'] == true ||
        RegExp(r'^(FT|AET|PEN|FINAL|ENDED)$', caseSensitive: false)
            .hasMatch(status);
    final kickoffRaw = raw['kickoff'];
    final kickoff = kickoffRaw is num
        ? kickoffRaw.toInt()
        : (DateTime.tryParse(value('kickoff'))?.millisecondsSinceEpoch ?? 0) ~/ 1000;
    return BasketballGame(
      id: value('id'),
      home: value('home'),
      away: value('away'),
      league: value('league').isEmpty ? 'Basketball' : value('league'),
      status: status,
      minute: value('minute'),
      score: value('score'),
      kickoff: kickoff,
      homeBadge: value('home_badge'),
      awayBadge: value('away_badge'),
      embedUrl: value('embed_url'),
      channelCount: raw['channel_count'] is num
          ? (raw['channel_count'] as num).toInt()
          : int.tryParse(value('channel_count')) ?? 0,
      live: live,
      finished: finished,
    );
  }
}
