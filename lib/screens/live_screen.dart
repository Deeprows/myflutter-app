import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/fixture.dart';
import '../models/live_score.dart';
import '../models/matchora_event.dart';
import '../models/push_target.dart';
import '../models/ticker.dart';
import '../services/app_memory.dart';
import '../services/feed_service.dart';
import '../services/api_endpoints.dart';
import '../services/push_service.dart';
import '../services/remote_config.dart';
import '../services/score_service.dart';
import '../services/content_sync.dart';
import '../theme/app_theme.dart';
import '../widgets/app_refresh.dart';
import '../utils/format.dart';
import '../utils/premium_gate.dart';
import '../widgets/fixture_card.dart';
import '../widgets/fixture_skeleton.dart';
import '../services/support_gate.dart';
import '../widgets/news_ticker.dart';
import '../widgets/pitch_painter.dart';
import 'content_shortcut_screen.dart';
import '../services/login_gate.dart';
import 'highlights_screen.dart';
import 'notifications_screen.dart';
import 'player_screen.dart';

import 'support_browser_screen.dart';
import '../utils/l10n.dart';
import '../services/subscription_service.dart';
import 'plans_screen.dart';
import 'auth_screen.dart';
import '../services/auth_service.dart';
import 'remove_ads_screen.dart';

enum _Filter { all, live, upcoming, ended }

class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key});

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  List<Fixture> _fixtures = const [];
  List<MatchoraEvent> _matchoraEvents = const [];
  List<MatchoraEvent> _sportsguruEvents = const [];
  List<MatchoraEvent> _abisnewsEvents = const [];
  bool _loading = true;
  _Filter _filter = _Filter.all;
  TickerData _ticker = TickerData.empty;
  bool _festiveAccepted = false;
  bool _festiveDialogShowing = false;

  final ValueNotifier<DateTime> _now = ValueNotifier(DateTime.now());
  Timer? _timer;
  Timer? _scoreTimer;
  String _sig = '';
  bool _fresh = false; // a network copy has been applied
  int _reqId = 0; // id of the newest remote request started
  int _appliedId = 0; // id of the newest remote request applied
  int _retries = 0;
  Timer? _retryTimer;
  bool _tickerFresh = false;
  static const int _quickRetries = 2; // extra tries before saved copy is used

  static const String _supportCardUrl =
      'https://www.profitableratecpmnetwork.com/iqv44jk21?key=c2752cc0c9c553ac66e4fb16cdb95f60';

  final ScrollController _scroll = ScrollController();
  final ScrollMemory _scrollMemory = ScrollMemory('live_scroll');

  @override
  void initState() {
    super.initState();
    _restoreFestiveAcceptance();
    WidgetsBinding.instance.addPostFrameCallback((_) => _showFestiveGiftPopup());
    _scroll.addListener(() => _scrollMemory.save(_scroll.offset));

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final n = DateTime.now();
      _now.value = n;

      final s = _signature(n);
      if (s != _sig && mounted) {
        setState(() => _sig = s);
      }
    });

    // Real live scores for the fixture cards.
    _scoreTimer = Timer.periodic(
      Duration(seconds: RemoteConfig.instance.scoresPollSeconds),
      (_) => _pollScores(),
    );

    // Fresh only: ask the network straight away and show loading cards until
    // it answers. Saved (old) matches are never shown while a download is in
    // progress. They are used only if the network keeps failing (offline).
    if (AppConfig.fixturesUrl.isNotEmpty) {
      _load(remote: true);
    } else {
      _load();
    }

    if (AppConfig.tickerUrl.isNotEmpty) {
      _loadTicker(remote: true);
    } else {
      _loadTicker();
    }

    PushService.instance.target.addListener(_onTarget);
    ContentSync.tick.addListener(_onSync);
  }

  void _onSync() {
    // Back in the app / periodic sync: always ask the network again, and let
    // the next answer count as the fresh one.
    _retries = 0;
    if (_loading) {
      // First load still running: try again shortly instead of skipping.
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (mounted && !_loading) _load(remote: true);
      });
      return;
    }
    _load(remote: true);
  }

  // ---- A tapped notification that points at one match ----------------------

  void _onTarget() {
    final t = PushService.instance.target.value;

    if (t == null || t.kind != 'kickoff' || _loading) {
      return;
    }

    if (!_openTarget(t)) {
      _load(remote: true);
    }
  }

  bool _openTarget(PushTarget t) {
    for (final f in _fixtures) {
      if (t.matchesFixture(
        f.home,
        f.away,
        f.kickoff.millisecondsSinceEpoch,
      )) {
        PushService.instance.target.value = null;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _open(f);
          }
        });

        return true;
      }
    }

    return false;
  }

  void _afterLoad({required bool last}) {
    final t = PushService.instance.target.value;

    if (t == null || t.kind != 'kickoff') {
      return;
    }

    if (!_openTarget(t) && last) {
      PushService.instance.target.value = null;
    }
  }

  @override
  void dispose() {
    PushService.instance.target.removeListener(_onTarget);
    ContentSync.tick.removeListener(_onSync);

    _timer?.cancel();
    _scoreTimer?.cancel();
    _retryTimer?.cancel();
    _now.dispose();
    _scrollMemory.dispose();
    _scroll.dispose();

    super.dispose();
  }


  Future<void> _restoreFestiveAcceptance() async {
    await AuthService.instance.restore();
    final claimed = await SubscriptionService.instance.hasClaimedFestiveGift();
    if (!mounted) return;
    setState(() => _festiveAccepted = claimed);
  }

  Future<void> _showFestiveGiftPopup() async {
    if (!mounted || _festiveDialogShowing) return;
    await _restoreFestiveAcceptance();
    if (!mounted || _festiveAccepted) return;
    _festiveDialogShowing = true;
    final prefs = await SharedPreferences.getInstance();
    final seenKey = 'festive_live_popup_seen_${AuthService.instance.user?.id ?? 'guest'}';
    if (!mounted || prefs.getBool(seenKey) == true) {
      _festiveDialogShowing = false;
      return;
    }
    await prefs.setBool(seenKey, true);
    if (!mounted) {
      _festiveDialogShowing = false;
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: const Color(0xFFFFD889).withValues(alpha: .7)),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF243C35), Color(0xFF111D1A), Color(0xFF171923)],
            ),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .4), blurRadius: 28, offset: const Offset(0, 12))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 62, height: 62,
              decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFFFFD889).withValues(alpha: .16)),
              child: const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFD889), size: 32),
            ),
            const SizedBox(height: 14),
            const Text('YOUR FESTIVE PREMIUM GIFT',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFFFE4AE), fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: .8)),
            const SizedBox(height: 8),
            const Text('Get 15 days of Premium FREE',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
            const SizedBox(height: 9),
            Text(
              AuthService.instance.signedIn
                  ? 'Accept your festive gift and continue to your Premium account.'
                  : 'Register for free to claim your 15-day Deeprowss Premium gift.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFD5E1DA), fontSize: 13, height: 1.45, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () async {
                  Navigator.of(dialogContext).pop();
                  await _claimFestiveGift();
                },
                icon: const Icon(Icons.card_giftcard_rounded),
                label: const Text('ACCEPT GIFT'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFFD889),
                  foregroundColor: const Color(0xFF1B2923),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: .5),
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Maybe later', style: TextStyle(color: Color(0xFFD5E1DA), fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      ),
    );
    _festiveDialogShowing = false;
  }

  Future<void> _claimFestiveGift() async {
    if (!AuthService.instance.signedIn) {
      final registered = await Navigator.of(context).push<bool>(
        MaterialPageRoute<bool>(builder: (_) => const AuthScreen()),
      );
      if (registered != true || !mounted) return;
    }
    final result = await SubscriptionService.instance.claimFestiveGift();
    if (!mounted) return;
    if (result['success'] == true) {
      setState(() => _festiveAccepted = true);
      final message = (result['message'] ?? 'Your Premium gift is active.').toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((result['message'] ?? 'Unable to claim your gift.').toString())),
      );
    }
  }

  Widget _festiveCountdownOverlay() {
    final remaining = DateTime(2027, 1, 11).difference(DateTime.now()).inSeconds;
    final days = remaining <= 0 ? 0 : (remaining / Duration.secondsPerDay).ceil();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _claimFestiveGift,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xE91A211F),
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: const Color(0xFFFFD889).withValues(alpha: .72)),
            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .28), blurRadius: 12, offset: const Offset(0, 4))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFD889), size: 15),
            const SizedBox(width: 6),
            Text('$days days to go',
              style: const TextStyle(color: Color(0xFFFFE4AE), fontSize: 10.5, fontWeight: FontWeight.w900)),
          ]),
        ),
      ),
    );
  }

  Future<void> _pollScores() async {
    if (!mounted ||
        _fixtures.isEmpty ||
        !RemoteConfig.instance.featureEnabled('scores')) return;
    await ScoreService.instance.refresh(_fixtures);
  }

  String _signature(DateTime n) =>
      _fixtures.map((f) => f.phaseAt(n).index).join();

  Future<void> _loadTicker({bool remote = false}) async {
    final t = await feed.loadTicker(remote: remote);

    if (!mounted) return;
    // A saved copy must never overwrite a fresher network copy.
    if (!remote && _tickerFresh) return;
    if (remote) _tickerFresh = true;

    setState(() => _ticker = t);
  }

  Future<void> _load({bool remote = false}) async {
    if (remote) {
      unawaited(_loadTicker(remote: true));
    }

    // Every network request gets a number. A slow, older answer can never
    // overwrite a newer one that already arrived.
    final id = remote ? ++_reqId : 0;

    final loadedFixtures = await feed.loadFixtures(remote: remote);
    // Keep the Live Events page free of fixtures from previous local calendar
    // days, including stale saved copies and third-party feed rows.
    final now = DateTime.now();
    final list = loadedFixtures
        .where((fixture) =>
            fixture.phaseAt(now) != MatchPhase.ended &&
            (!_isBeforeLocalToday(fixture.kickoff) ||
                fixture.phaseAt(now) == MatchPhase.live))
        .toList();
    await ApiEndpoints.instance.init();
    final flyEmbedMatches = await feed.loadFlyEmbedMatches(remote: remote);
    final mergedFixtures = _mergeFlyEmbedMatches(list, flyEmbedMatches);
    // Matchora is controlled in API Endpoints (api_endpoints.json).
    // Do not gate it with a second, unrelated remote feature flag.
    final results = await Future.wait([
      feed.loadMatchoraSchedule(remote: true),
      feed.loadSportsguruSchedule(fixtures: list, remote: true),
      feed.loadAbisnewsSchedule(fixtures: list, remote: true),
    ]);
    final matchoraEvents = results[0] as List<MatchoraEvent>;
    final sportsguruEvents = results[1] as List<MatchoraEvent>;
    final abisnewsEvents = results[2] as List<MatchoraEvent>;

    if (!mounted) return;
    if (!remote && _fresh) return;

    var gotFresh = false;
    if (remote) {
      if (id < _appliedId) return; // a newer answer is already on screen
      _appliedId = id;
      gotFresh = !feed.remoteFailedFor('fixtures');
      // A failed download must never replace fresher content already shown.
      if (!gotFresh && _fresh) return;
      // Only a real download counts as "fresh". If the network failed, the
      // saved copy is shown for now and we keep trying (below).
      if (gotFresh) _fresh = true;
    }

    // First load of this session and the download failed: keep the loading
    // cards and try again quickly instead of showing the saved (old) list.
    // After a couple of quick retries (really offline) the saved copy is used.
    if (remote && !gotFresh && _loading && _retries < _quickRetries) {
      _scheduleRetry();
      return;
    }

    setState(() {
      _fixtures = mergedFixtures;
      _matchoraEvents = matchoraEvents;
      _sportsguruEvents = sportsguruEvents;
      _abisnewsEvents = abisnewsEvents;
      _loading = false;
      _sig = _signature(DateTime.now());
    });

    unawaited(_pollScores());

    _afterLoad(
      last: remote || AppConfig.fixturesUrl.isEmpty,
    );

    if (remote && AppConfig.fixturesUrl.isNotEmpty) {
      if (gotFresh) {
        _retries = 0;
        _retryTimer?.cancel();
      } else {
        _scheduleRetry();
      }
    }
  }

  /// The network did not answer: try again by itself (3s, 6s, 9s, ...) so the
  /// person never has to pull down several times to get the latest matches.
  void _scheduleRetry() {
    if (_retries >= 6) return;
    _retries++;
    _retryTimer?.cancel();
    // Quick retries while the first load is still showing loading cards.
    final wait = _loading
        ? Duration(milliseconds: 700 * _retries)
        : Duration(seconds: 3 * _retries);
    _retryTimer = Timer(wait, () {
      if (mounted && !_fresh) _load(remote: true);
    });
  }

  Future<void> _openSupportCard() async {
    await Navigator.of(context).push<SupportResult>(
      MaterialPageRoute<SupportResult>(
        builder: (_) => const SupportBrowserScreen(
          url: _supportCardUrl,
          seconds: AppConfig.supportViewSeconds,
        ),
      ),
    );
  }


  bool _isBeforeLocalToday(DateTime kickoff) {
    final now = DateTime.now();
    final localKickoff = kickoff.toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final matchDay = DateTime(
      localKickoff.year,
      localKickoff.month,
      localKickoff.day,
    );
    return matchDay.isBefore(today);
  }

  String _flyEmbedTeamKey(String value) => value.toLowerCase()
      .replaceAll(RegExp(r'\b(fc|cf|sc|afc|club)\b'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  List<Fixture> _mergeFlyEmbedMatches(
    List<Fixture> fixtures,
    List<Fixture> flyEmbedMatches,
  ) {
    final merged = [...fixtures];
    for (final incoming in flyEmbedMatches) {
      if (_isBeforeLocalToday(incoming.kickoff) ||
          incoming.phaseAt(DateTime.now()) == MatchPhase.ended) continue;
      final index = merged.indexWhere((existing) {
        final sameTeams =
            (_flyEmbedTeamKey(existing.home) == _flyEmbedTeamKey(incoming.home) &&
             _flyEmbedTeamKey(existing.away) == _flyEmbedTeamKey(incoming.away)) ||
            (_flyEmbedTeamKey(existing.home) == _flyEmbedTeamKey(incoming.away) &&
             _flyEmbedTeamKey(existing.away) == _flyEmbedTeamKey(incoming.home));
        return sameTeams &&
            existing.kickoff.difference(incoming.kickoff).abs() <=
                const Duration(hours: 24);
      });
      if (index < 0) {
        merged.add(incoming);
        continue;
      }
      final existing = merged[index];
      final streams = [...existing.manualStreams];
      if (incoming.url.isNotEmpty &&
          !streams.any((stream) => stream.url == incoming.url)) {
        streams.add(ManualMatchStream(name: 'FlyEmbed', url: incoming.url));
      }
      merged[index] = Fixture(
        id: existing.id,
        home: existing.home,
        away: existing.away,
        homeLogo: existing.homeLogo.isNotEmpty ? existing.homeLogo : incoming.homeLogo,
        awayLogo: existing.awayLogo.isNotEmpty ? existing.awayLogo : incoming.awayLogo,
        league: existing.league.isNotEmpty ? existing.league : incoming.league,
        kickoff: existing.kickoff,
        durationMin: existing.durationMin,
        url: existing.url,
        altUrl: existing.altUrl,
        moreUrls: existing.moreUrls,
        manualStreams: streams,
        scoreLeague: existing.scoreLeague,
        gender: existing.gender,
        goalPush: existing.goalPush,
        status: existing.status.isNotEmpty ? existing.status : incoming.status,
        sport: existing.sport.isNotEmpty ? existing.sport : incoming.sport,
      );
    }
    return merged;
  }

  MatchoraEvent? _matchoraFor(Fixture fixture) {
    String norm(String value) => value.toLowerCase()
        .replaceAll(RegExp(r'\b(fc|cf|sc|afc|club)\b'), '')
        .replaceAll(RegExp(r'[^a-z0-9]'), '');
    final home = norm(fixture.home);
    final away = norm(fixture.away);
    if (home.isEmpty || away.isEmpty) return null;
    final candidates = _matchoraEvents.where((event) {
      final eh = norm(event.home);
      final ea = norm(event.away);
      final kickoffDelta = (event.kickoff * 1000 -
          fixture.kickoff.millisecondsSinceEpoch).abs();
      return kickoffDelta <= const Duration(hours: 24).inMilliseconds &&
          eh.isNotEmpty && ea.isNotEmpty &&
          ((eh == home && ea == away) || (eh == away && ea == home));
    }).toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final aLive = a.status.toUpperCase() == 'LIVE' || a.status == '1H' || a.status == '2H';
      final bLive = b.status.toUpperCase() == 'LIVE' || b.status == '1H' || b.status == '2H';
      if (aLive != bLive) return aLive ? -1 : 1;
      return b.channels.length.compareTo(a.channels.length);
    });
    return candidates.first;
  }

  MatchoraEvent? _sportsguruFor(Fixture fixture) {
    String norm(String value) {
      var name = value.toLowerCase().trim();
      const aliases = {
        'parissaintgermain': 'psg',
        'manchesterunited': 'manutd',
        'manutd': 'manutd',
        'manchesterutd': 'manutd',
        'manchestercity': 'mancity',
        'bayernmunich': 'bayern',
        'bayernmunchen': 'bayern',
        'westhamunited': 'westham',
        'tottenhamhotspur': 'tottenham',
        'deportivoalaves': 'alaves',
        'wolves': 'wolverhampton',
        'wolverhamptonwanderers': 'wolverhampton',
        'internazionale': 'inter',
        'intermilan': 'inter',
        'athleticclub': 'athleticbilbao',
        'athleticbilbao': 'athleticbilbao',
      };
      name = name
          .replaceAll(RegExp(r'\b(?:football club|soccer club|fc|cf|afc|sc|ac|as|rcd|cd)\b'), ' ')
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
      return aliases[name] ?? name;
    }
    final home = norm(fixture.home);
    final away = norm(fixture.away);
    if (home.isEmpty || away.isEmpty) return null;
    final candidates = _sportsguruEvents.where((event) {
      final eh = norm(event.home);
      final ea = norm(event.away);
      final delta = (event.kickoff * 1000 -
          fixture.kickoff.millisecondsSinceEpoch).abs();
      return delta <= const Duration(hours: 24).inMilliseconds &&
          ((eh == home && ea == away) || (eh == away && ea == home));
    }).toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.channels.length.compareTo(a.channels.length));
    return candidates.first;
  }

  MatchoraEvent? _abisnewsFor(Fixture fixture) {
    String norm(String value) {
      var name = value.toLowerCase().trim();
      const accents = {
        'á':'a','à':'a','â':'a','ä':'a','ã':'a','é':'e','è':'e','ê':'e',
        'ë':'e','í':'i','ì':'i','î':'i','ï':'i','ó':'o','ò':'o','ô':'o',
        'ö':'o','õ':'o','ú':'u','ù':'u','û':'u','ü':'u','ñ':'n','ç':'c',
        'ý':'y','ÿ':'y',
      };
      accents.forEach((from, to) => name = name.replaceAll(from, to));
      name = name
          .replaceAll(RegExp(r'\b(?:football club|soccer club|fc|cf|afc|sc|ac|as|rcd|cd|club)\b'), ' ')
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
      const aliases = {
        'intermilan':'inter',
        'internazionale':'inter',
        'bayernmunchen':'bayernmunich',
        'bayernmunich':'bayernmunich',
        'manchesterunited':'manutd',
        'manchesterutd':'manutd',
        'manutd':'manutd',
        'manchestercity':'mancity',
        'parissaintgermain':'psg',
        'tottenhamhotspur':'tottenham',
        'wolves':'wolverhampton',
        'wolverhamptonwanderers':'wolverhampton',
      };
      return aliases[name] ?? name;
    }
    final home = norm(fixture.home), away = norm(fixture.away);
    final candidates = _abisnewsEvents.where((event) {
      final eh = norm(event.home), ea = norm(event.away);
      final delta = (event.kickoff * 1000 -
          fixture.kickoff.millisecondsSinceEpoch).abs();
      return delta <= const Duration(hours: 24).inMilliseconds &&
          ((eh == home && ea == away) || (eh == away && ea == home));
    }).toList()
      ..sort((a, b) => b.channels.length.compareTo(a.channels.length));
    return candidates.isEmpty ? null : candidates.first;
  }

  Future<void> _open(Fixture f) async {
    if (!await PremiumGate.allowPremiumMatch(context, home: f.home, away: f.away, kickoff: f.kickoff)) return;
    final matchora = _matchoraFor(f);
    final sportsguru = _sportsguruFor(f);
    final abisnews = _abisnewsFor(f);
    final matchoraChannels = matchora?.channels ?? const <MatchoraChannel>[];
    final sportsguruChannels = sportsguru?.channels ?? const <MatchoraChannel>[];
    final abisnewsChannels = abisnews?.channels ?? const <MatchoraChannel>[];
    final allMatchChannels = <MatchoraChannel>[
      ...matchoraChannels,
      ...sportsguruChannels,
      ...abisnewsChannels,
      if (f.id.startsWith('flyembed:') && f.url.trim().isNotEmpty)
        MatchoraChannel(name: 'FlyEmbed', url: f.url),
    ];
    var visibleMatchChannels = allMatchChannels;
    // The moderation contract is intentionally consumed by the Android Deeprowss
    // app only. Windows, web/receiver and other clients keep their full lists.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android &&
        allMatchChannels.isNotEmpty) {
      try {
        final uri = Uri.parse('${AppConfig.feedBase}/fan/match-hidden-channels')
            .replace(queryParameters: {'match_key': f.id});
        final response = await http.get(uri, headers: const {
          'x-client-platform': 'android',
          'cache-control': 'no-cache',
        }).timeout(const Duration(seconds: 8));
        if (response.statusCode == 200) {
          final payload = jsonDecode(response.body);
          final hidden = payload is Map && payload['hidden_urls'] is List
              ? (payload['hidden_urls'] as List).map((v) => v.toString()).toSet()
              : <String>{};
          visibleMatchChannels = allMatchChannels
              .where((channel) => !hidden.contains(channel.url))
              .toList();
        }
      } catch (_) {
        // Fail open: a moderation service outage must not remove streams.
      }
    }
    bool validStreamUrl(String value) {
      final uri = Uri.tryParse(value.trim());
      return uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty;
    }

    // Keep only structurally valid URLs. Playback failures are handled by
    // PlayerScreen's automatic failover to the next available source.
    visibleMatchChannels = visibleMatchChannels
        .where((channel) => validStreamUrl(channel.url))
        .toList();
    final manualStreams = f.manualStreams
        .where((stream) => validStreamUrl(stream.url))
        .toList();

    // FlyEmbed's fixture URL is itself the API channel, so do not let it
    // bypass moderation when the admin hides that channel. Manual channels
    // always get first priority, followed by provider channels and fallbacks.
    final fallbackFixtureUrl = f.id.startsWith('flyembed:') ? '' : f.url.trim();
    final firstUrl = manualStreams.isNotEmpty
        ? manualStreams.first.url
        : (visibleMatchChannels.isNotEmpty
            ? visibleMatchChannels.first.url
            : (validStreamUrl(fallbackFixtureUrl) ? fallbackFixtureUrl : ''));
    if (firstUrl.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No stream for this match yet'.tr)),
      );
      return;
    }
    SupportGate.guard(context, () {
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          title: f.title,
          subtitle: f.league,
          homeLogo: f.homeLogo,
          awayLogo: f.awayLogo,
          url: firstUrl,
          isLive: f.phaseAt(DateTime.now()) == MatchPhase.live,
          chatMatch: f.title,
          referer: manualStreams.isNotEmpty
              ? null
              : (visibleMatchChannels.isNotEmpty
                  ? visibleMatchChannels.first.referer
                  : (f.id.startsWith('flyembed:')
                      ? ApiEndpoints.instance.flyembedReferer
                      : null)),
          matchoraChannels: visibleMatchChannels,
          manualStreams: manualStreams,
        ),
      ));
    });
  }

  bool _passes(Fixture f, DateTime now) {
    switch (_filter) {
      case _Filter.all:
        return true;

      case _Filter.live:
        return f.phaseAt(now) == MatchPhase.live;

      case _Filter.upcoming:
        return f.phaseAt(now) == MatchPhase.upcoming;

      case _Filter.ended:
        return f.phaseAt(now) == MatchPhase.ended;
    }
  }

  List<Widget> _items(DateTime now) {
    final sorted = sortFixtures(
      _fixtures,
      now,
    ).where((f) => _passes(f, now));

    final out = <Widget>[];
    String? last;
    var fixtureCount = 0;

    for (final f in sorted) {
      final phase = f.phaseAt(now);
      final day = dayLabel(f.kickoff.toLocal(), now.toLocal());

      final key = phase == MatchPhase.live
          ? 'LIVE NOW'.tr
          : phase == MatchPhase.upcoming
              ? 'UPCOMING · {day}'.trArgs({'day': day})
              : 'FINISHED · {day}'.trArgs({'day': day});

      if (key != last) {
        out.add(
          _SectionLabel(
            text: key,
            live: phase == MatchPhase.live,
          ),
        );

        last = key;
      }

      out.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ValueListenableBuilder<Map<String, LiveScore>>(
            valueListenable: ScoreService.instance.scores,
            builder: (_, scores, _) => ValueListenableBuilder<DateTime>(
              valueListenable: _now,
              builder: (_, n, _) => FixtureCard(
                fixture: f,
                now: n,
                score: scores[f.id],
                matchoraCount: (_matchoraFor(f)?.channels.length ?? 0) +
                    (_sportsguruFor(f)?.channels.length ?? 0) +
                    (_abisnewsFor(f)?.channels.length ?? 0),
                manualCount: f.manualStreams.length,
                showSourcePills: false,
                onTap: () => _open(f),
              ),
            ),
          ),
        ),
      );

      fixtureCount++;
      // Show the support card after the third fixture. With 1–3 fixtures,
      // it appears below the available fixtures; with more than 3, it sits
      // between the third and fourth fixture cards.
      if (fixtureCount == 3) {
        out.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: _FixtureSupportCard(
              onTap: () => _openSupportCard(),
            ),
          ),
        );
      }
    }

    return out;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final remoteDesign = RemoteConfig.instance;

    final live = _fixtures
        .where((f) => f.phaseAt(now) == MatchPhase.live)
        .length;

    final upcoming = _fixtures
        .where((f) => f.phaseAt(now) == MatchPhase.upcoming)
        .length;

    final ended = _fixtures.length - live - upcoming;

    final items = _items(now);
    // Keep the final fixture/footer clear of Android's gesture and 3-button navigation area.
    final bottomSafeArea = MediaQuery.of(context).viewPadding.bottom;
    // Back to where the user was scrolled, once the match list is there.
    if (_fixtures.isNotEmpty) {
      _scrollMemory.restoreOnce(() => _scroll, () => mounted);
    }

    return Stack(
      children: [
        Positioned.fill(
          child: AppRefresh(
            onRefresh: () async {
              _retries = 0;
              await _load(remote: true);
              return !feed.remoteFailedFor('fixtures');
            },
            child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (remoteDesign.designLiveHeaderVisible)
            SliverToBoxAdapter(
              child: _Header(
                ticker: _ticker,
                live: live,
                upcoming: upcoming,
                onRefresh: () async {
                  await _load(remote: true);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Fixtures updated'.tr)),
                  );
                },
              ),
            ),

          if (remoteDesign.designLiveFiltersVisible)
            SliverToBoxAdapter(
              child: SizedBox(
                height: 39,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(14, 3, 14, 5),
                  children: [
                    _FilterChip('All'.tr, _fixtures.length, _filter == _Filter.all,
                        () => setState(() => _filter = _Filter.all)),
                    _FilterChip('Live'.tr, live, _filter == _Filter.live,
                        () => setState(() => _filter = _Filter.live), accent: true),
                    _FilterChip('Upcoming'.tr, upcoming, _filter == _Filter.upcoming,
                        () => setState(() => _filter = _Filter.upcoming)),
                    _FilterChip('Ended'.tr, ended, _filter == _Filter.ended,
                        () => setState(() => _filter = _Filter.ended)),
                  ],
                ),
              ),
            ),

          if (_loading)
            const SliverPadding(
              padding: EdgeInsets.fromLTRB(14, 6, 14, 18),
              sliver: SliverToBoxAdapter(
                child: FixtureSkeletonList(),
              ),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _Empty(
                icon: Icons.sports_soccer_rounded,
                text: 'No matches here right now'.tr,
              ),
            )
          else
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                14,
                2,
                14,
                bottomSafeArea + 24,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate(items),
              ),
            ),
        ],
            ),
          ),
        ),
        if (_festiveAccepted)
          Positioned(
            left: 12,
            bottom: MediaQuery.of(context).viewPadding.bottom + 12,
            child: SafeArea(
              top: false,
              right: false,
              child: _festiveCountdownOverlay(),
            ),
          ),
      ],
    );
  }
}

class _FixtureSupportCard extends StatelessWidget {
  final VoidCallback onTap;

  const _FixtureSupportCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    // Every colour comes from the active theme (Ui.*), so the card follows
    // Red / Ocean / Emerald exactly like the match cards above it.
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          height: 92,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: Ui.red.withValues(alpha: .78), width: 1.2),
            gradient: LinearGradient(
              colors: [
                Ui.cardDeep,
                Color.alphaBlend(Ui.red.withValues(alpha: .14), Ui.cardDeep),
                Ui.cardDeep,
              ],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            boxShadow: [
              BoxShadow(
                color: Ui.red.withValues(alpha: .14),
                blurRadius: 12,
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(
              children: [
                Positioned(
                  right: 10,
                  top: -15,
                  child: Icon(Icons.favorite_rounded,
                      size: 105, color: Ui.red.withValues(alpha: .10)),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.favorite_rounded, color: Ui.red, size: 28),
                          const SizedBox(width: 10),
                          Flexible(child: Builder(builder: (_) {
                            final words = 'SUPPORT US'.tr.trim().split(' ');
                            final last = words.removeLast();
                            return Text.rich(
                              TextSpan(
                                children: [
                                  if (words.isNotEmpty)
                                    TextSpan(
                                      text: '${words.join(' ')} ',
                                      style: TextStyle(
                                        color: Ui.text,
                                        fontSize: 25,
                                      ),
                                    ),
                                  TextSpan(
                                    text: last,
                                    style: TextStyle(
                                      color: Ui.redSoft,
                                      fontSize: 27,
                                    ),
                                  ),
                                ],
                              ),
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.0,
                                fontStyle: FontStyle.italic,
                              ),
                            );
                          })),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'with just a click'.tr,
                        style: TextStyle(
                          color: Ui.muted,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// HEADER
// -----------------------------------------------------------------------------

class _Header extends StatelessWidget {
  final TickerData ticker;
  final int live;
  final int upcoming;
  final VoidCallback onRefresh;

  const _Header({
    required this.ticker,
    required this.live,
    required this.upcoming,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;

    final now = DateTime.now();
    final today = longDate(now);
    final zone = '${tzShort(now)} · ${gmtOffset(now)}';

    Widget round(
      IconData icon,
      String tip,
      VoidCallback onTap,
    ) {
      return Padding(
        padding: const EdgeInsets.only(left: 5),
        child: SizedBox(
          width: 38,
          height: 38,
          child: Material(
            color: Ui.text.withValues(alpha: .06),
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: tip,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: 38,
                minHeight: 38,
              ),
              onPressed: onTap,
              icon: Icon(
                icon,
                size: 19,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        top + 6,
        14,
        10,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Ui.red.withValues(alpha: Ui.isLight ? .05 : .20),
            Ui.bg,
          ],
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: Opacity(
              opacity: 1,
              child: CustomPaint(
                painter: PitchPainter(),
              ),
            ),
          ),

          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ----------------------------------------------------------------
              // APP BAR
              // ----------------------------------------------------------------
              Row(
                children: [
                  Builder(
                    builder: (ctx) => round(
                      Icons.menu_rounded,
                      'Menu'.tr,
                      () => Scaffold.of(ctx).openDrawer(),
                    ),
                  ),

                  const SizedBox(width: 8),

                  const Expanded(child: _BrandTitle()),

                  const _UpgradeButton(),
                  const SizedBox(width: 6),

                  const NotificationBell(round: true),
                ],
              ),

              // ----------------------------------------------------------------
              // NEWS TICKER
              // ----------------------------------------------------------------
              if (ticker.visible) ...[
                const SizedBox(height: 8),
                NewsTicker(data: ticker),
                const SizedBox(height: 9),
              ] else
                const SizedBox(height: 10),

              // ----------------------------------------------------------------
              // LIVE EVENTS TITLE
              // ----------------------------------------------------------------
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Row(
                  children: [
                    Container(
                      width: 4,
                      height: 19,
                      decoration: BoxDecoration(
                        color: Ui.red,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Live Events'.tr,
                      style: TextStyle(
                        fontSize: 18,
                        height: 1.1,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const Spacer(),
                    Material(
                      color: const Color(0xFF172638),
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: const Color(0xFFFF5B67).withValues(alpha: .72),
                          width: 1.1,
                        ),
                      ),
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: () async {
                          if (!await ensureSignedIn(context)) return;
                          if (!context.mounted) return;
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const ContentShortcutScreen(
                                title: 'Highlights',
                                child: HighlightsScreen(),
                              ),
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 7,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFF4D5A),
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFFFF4D5A).withValues(alpha: .65),
                                      blurRadius: 7,
                                      spreadRadius: 1,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 7),
                              const Icon(
                                Icons.play_arrow_rounded,
                                color: Color(0xFFFF7B84),
                                size: 17,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                'REPLAYS'.tr,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  height: 1.1,
                                  letterSpacing: .7,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 6),

              // ----------------------------------------------------------------
              // DATE + TIMEZONE
              // ----------------------------------------------------------------
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Wrap(
                  spacing: 7,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.calendar_today_rounded,
                          size: 10,
                          color: Ui.muted,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          today,
                          style: TextStyle(
                            color: Ui.muted,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),

                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: Ui.line,
                        ),
                      ),
                      child: Text(
                        'Times in {zone}'.trArgs({'zone': zone}),
                        style: TextStyle(
                          color: Ui.muted,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // ----------------------------------------------------------------
              // LIVE / UPCOMING STATS
              // ----------------------------------------------------------------
              Row(
                children: [
                  Expanded(
                    child: _Stat(
                      icon: Icons.sensors_rounded,
                      label: 'Live now'.tr,
                      value: live,
                      accent: live > 0,
                    ),
                  ),

                  const SizedBox(width: 8),

                  Expanded(
                    child: _Stat(
                      icon: Icons.schedule_rounded,
                      label: 'Coming up'.tr,
                      value: upcoming,
                      accent: false,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// STAT CARD
// -----------------------------------------------------------------------------

class _Stat extends StatelessWidget {
  final IconData icon;
  final String label;
  final int value;
  final bool accent;

  const _Stat({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
      ),
      decoration: BoxDecoration(
        color: accent
            ? Ui.red.withValues(alpha: .13)
            : Ui.card,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: accent
              ? Ui.red.withValues(alpha: .65)
              : Ui.line,
        ),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: accent ? Ui.redSoft : Ui.muted,
          ),

          const SizedBox(width: 7),

          Text(
            '$value',
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),

          const SizedBox(width: 6),

          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Ui.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// SECTION LABEL
// -----------------------------------------------------------------------------

class _SectionLabel extends StatelessWidget {
  final String text;
  final bool live;

  const _SectionLabel({
    required this.text,
    required this.live,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        2,
        7,
        2,
        6,
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              color: live ? Ui.red : Ui.dim,
              borderRadius: BorderRadius.circular(4),
            ),
          ),

          const SizedBox(width: 7),

          Text(
            text,
            style: TextStyle(
              color: live ? Ui.text : Ui.muted,
              fontSize: 10.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// FILTER CHIP
// -----------------------------------------------------------------------------

class _FilterChip extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final bool accent;

  const _FilterChip(
    this.label,
    this.count,
    this.selected,
    this.onTap, {
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Material(
        color: selected
            ? Ui.red.withValues(alpha: .16)
            : Ui.card,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            height: 29,
            padding: const EdgeInsets.symmetric(
              horizontal: 9,
            ),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected || (accent && count > 0)
                    ? Ui.red
                    : Ui.line,
                width: 1.0,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const Icon(
                    Icons.check_rounded,
                    size: 14,
                  ),
                  const SizedBox(width: 3),
                ],

                Text(
                  '$label ($count)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? Ui.text : Ui.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// EMPTY STATE
// -----------------------------------------------------------------------------

class _Empty extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Empty({
    required this.icon,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          icon,
          size: 40,
          color: Ui.dim,
        ),
        const SizedBox(height: 8),
        Text(
          text,
          style: TextStyle(
            color: Ui.muted,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}


/// "Upgrade" pill in the Live header. Opens the Premium page and disappears
/// once the viewer is already Premium.
class _UpgradeButton extends StatelessWidget {
  const _UpgradeButton();

  @override
  Widget build(BuildContext context) {
    final subs = SubscriptionService.instance;
    return ListenableBuilder(
      listenable: subs,
      builder: (context, _) {
        if (subs.isPremium) return const SizedBox.shrink();
        return Material(
          color: const Color(0xFF1D9BF0).withValues(alpha: .16),
          shape: const StadiumBorder(
            side: BorderSide(color: Color(0x551D9BF0)),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    subs.visible ? const PlansScreen() : const RemoveAdsScreen(),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.verified_rounded,
                    color: Color(0xFF1D9BF0),
                    size: 17,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Upgrade'.tr,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}


/// The app logo (the same round Deeprowss logo as the splash / launcher
/// icon) in the header, small and left-aligned.
class _BrandTitle extends StatelessWidget {
  const _BrandTitle();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Image.asset(
        'assets/icon/logo_header.png',
        height: 46,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        semanticLabel: 'Deeprowss',
      ),
    );
  }
}
