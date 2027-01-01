import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';

import '../config.dart';
import '../services/auth_service.dart';
import '../services/feed_service.dart';
import '../services/api_endpoints.dart';
import '../models/fixture.dart';
import '../models/basketball_game.dart';
import '../models/matchora_event.dart';
import '../theme/app_theme.dart';

const String _adminEmail = 'deeprows@gmail.com';

/// Everything the admin can open. Each entry is its OWN full page (not a tab).
class _AdminSection {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color tint;
  final String Function(String base, String token) url;
  final bool native;
  final bool health;
  const _AdminSection({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.url,
    this.native = false,
    this.health = false,
  });
}

final List<_AdminSection> _sections = [
  _AdminSection(
    title: 'Premium matches',
    subtitle: 'Lock individual live matches behind a Premium subscription.',
    icon: Icons.lock_person_rounded,
    tint: const Color(0xFFF3C76B),
    native: true,
    url: (b, t) => '',
  ),
  _AdminSection(
    title: 'Manage match channels',
    subtitle: 'Review API streams and hide or restore channels for every Deeprowss APK user.',
    icon: Icons.playlist_remove_rounded,
    tint: const Color(0xFFB48CFF),
    native: true,
    url: (b, t) => '',
  ),
  _AdminSection(
    title: 'User management',
    subtitle: 'Find fans, ban or unban, review reports and publish weekly winners.',
    icon: Icons.people_alt_rounded,
    tint: const Color(0xFF4DA3FF),
    url: (b, t) => '$b/fan/admin?session=$t',
  ),
  _AdminSection(
    title: 'Subscriptions',
    subtitle: 'Premium and ad-free tokens: look up, grant, stop or extend.',
    icon: Icons.workspace_premium_rounded,
    tint: const Color(0xFFF3C76B),
    url: (b, t) => '$b/sub/admin?token=$t',
  ),
  _AdminSection(
    title: 'Statistics',
    subtitle: 'Phones, app versions, feed requests and opens in the last 24 hours.',
    icon: Icons.insights_rounded,
    tint: const Color(0xFF22E07A),
    url: (b, t) => '$b/stats?token=$t',
  ),
  _AdminSection(
    title: 'Platform health',
    subtitle: 'Check subscription, payments, Fan Zone, notifications and backend configuration.',
    icon: Icons.health_and_safety_rounded,
    tint: const Color(0xFF36C9B5),
    url: (b, t) => '$b/health',
    health: true,
  ),
];

/// Asks the worker for a short-lived admin session token.
Future<String> _createAdminSession() async {
  final user = AuthService.instance.user;
  if (user == null || user.email.toLowerCase() != _adminEmail) {
    throw Exception('Admin access is restricted to DeeprowssAdmin.');
  }
  final idToken = await AuthService.instance.idToken(refresh: true);
  final response = await http.post(
    Uri.parse('${AppConfig.feedBase}/fan/admin/session'),
    headers: {'authorization': 'Bearer $idToken'},
  ).timeout(const Duration(seconds: 20));
  final data = jsonDecode(response.body);
  if (response.statusCode != 200 || data is! Map || data['token'] is! String) {
    throw Exception(data is Map ? '${data['error'] ?? 'Admin verification failed.'}' : 'Admin verification failed.');
  }
  return data['token'] as String;
}

// ───────────────────────────── hub (landing) ─────────────────────────────

class AdminHubScreen extends StatelessWidget {
  const AdminHubScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.user;
    final allowed = user != null && user.email.toLowerCase() == _adminEmail;
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(
        title: const Text('Deeprowss Admin'),
        backgroundColor: Ui.panel,
      ),
      body: !allowed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.admin_panel_settings_outlined, size: 44, color: Ui.muted),
                  const SizedBox(height: 12),
                  Text('Admin access is restricted to DeeprowssAdmin.',
                      textAlign: TextAlign.center, style: TextStyle(color: Ui.text)),
                ]),
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.of(context).padding.bottom),
              children: [
                _HeaderCard(email: user!.email),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 10),
                  child: Text('MANAGE',
                      style: TextStyle(color: Ui.muted, fontSize: 11.5, fontWeight: FontWeight.w900, letterSpacing: 1.4)),
                ),
                for (final s in _sections.where((s) => !s.native || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android))) ...[
                  _SectionCard(
                    section: s,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => s.health
                            ? const AdminServiceHealthScreen()
                            : s.native
                                ? (s.title == 'Premium matches'
                                    ? const AdminPremiumMatchesScreen()
                                    : const AdminMatchChannelsScreen())
                                : AdminPageScreen(section: s),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  final String email;
  const _HeaderCard({required this.email});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Ui.red.withValues(alpha: .22), Ui.card],
          ),
          border: Border.all(color: Ui.line),
        ),
        child: Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(shape: BoxShape.circle, color: Ui.red.withValues(alpha: .2)),
            child: Icon(Icons.admin_panel_settings_rounded, color: Ui.red, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Control centre',
                  style: TextStyle(color: Ui.text, fontSize: 17, fontWeight: FontWeight.w900)),
              const SizedBox(height: 3),
              Text(email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Ui.muted, fontSize: 12.5)),
            ]),
          ),
          Icon(Icons.verified_user_rounded, color: Ui.green, size: 22),
        ]),
      );
}

class _SectionCard extends StatelessWidget {
  final _AdminSection section;
  final VoidCallback onTap;
  const _SectionCard({required this.section, required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: Ui.card,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Ui.line),
            ),
            child: Row(children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: section.tint.withValues(alpha: .16),
                ),
                child: Icon(section.icon, color: section.tint, size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(section.title,
                      style: TextStyle(color: Ui.text, fontSize: 16, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 4),
                  Text(section.subtitle,
                      style: TextStyle(color: Ui.muted, fontSize: 12.5, height: 1.35)),
                ]),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: Ui.muted),
            ]),
          ),
        ),
      );
}

// ───────────────────────── one page per section ─────────────────────────

class AdminPageScreen extends StatefulWidget {
  final _AdminSection section;
  const AdminPageScreen({super.key, required this.section});

  @override
  State<AdminPageScreen> createState() => _AdminPageScreenState();
}

class _AdminPageScreenState extends State<AdminPageScreen> {
  WebViewController? _web;
  String? _error;
  bool _loading = true;
  int _progress = 0;

  @override
  void initState() {
    super.initState();
    _open();
  }

  /// Creates a fresh secure session and (re)loads this page with it.
  Future<void> _open() async {
    setState(() {
      _loading = true;
      _error = null;
      _progress = 0;
    });
    try {
      final token = await _createAdminSession();
      final url = Uri.parse(widget.section.url(AppConfig.feedBase, token));
      final controller = _web ??
          (WebViewController()
            ..setJavaScriptMode(JavaScriptMode.unrestricted)
            ..setBackgroundColor(Ui.bg)
            ..setNavigationDelegate(NavigationDelegate(
              onProgress: (p) {
                if (mounted) setState(() => _progress = p);
              },
              onNavigationRequest: (request) {
                final uri = Uri.tryParse(request.url);
                if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
                  return NavigationDecision.prevent;
                }
                return NavigationDecision.navigate;
              },
            )));
      _web = controller;
      await controller.loadRequest(url);
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.section;
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(
        backgroundColor: Ui.panel,
        titleSpacing: 0,
        title: Row(children: [
          Icon(s.icon, size: 22, color: s.tint),
          const SizedBox(width: 10),
          Flexible(child: Text(s.title, overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          IconButton(
            tooltip: 'Reload with a new secure session',
            onPressed: _open,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: (_progress > 0 && _progress < 100)
              ? LinearProgressIndicator(value: _progress / 100, minHeight: 2, color: s.tint, backgroundColor: Colors.transparent)
              : const SizedBox(height: 2),
        ),
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.admin_panel_settings_outlined, size: 42, color: Ui.muted),
                  const SizedBox(height: 12),
                  Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Ui.text)),
                  const SizedBox(height: 16),
                  FilledButton.icon(onPressed: _open, icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ]),
              ),
            )
          : (_web == null || (_loading && _progress == 0))
              ? const Center(child: CircularProgressIndicator())
              : SafeArea(top: false, child: WebViewWidget(controller: _web!)),
    );
  }
}


/// Read-only diagnostics from the Worker health endpoint. The endpoint reports
/// configuration booleans only; it never returns secret values.
class AdminServiceHealthScreen extends StatefulWidget {
  const AdminServiceHealthScreen({super.key});

  @override
  State<AdminServiceHealthScreen> createState() => _AdminServiceHealthScreenState();
}

class _AdminServiceHealthScreenState extends State<AdminServiceHealthScreen> {
  Map<String, dynamic>? _health;
  String? _error;
  bool _loading = true;

  static const _checks = <({String key, String title, String detail})>[
    (key: 'analytics', title: 'Usage analytics', detail: 'App activity and usage reporting'),
    (key: 'stats', title: 'Statistics service', detail: 'Backend statistics integration'),
    (key: 'subscriptions', title: 'Subscription database', detail: 'Premium entitlement storage'),
    (key: 'paystack', title: 'Paystack payments', detail: 'Online subscription payments'),
    (key: 'fan_zone', title: 'Fan Zone', detail: 'Community account services'),
    (key: 'ai_quota_admin', title: 'AI quota administration', detail: 'Admin controls for prediction limits'),
    (key: 'ai_quota_push', title: 'Admin push delivery', detail: 'Push alerts for AI quota requests'),
    (key: 'tokens', title: 'Decoder token management', detail: 'Manual Premium and Decoder tokens'),
    (key: 'telegram_notifications', title: 'Telegram alerts', detail: 'Operational notifications'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await http
          .get(Uri.parse('${AppConfig.feedBase}/health'),
              headers: const {'cache-control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      final decoded = jsonDecode(response.body);
      if (response.statusCode != 200 || decoded is! Map) {
        throw Exception('Health check returned HTTP ${response.statusCode}.');
      }
      if (mounted) {
        setState(() {
          _health = Map<String, dynamic>.from(decoded);
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = _health;
    final configured = h == null
        ? 0
        : _checks.where((item) => h[item.key] == true).length;
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(
        backgroundColor: Ui.panel,
        title: const Text('Platform health'),
        actions: [
          IconButton(
            tooltip: 'Refresh health checks',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.cloud_off_rounded, size: 42, color: Ui.muted),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center,
                            style: TextStyle(color: Ui.text)),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                    children: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Ui.card,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: Ui.line),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              h?['ok'] == true
                                  ? Icons.check_circle_rounded
                                  : Icons.warning_amber_rounded,
                              color: h?['ok'] == true ? Ui.green : Ui.redSoft,
                              size: 30,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Backend is responding',
                                      style: TextStyle(color: Ui.text,
                                          fontSize: 16, fontWeight: FontWeight.w900)),
                                  const SizedBox(height: 3),
                                  Text('$configured of ${_checks.length} services configured',
                                      style: TextStyle(color: Ui.muted, fontSize: 12.5)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      for (final item in _checks)
                        Container(
                          margin: const EdgeInsets.only(bottom: 9),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          decoration: BoxDecoration(
                            color: Ui.card,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Ui.line),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                h?[item.key] == true
                                    ? Icons.check_circle_rounded
                                    : Icons.error_outline_rounded,
                                color: h?[item.key] == true ? Ui.green : Ui.redSoft,
                                size: 21,
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(item.title,
                                        style: TextStyle(color: Ui.text,
                                            fontWeight: FontWeight.w800, fontSize: 13.5)),
                                    const SizedBox(height: 2),
                                    Text(item.detail,
                                        style: TextStyle(color: Ui.muted, fontSize: 11.5)),
                                  ],
                                ),
                              ),
                              Text(h?[item.key] == true ? 'Ready' : 'Not configured',
                                  style: TextStyle(
                                    color: h?[item.key] == true ? Ui.green : Ui.redSoft,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  )),
                            ],
                          ),
                        ),
                      const SizedBox(height: 8),
                      Text(
                        'This screen checks whether backend integrations are configured. It does not test third-party provider uptime or guarantee that a stream is playable.',
                        style: TextStyle(color: Ui.muted, fontSize: 11.5, height: 1.4),
                      ),
                    ],
                  ),
                ),
    );
  }
}


class _AdminChannel {
  final Fixture fixture;
  final MatchoraChannel channel;
  final String provider;
  const _AdminChannel(this.fixture, this.channel, this.provider);
}

class AdminMatchChannelsScreen extends StatefulWidget {
  const AdminMatchChannelsScreen({super.key});
  @override
  State<AdminMatchChannelsScreen> createState() => _AdminMatchChannelsScreenState();
}

class _AdminMatchChannelsScreenState extends State<AdminMatchChannelsScreen> {
  final FeedService _feed = FeedService();
  final Set<String> _hidden = {};
  List<Fixture> _fixtures = const [];
  List<_AdminChannel> _channels = const [];
  String? _token, _error, _hiddenWarning;
  bool _loading = true;
  String _query = '';

  String _norm(String s) => s.toLowerCase()
      .replaceAll(RegExp(r'\b(?:football club|soccer club|fc|cf|afc|sc|ac|club)\b'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  List<MatchoraEvent> _eventsFor(Fixture f, List<MatchoraEvent> events) {
    final h = _norm(f.home), a = _norm(f.away);
    return events.where((e) {
      final eh = _norm(e.home), ea = _norm(e.away);
      final t = e.kickoff > 1000000000000 ? e.kickoff : e.kickoff * 1000;
      return eh.isNotEmpty && ea.isNotEmpty &&
          ((eh == h && ea == a) || (eh == a && ea == h)) &&
          (t - f.kickoff.millisecondsSinceEpoch).abs() < const Duration(hours: 24).inMilliseconds;
    }).toList();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _hiddenWarning = null; });
    try {
      final token = await _createAdminSession();
      await ApiEndpoints.instance.init();
      final baseFixtures = await _feed.loadFixtures(remote: true);
      final flyEmbedFixtures = await _feed.loadFlyEmbedMatches(remote: true);
      final flyEmbedFootball = await _feed.loadFlyEmbedAmericanFootballMatches(remote: true);
      final fixtures = [...baseFixtures, ...flyEmbedFixtures, ...flyEmbedFootball];
      final results = await Future.wait([
        _feed.loadMatchoraSchedule(remote: true),
        _feed.loadSportsguruSchedule(fixtures: fixtures, remote: true),
        _feed.loadAbisnewsSchedule(fixtures: fixtures, remote: true),
        _feed.loadBasketballGames(remote: true),
        _feed.loadAbisnewsBasketballGames(remote: true),
      ]);
      final sourceEvents = <({String provider, MatchoraEvent event})>[
        for (final e in results[0] as List<MatchoraEvent>) (provider: 'Matchora', event: e),
        for (final e in results[1] as List<MatchoraEvent>) (provider: 'Sportsguru', event: e),
        for (final e in results[2] as List<MatchoraEvent>) (provider: 'Abisnews', event: e),
      ];
      final rows = <_AdminChannel>[];
      for (final f in fixtures) {
        if (f.id.startsWith('flyembed:') && f.url.trim().isNotEmpty) {
          rows.add(_AdminChannel(f, MatchoraChannel(name: 'FlyEmbed', url: f.url), 'FlyEmbed'));
        }
        final matchedEvents = sourceEvents.where((item) => _eventsFor(f, [item.event]).isNotEmpty);
        final seen = <String>{};
        for (final item in matchedEvents) {
          for (final channel in item.event.channels) {
            if (seen.add(channel.url)) rows.add(_AdminChannel(f, channel, item.provider));
          }
        }
      }
      // Basketball streams are managed alongside football streams, but are
      // loaded from their own schedules rather than being matched to soccer fixtures.
      final basketballFixtures = <Fixture>[];
      for (var sourceIndex = 3; sourceIndex <= 4; sourceIndex++) {
        final games = results[sourceIndex] as List<BasketballGame>;
        for (final game in games) {
          final kickoff = DateTime.fromMillisecondsSinceEpoch(
            game.kickoff * 1000, isUtc: true,
          );
          final fixture = Fixture(
            id: 'admin-basketball:${game.id}',
            home: game.home,
            away: game.away,
            league: game.league.isEmpty ? 'Basketball' : game.league,
            kickoff: kickoff,
          );
          basketballFixtures.add(fixture);
          final provider = game.id.startsWith('abisnews:')
              ? 'Abisnews Basketball'
              : 'Matchora Basketball';
          final channels = game.channels.isNotEmpty
              ? game.channels
              : (game.embedUrl.trim().isNotEmpty
                  ? [MatchoraChannel(name: provider, url: game.embedUrl)]
                  : const <MatchoraChannel>[]);
          final seen = <String>{};
          for (final channel in channels) {
            if (channel.url.trim().isNotEmpty && seen.add(channel.url)) {
              rows.add(_AdminChannel(fixture, channel, provider));
            }
          }
        }
      }
      fixtures.addAll(basketballFixtures);
      if (!mounted) return;
      setState(() { _token = token; _fixtures = fixtures; _channels = rows; _loading = false; });
      await _loadHidden();
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = e.toString().replaceFirst('Exception: ', ''); _loading = false; });
    }
  }

  Future<void> _loadHidden() async {
    try {
      var token = _token;
      if (token == null) return;
      var response = await http.get(
        Uri.parse('${AppConfig.feedBase}/fan/admin/hidden-channels'),
        headers: {'authorization': 'Bearer $token', 'cache-control': 'no-cache'},
      ).timeout(const Duration(seconds: 12));

      // Admin sessions expire after 15 minutes. Renew once and retry instead
      // of leaving the moderation screen in a stale/unauthorised state.
      if (response.statusCode == 401) {
        token = await _createAdminSession();
        _token = token;
        response = await http.get(
          Uri.parse('${AppConfig.feedBase}/fan/admin/hidden-channels'),
          headers: {'authorization': 'Bearer $token', 'cache-control': 'no-cache'},
        ).timeout(const Duration(seconds: 12));
      }
      if (response.statusCode != 200) {
        throw Exception('Could not load saved channel settings (HTTP ${response.statusCode}): ${response.body}');
      }
      final data = jsonDecode(response.body);
      if (data is! Map || data['hidden_urls'] is! List) {
        throw Exception('The moderation service returned an invalid response.');
      }
      final hiddenUrls = (data['hidden_urls'] as List)
          .map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toSet();
      final records = data['hidden_channels'] is List
          ? (data['hidden_channels'] as List).whereType<Map>().toList()
          : <Map>[];
      if (mounted) setState(() {
        _hidden
          ..clear()
          ..addAll(hiddenUrls);
        // Keep hidden records visible in the admin screen even though the
        // public feed correctly filters them out. This makes RESTORE reliable.
        final existing = _channels.map((r) => r.channel.url.trim()).toSet();
        for (final record in records) {
          final url = (record['url'] ?? '').toString().trim();
          if (url.isEmpty || existing.contains(url)) continue;
          final provider = (record['provider'] ?? 'API').toString();
          final name = (record['name'] ?? 'Hidden channel').toString();
          _channels.add(_AdminChannel(
            Fixture(
              id: 'global-hidden:$url',
              home: 'Hidden channel',
              away: provider,
              league: 'Globally hidden',
              kickoff: DateTime.now(),
            ),
            MatchoraChannel(name: name, url: url),
            provider,
          ));
          existing.add(url);
        }
        _hiddenWarning = null;
      });
    } catch (e) {
      if (mounted) setState(() {
        _hiddenWarning = 'Channel list is available, but saved hide settings could not be loaded. ${e.toString().replaceFirst('Exception: ', '')}';
      });
    }
  }

  Future<void> _setHidden(_AdminChannel row, bool hide) async {
    try {
      var token = _token;
      if (token == null) throw Exception('Admin session is missing. Refresh the page and try again.');

      Future<http.Response> send(String value) => http.post(
        Uri.parse('${AppConfig.feedBase}/fan/admin/channel'),
        headers: {'content-type': 'application/json', 'authorization': 'Bearer $value'},
        body: jsonEncode({
          'channel_url': row.channel.url,
          'channel_name': row.channel.name,
          'provider': row.provider,
          'action': hide ? 'hide' : 'restore',
        }),
      ).timeout(const Duration(seconds: 15));

      var response = await send(token);
      if (response.statusCode == 401) {
        token = await _createAdminSession();
        _token = token;
        response = await send(token);
      }

      final dynamic data = jsonDecode(response.body);
      if (response.statusCode != 200 || data is! Map || data['ok'] != true) {
        final detail = data is Map ? (data['error'] ?? data['message'] ?? response.body) : response.body;
        throw Exception('Could not ${hide ? 'hide' : 'restore'} channel (HTTP ${response.statusCode}): $detail');
      }
      if (!mounted) return;
      setState(() {
        if (hide) {
          _hidden.add(row.channel.url);
        } else {
          _hidden.remove(row.channel.url);
        }
        _hiddenWarning = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(hide ? 'Channel hidden globally for Deeprowss APK users.' : 'Channel restored globally.'),
      ));
      // Rebuild the source list from the authoritative server state so a
      // restored stream returns to its original match/provider group.
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.toString().replaceFirst('Exception: ', '')),
        duration: const Duration(seconds: 5),
      ));
    }
  }

  @override
  void initState() { super.initState(); _load(); }

  @override
  Widget build(BuildContext context) {
    final filtered = _channels.where((r) =>
      ('${r.fixture.title} ${r.fixture.league} ${r.channel.name}')
        .toLowerCase().contains(_query.toLowerCase())).toList();
    final grouped = <String, List<_AdminChannel>>{};
    for (final r in filtered) { grouped.putIfAbsent(r.fixture.id, () => []).add(r); }
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(
        backgroundColor: Ui.panel,
        title: const Text('Manage match channels'),
        actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh_rounded))],
      ),
      body: _loading ? const Center(child: CircularProgressIndicator())
        : _error != null ? Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Ui.text)),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Try again')),
            ]),
          ))
        : Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                style: TextStyle(color: Ui.text),
                decoration: InputDecoration(
                  hintText: 'Search matches or channels',
                  prefixIcon: const Icon(Icons.search),
                  filled: true, fillColor: Ui.card,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
              child: Text('Hide a channel globally across matches and providers. Restoring makes it available again wherever it is supplied.',
                style: TextStyle(color: Ui.muted, fontSize: 12)),
            ),
            if (_hiddenWarning != null)
              Container(
                margin: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Ui.red.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Ui.red.withValues(alpha: .35)),
                ),
                child: Row(children: [
                  Icon(Icons.warning_amber_rounded, color: Ui.redSoft, size: 19),
                  const SizedBox(width: 9),
                  Expanded(child: Text(_hiddenWarning!, style: TextStyle(color: Ui.text, fontSize: 11.5))),
                ]),
              ),
            Expanded(child: filtered.isEmpty
              ? Center(child: Text('No API channels found for the loaded fixtures.', style: TextStyle(color: Ui.muted)))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  children: grouped.entries.map((entry) {
                    final match = entry.value.first.fixture;
                    final hiddenCount = entry.value.where((r) => _hidden.contains(r.channel.url)).length;
                    return Card(
                      color: Ui.card,
                      margin: const EdgeInsets.only(bottom: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Ui.line)),
                      child: ExpansionTile(
                        initiallyExpanded: grouped.length == 1,
                        iconColor: Ui.text, collapsedIconColor: Ui.muted,
                        title: Text(match.title, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800)),
                        subtitle: Text('${entry.value.length} channels • $hiddenCount hidden', style: TextStyle(color: Ui.muted, fontSize: 12)),
                        children: entry.value.map((r) {
                          final hidden = _hidden.contains(r.channel.url);
                          return ListTile(
                            dense: true,
                            title: Text(r.channel.name, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w700)),
                            leading: Text(r.provider, style: TextStyle(color: Ui.redSoft, fontSize: 10, fontWeight: FontWeight.w900)),
                            subtitle: Text(Uri.tryParse(r.channel.url)?.host ?? '', style: TextStyle(color: Ui.muted, fontSize: 11)),
                            trailing: TextButton(
                              onPressed: () async {
                                try { await _setHidden(r, !hidden); }
                                catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); }
                              },
                              child: Text(hidden ? 'RESTORE' : 'HIDE', style: TextStyle(color: hidden ? Ui.green : Ui.red, fontWeight: FontWeight.w900)),
                            ),
                          );
                        }).toList(),
                      ),
                    );
                  }).toList(),
                )),
          ]),
    );
  }
}


class _PremiumMatchItem {
  final String key, title, provider;
  const _PremiumMatchItem(this.key, this.title, this.provider);
}

class AdminPremiumMatchesScreen extends StatefulWidget {
  const AdminPremiumMatchesScreen({super.key});
  @override
  State<AdminPremiumMatchesScreen> createState() => _AdminPremiumMatchesScreenState();
}

class _AdminPremiumMatchesScreenState extends State<AdminPremiumMatchesScreen> {
  final FeedService _feed = FeedService();
  final Map<String, bool> _enabled = {};
  List<_PremiumMatchItem> _matches = const [];
  String? _token, _error;
  bool _loading = true;
  String _query = '';

  String _norm(String value) => value.toLowerCase()
      .replaceAll(RegExp(r'\\b(?:football club|soccer club|fc|cf|afc|sc|ac|club)\\b'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  String _key(String home, String away, DateTime kickoff) {
    final teams = [_norm(home), _norm(away)]..sort();
    final day = kickoff.toUtc();
    return 'match:v1:${teams[0]}:${teams[1]}:${day.year.toString().padLeft(4, '0')}${day.month.toString().padLeft(2, '0')}${day.day.toString().padLeft(2, '0')}';
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final token = await _createAdminSession();
      await ApiEndpoints.instance.init();
      final fixtures = await _feed.loadFixtures(remote: true);
      final events = await _feed.loadMatchoraSchedule(remote: true);
      final items = <String, _PremiumMatchItem>{};
      for (final f in fixtures) {
        final key = _key(f.home, f.away, f.kickoff);
        items[key] = _PremiumMatchItem(key, f.title, f.league.isEmpty ? 'Fixtures JSON' : 'Fixtures JSON · ${f.league}');
      }
      for (final e in events) {
        final kickoff = DateTime.fromMillisecondsSinceEpoch(e.kickoff > 1000000000000 ? e.kickoff : e.kickoff * 1000, isUtc: true);
        final key = _key(e.home, e.away, kickoff);
        items.putIfAbsent(key, () => _PremiumMatchItem(key, '${e.home} vs ${e.away}', 'Matchora Live API'));
      }
      final response = await http.get(
        Uri.parse('${AppConfig.feedBase}/fan/admin/premium-matches'),
        headers: {'authorization': 'Bearer $token', 'cache-control': 'no-cache'},
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw Exception('Could not load Premium settings (HTTP ${response.statusCode}).');
      final data = jsonDecode(response.body);
      if (data is! Map || data['matches'] is! List) throw Exception('Invalid Premium settings response.');
      final saved = <String, bool>{};
      for (final row in data['matches'] as List) {
        if (row is Map) saved['${row['match_key']}'] = row['enabled'] == 1 || row['enabled'] == true;
      }
      if (!mounted) return;
      setState(() {
        _token = token;
        _matches = items.values.toList()..sort((a,b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
        _enabled..clear()..addAll(saved);
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString().replaceFirst('Exception: ', ''); _loading = false; });
    }
  }

  Future<void> _setPremium(_PremiumMatchItem item, bool enabled) async {
    final previous = _enabled[item.key] ?? false;
    setState(() => _enabled[item.key] = enabled);
    try {
      var token = _token;
      if (token == null) throw Exception('Admin session expired. Refresh and try again.');
      Future<http.Response> send(String t) => http.post(
        Uri.parse('${AppConfig.feedBase}/fan/admin/premium-match'),
        headers: {'content-type':'application/json','authorization':'Bearer $t'},
        body: jsonEncode({'match_key':item.key,'match_title':item.title,'provider':item.provider,'enabled':enabled}),
      ).timeout(const Duration(seconds: 15));
      var response = await send(token);
      if (response.statusCode == 401) {
        token = await _createAdminSession();
        _token = token;
        response = await send(token);
      }
      final data = jsonDecode(response.body);
      if (response.statusCode != 200 || data is! Map || data['ok'] != true) {
        throw Exception(data is Map ? '${data['error'] ?? 'Could not save setting.'}' : 'Could not save setting.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _enabled[item.key] = previous);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      }
    }
  }

  @override
  void initState() { super.initState(); _load(); }

  @override
  Widget build(BuildContext context) {
    final visible = _matches.where((m) => m.title.toLowerCase().contains(_query.toLowerCase())).toList();
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(backgroundColor: Ui.panel, title: const Text('Premium matches'),
        actions: [IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh_rounded))]),
      body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null
        ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Ui.text)),
            const SizedBox(height: 12), FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Try again')),
          ])))
        : Column(children: [
            Padding(padding: const EdgeInsets.all(14), child: TextField(
              onChanged: (v) => setState(() => _query = v),
              style: TextStyle(color: Ui.text),
              decoration: InputDecoration(hintText: 'Search matches', prefixIcon: const Icon(Icons.search), filled: true, fillColor: Ui.card, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none)),
            )),
            Expanded(child: RefreshIndicator(onRefresh: _load, child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
              itemCount: visible.length,
              itemBuilder: (context, index) {
                final item = visible[index];
                final active = _enabled[item.key] ?? false;
                return Container(
                  margin: const EdgeInsets.only(bottom: 9), padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(color: Ui.card, borderRadius: BorderRadius.circular(15), border: Border.all(color: Ui.line)),
                  child: Row(children: [
                    Icon(active ? Icons.lock_rounded : Icons.sports_soccer_rounded, color: active ? Ui.redSoft : Ui.muted),
                    const SizedBox(width: 11),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(item.title, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 3), Text(item.provider, style: TextStyle(color: Ui.muted, fontSize: 11)),
                    ])),
                    Switch(value: active, onChanged: (v) => _setPremium(item, v), activeColor: Ui.red),
                  ]),
                );
              },
            ))),
          ]),
    );
  }
}
