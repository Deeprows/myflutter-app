import '../config.dart';

/// A finished game from Matchora that can be watched again.
class Replay {
  final String id;
  final String home;
  final String away;
  final String league;
  final String sport;
  final DateTime kickoff;
  final DateTime? ended;

  /// Length of the recording in seconds.
  final int durationSec;

  /// Number of recorded channels (the player lets the viewer switch).
  final int recordings;
  final String? homeBadge;
  final String? awayBadge;
  final String? leagueBadge;

  const Replay({
    required this.id,
    required this.home,
    required this.away,
    required this.league,
    required this.sport,
    required this.kickoff,
    required this.ended,
    required this.durationSec,
    required this.recordings,
    this.homeBadge,
    this.awayBadge,
    this.leagueBadge,
  });

  /// Single-sided events (e.g. a fight card) have an empty `away`.
  String get title => away.isEmpty ? home : '$home vs $away';

  /// Built from [AppConfig.replaysBase] (not the `embed_url` host the API
  /// returns) so one setting controls the domain.
  String get embedUrl => '${AppConfig.replaysBase}/embed/replay/$id';

  /// "2h 22m", "48m", or '' when unknown.
  String get lengthLabel {
    if (durationSec <= 0) return '';
    final h = durationSec ~/ 3600;
    final m = (durationSec % 3600) ~/ 60;
    if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
    return '${m < 1 ? 1 : m}m';
  }

  static String? _s(dynamic v) {
    final t = (v ?? '').toString().trim();
    return t.isEmpty ? null : t;
  }

  static int _i(dynamic v) =>
      v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

  static Replay? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    final id = _s(raw['id']);
    final home = _s(raw['home']);
    if (id == null || home == null) return null;
    final k = _i(raw['kickoff']);
    final e = _i(raw['ended']);
    return Replay(
      id: id,
      home: home,
      away: _s(raw['away']) ?? '',
      league: _s(raw['league']) ?? '',
      sport: _s(raw['sport']) ?? '',
      kickoff: DateTime.fromMillisecondsSinceEpoch(k * 1000),
      ended: e > 0 ? DateTime.fromMillisecondsSinceEpoch(e * 1000) : null,
      durationSec: _i(raw['duration']),
      recordings: _i(raw['recordings']),
      homeBadge: _s(raw['home_badge']),
      awayBadge: _s(raw['away_badge']),
      leagueBadge: _s(raw['league_badge']),
    );
  }
}

/// One page of replays plus the cursor for the next (older) page.
class ReplayPage {
  final List<Replay> items;
  final String? next;
  const ReplayPage(this.items, this.next);

  static ReplayPage parse(dynamic json) {
    if (json is! Map) return const ReplayPage([], null);
    final raw = json['replays'];
    final items = raw is List
        ? raw.map(Replay.tryParse).whereType<Replay>().toList()
        : <Replay>[];
    final next = (json['next'] ?? '').toString().trim();
    return ReplayPage(items, next.isEmpty ? null : next);
  }
}
