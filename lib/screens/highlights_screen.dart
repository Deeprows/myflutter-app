import 'dart:async';

import 'package:flutter/material.dart';

import '../config.dart';
import '../models/highlight.dart';
import '../models/replay.dart';
import '../models/push_target.dart';
import '../models/fan_post_link.dart';
import '../services/fan_zone_service.dart';
import '../services/feed_service.dart';
import '../services/replay_service.dart';
import '../services/api_endpoints.dart';
import '../utils/posted_at.dart';
import '../services/push_service.dart';
import '../services/support_gate.dart';
import '../services/content_sync.dart';
import '../theme/app_theme.dart';
import '../widgets/app_refresh.dart';
import '../utils/format.dart';
import '../widgets/download_button.dart';
import '../widgets/highlight_card.dart';
import '../widgets/pitch_painter.dart';
import '../widgets/replay_card.dart';
import 'player_screen.dart';
import '../utils/l10n.dart';

class HighlightsScreen extends StatefulWidget {
  const HighlightsScreen({super.key});

  @override
  State<HighlightsScreen> createState() => _HighlightsScreenState();
}

class _HighlightsScreenState extends State<HighlightsScreen> {
  List<Highlight> _official = const [];

  /// Highlight-style posts from the community Thread (a video link plus the
  /// word "highlights" or a "Team vs Team" title).
  List<Highlight> _community = const [];

  List<Highlight> get _all {
    if (_community.isEmpty) return _official;
    final seen = _official.map((h) => h.url.trim()).toSet();
    final extra = _community.where((h) => seen.add(h.url.trim())).toList();
    return newestFirst([..._official, ...extra], (h) => h.date);
  }

  bool _loading = true;
  String _query = '';
  final _search = TextEditingController();

  // ---- Matchora replays (merged with the highlights into one feed) ---------
  final _replays = ReplayService();
  final _scroll = ScrollController();
  List<Replay> _replayItems = const [];
  String? _replayNext; // cursor for the next (older) page, null = no more
  bool _replayLoading = false; // first page of the current filter
  bool _replayMore = false; // older page
  bool _replayFailed = false;
  String? _replayDate; // YYYY-MM-DD, null = newest
  String? _sport; // null = Replays tab (everything)
  Timer? _replayDebounce;
  int _replayGen = 0; // drops answers that belong to an older filter

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    ApiEndpoints.instance.changed.addListener(_onApiConfigChanged);
    _loadCommunity();
    _load().then((_) {
      if (AppConfig.highlightsUrl.isNotEmpty) _load(remote: true);
    });
    if (_replays.enabled) {
      _replayLoading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_reloadReplays(showCache: true));
      });
    }
    PushService.instance.target.addListener(_onTarget);
    ContentSync.tick.addListener(_onSync);
  }

  void _onApiConfigChanged() {
    if (!mounted) return;
    if (!_replays.enabled) {
      ++_replayGen;
      _replayDebounce?.cancel();
      setState(() {
        _replayItems = const [];
        _replayNext = null;
        _replayLoading = false;
        _replayMore = false;
        _replayFailed = false;
      });
      unawaited(_replays.clearCache());
    } else if (_replayItems.isEmpty) {
      unawaited(_reloadReplays(showCache: true));
    }
  }

  void _onSync() {
    if (_replays.enabled) unawaited(_refreshReplays());
    _loadCommunity();
    if (_loading) {
      // First load still running: try again shortly instead of skipping.
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (mounted && !_loading) _load(remote: true);
      });
      return;
    }
    _load(remote: true);
  }

  // ---- a tapped notification that points at one highlight ------------------

  void _onTarget() {
    final t = PushService.instance.target.value;
    if (t == null || t.kind != 'highlights' || _loading) return;
    if (!_openTarget(t)) _load(remote: true);
  }

  bool _openTarget(PushTarget t) {
    for (final h in _all) {
      if (h.url.trim() == t.url) {
        PushService.instance.target.value = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _open(h);
        });
        return true;
      }
    }
    return false;
  }

  void _afterLoad({required bool last}) {
    final t = PushService.instance.target.value;
    if (t == null || t.kind != 'highlights') return;
    if (!_openTarget(t) && last) PushService.instance.target.value = null;
  }

  @override
  void dispose() {
    PushService.instance.target.removeListener(_onTarget);
    ContentSync.tick.removeListener(_onSync);
    ApiEndpoints.instance.changed.removeListener(_onApiConfigChanged);
    _replayDebounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  static final _vsTitle = RegExp(r'\S+\s+vs\.?\s+\S+', caseSensitive: false);
  static final _lead = RegExp(
    r'^\W*(watch\s+)?(full\s+match\s+)?(highlights?|replay|goals?)\s*[:\-–|]\s*',
    caseSensitive: false,
  );

  /// Turns a Thread post into a highlight, or null when it is not one.
  Highlight? _fromPost(Map<String, dynamic> post) {
    if (post['is_ad'] == true || post['is_ad'] == 1) return null;
    final text = '${post['text'] ?? ''}';
    final links = fanPostLinks(text);
    if (links.isEmpty) return null;
    final lower = text.toLowerCase();
    if (!lower.contains('highlight') && !_vsTitle.hasMatch(text)) return null;
    var clean = text;
    for (final l in links) {
      clean = clean.replaceAll(l, '');
    }
    final lines = clean
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'#\w+'), '').trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return null;
    var title = lines.first.replaceFirst(_lead, '').trim();
    if (title.isEmpty) title = lines.first;
    final comp = lines.length > 1 && lines[1].length <= 40 ? lines[1] : '';
    final name = comp.isNotEmpty && !title.contains(' - ')
        ? '$title - $comp'
        : title;
    final parsed = Highlight.tryParse({'name': name, 'url': fanVideoUrl(links.first)});
    if (parsed == null) return null;
    final at = post['at'];
    return Highlight(
      name: parsed.name,
      url: parsed.url,
      date: at is num ? DateTime.fromMillisecondsSinceEpoch(at.toInt()) : null,
      home: parsed.home,
      away: parsed.away,
      competition: parsed.competition,
    );
  }

  Future<void> _loadCommunity() async {
    try {
      final results = await Future.wait([
        FanZoneService.call('posts', query: {'kind': 'all', 'scope': 'all'}),
        FanZoneService.call('posts', query: {'kind': 'video', 'scope': 'all'}),
      ].map((f) => f.then<Map<String, dynamic>?>((v) => v).catchError(
            (Object _) => null,
          )));
      final ids = <Object?>{};
      final found = <Highlight>[];
      for (final data in results) {
        if (data == null) continue;
        for (final post in FanZoneService.rows(data['posts'])) {
          if (!ids.add(post['id'])) continue;
          final h = _fromPost(post);
          if (h != null) found.add(h);
        }
      }
      if (!mounted) return;
      setState(() => _community = found);
    } catch (_) {}
  }

  Future<void> _load({bool remote = false}) async {
    final list = await feed.loadHighlights(remote: remote);
    if (!mounted) return;
    setState(() {
      _official = list;
      _loading = false;
    });
    _afterLoad(last: remote || AppConfig.highlightsUrl.isEmpty);
  }

  // ---- replays: loading ----------------------------------------------------

  static String _ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

  void _setQuery(String v) {
    setState(() => _query = v);
    if (_replays.enabled) {
      _replayDebounce?.cancel();
      _replayDebounce =
          Timer(const Duration(milliseconds: 450), _reloadReplays);
    }
  }

  /// Starts again from the newest page for the current date / search.
  Future<void> _reloadReplays({bool showCache = false}) async {
    _replayDebounce?.cancel();
    final gen = ++_replayGen;
    final q = _query.trim();
    final plain = _replayDate == null && q.isEmpty;
    setState(() {
      _replayItems = const [];
      _replayNext = null;
      _replayMore = false;
      _replayFailed = false;
      _replayLoading = true;
    });
    if (showCache && plain) {
      final cached = await _replays.cachedFirstPage();
      if (!mounted || gen != _replayGen) return;
      if (cached != null) {
        setState(() {
          _replayItems = cached.items;
          _replayNext = cached.next;
          _replayLoading = false;
        });
      }
    }
    try {
      final page = await _replays.fetch(date: _replayDate, query: q);
      if (!mounted || gen != _replayGen) return;
      setState(() {
        _replayItems = page.items;
        _replayNext = page.next;
        _replayLoading = false;
      });
    } catch (_) {
      if (!mounted || gen != _replayGen) return;
      setState(() {
        _replayLoading = false;
        _replayFailed = _replayItems.isEmpty;
      });
    }
  }

  /// Pull-to-refresh / background sync: fetches the newest page and merges it
  /// in front of what is already loaded (older pages the person scrolled
  /// through are kept). Returns false when the server could not be reached.
  Future<bool> _refreshReplays() async {
    final gen = _replayGen;
    try {
      final page =
          await _replays.fetch(date: _replayDate, query: _query.trim());
      if (!mounted || gen != _replayGen) return true;
      setState(() {
        final fresh = page.items.map((r) => r.id).toSet();
        final older = _replayItems.where((r) => !fresh.contains(r.id));
        final keepCursor = _replayItems.length > page.items.length;
        _replayItems = [...page.items, ...older];
        if (!keepCursor || _replayNext == null) _replayNext = page.next;
        _replayFailed = false;
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadMoreReplays() async {
    final cursor = _replayNext;
    if (cursor == null || _replayMore || _replayLoading) return;
    final gen = _replayGen;
    setState(() => _replayMore = true);
    try {
      final page = await _replays.fetch(
          date: _replayDate, query: _query.trim(), before: cursor);
      if (!mounted || gen != _replayGen) return;
      setState(() {
        final seen = _replayItems.map((r) => r.id).toSet();
        _replayItems = [
          ..._replayItems,
          ...page.items.where((r) => seen.add(r.id)),
        ];
        _replayNext = page.next;
        _replayMore = false;
      });
    } catch (_) {
      if (!mounted || gen != _replayGen) return;
      setState(() => _replayMore = false);
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.pixels > p.maxScrollExtent - 500) _loadMoreReplays();
  }

  Future<void> _pickReplayDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_replayDate ?? '') ?? now,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (picked == null || !mounted) return;
    _replayDate = _ymd(picked);
    _reloadReplays();
  }

  // ---- the merged, time-ordered feed ---------------------------------------

  /// Sport name used for highlight clips (they are football).
  String get _soccer {
    for (final r in _replayItems) {
      if (RegExp(r'soccer|football', caseSensitive: false).hasMatch(r.sport)) {
        return r.sport;
      }
    }
    return 'Soccer';
  }

  /// Every replay and highlight that matches the search / date, newest first
  /// (by match time). Entries without a time go last.
  List<_Entry> _baseEntries() {
    final q = _query.trim().toLowerCase();
    final soccer = _soccer;
    final usedHighlights = <Highlight>{};
    final out = <_Entry>[];
    for (final r in _replayItems) {
      final match = _all.where((h) =>
          !usedHighlights.contains(h) && _sameReplayMatch(r, h)).toList()
        ..sort((a, b) {
          final ad = a.date, bd = b.date;
          if (ad == null && bd == null) return a.url.compareTo(b.url);
          if (ad == null) return 1;
          if (bd == null) return -1;
          return ad.difference(r.kickoff).inMinutes.abs()
              .compareTo(bd.difference(r.kickoff).inMinutes.abs());
        });
      usedHighlights.addAll(match);
      out.add(_Entry.fromReplay(r, highlights: match));
    }
    for (final h in _all) {
      if (usedHighlights.contains(h)) continue;
      if (q.isNotEmpty && !h.name.toLowerCase().contains(q)) continue;
      if (_replayDate != null &&
          (h.date == null || _ymd(h.date!) != _replayDate)) {
        continue;
      }
      out.add(_Entry.fromHighlight(h, soccer));
    }
    out.sort((a, b) {
      final x = a.time, y = b.time;
      if (x == null && y == null) return a.title.compareTo(b.title);
      if (x == null) return 1;
      if (y == null) return -1;
      final c = y.compareTo(x);
      return c != 0 ? c : a.title.compareTo(b.title);
    });
    return out;
  }

  /// Sport tabs: soccer first, then the rest by size.
  List<MapEntry<String, int>> _sportTabs(List<_Entry> base) {
    final counts = <String, int>{};
    for (final e in base) {
      if (e.sport.isNotEmpty) counts[e.sport] = (counts[e.sport] ?? 0) + 1;
    }
    if (_sport != null) counts.putIfAbsent(_sport!, () => 0);
    final soccer = _soccer.toLowerCase();
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final sa = a.key.toLowerCase() == soccer ? 0 : 1;
        final sb = b.key.toLowerCase() == soccer ? 0 : 1;
        if (sa != sb) return sa - sb;
        return b.value.compareTo(a.value);
      });
    return entries.take(10).toList();
  }

  /// Day headers (a `(label, count)` record) and entries in time order.
  List<Object> _feedRows(List<_Entry> list) {
    final now = DateTime.now();
    final groups = <String, List<_Entry>>{};
    for (final e in list) {
      final key = e.time == null ? 'Earlier' : dayLabel(e.time!, now);
      groups.putIfAbsent(key, () => []).add(e);
    }
    return [
      for (final g in groups.entries) ...[
        (g.key, g.value.length),
        ...g.value,
      ],
    ];
  }

  Widget _cardFor(_Entry e, VoidCallback onTap) {
    final r = e.replay;
    final card = r != null
        ? ReplayCard(item: r, onTap: onTap)
        : HighlightCard(
            item: e.highlight!,
            style: HighlightCardStyle.wide,
            onTap: onTap,
          );
    // Small download icon in the bottom-right corner, under the play button.
    return Stack(
      children: [
        Positioned.fill(child: card),
        Positioned(
          right: 17,
          bottom: 4,
          child: DownloadButton(url: e.url, name: e.downloadName, size: 24),
        ),
      ],
    );
  }

  /// 5+ suggestions for the player: same competition first, then the same
  /// sport, then anything else (each group newest first).
  List<PlayerRelated> _relatedFor(_Entry current) {
    final pool = _baseEntries().where((e) => e.url != current.url).toList();
    final comp = current.league.toLowerCase();
    final sport = current.sport.toLowerCase();
    int rank(_Entry e) {
      if (comp.isNotEmpty && e.league.toLowerCase() == comp) return 0;
      if (sport.isNotEmpty && e.sport.toLowerCase() == sport) return 1;
      return 2;
    }

    final ordered = [
      for (var r = 0; r < 3; r++) ...pool.where((e) => rank(e) == r),
    ].take(12);
    return [
      for (final e in ordered)
        PlayerRelated(
          title: e.title,
          subtitle: e.subtitle,
          url: e.url,
          card: (onTap) => _cardFor(e, onTap),
        ),
    ];
  }

  void _openEntry(_Entry e) {
    SupportGate.guard(context, () {
      if (mounted) _openEntryAfterGate(e);
    });
  }

  Future<void> _openEntryAfterGate(_Entry e) async {
      if (!mounted) return;
      final shorts = e.shortHighlights;
      if (e.replay != null && shorts.isNotEmpty) {
        final choice = await showModalBottomSheet<int>(
          context: context,
          backgroundColor: Ui.card,
          isScrollControlled: true,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          builder: (sheetContext) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.title, style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 6),
                  Text('Choose video'.tr,
                    style: TextStyle(color: Ui.muted, fontSize: 13)),
                  const SizedBox(height: 16),
                  _ReplayChoice(
                    icon: Icons.movie_creation_outlined,
                    title: 'Full Match'.tr,
                    subtitle: e.replay!.lengthLabel.isEmpty
                        ? 'Complete match replay'.tr
                        : e.replay!.lengthLabel,
                    onTap: () => Navigator.pop(sheetContext, -1),
                  ),
                  const SizedBox(height: 10),
                  for (var i = 0; i < shorts.length; i++) ...[
                    _ReplayChoice(
                      icon: Icons.flash_on_rounded,
                      title: 'Highlights ${i + 1}'.tr,
                      subtitle: shorts[i].competition ??
                          (i == 0 ? 'Short highlights' : 'Additional highlights'),
                      onTap: () => Navigator.pop(sheetContext, i),
                    ),
                    if (i != shorts.length - 1) const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
          ),
        );
        if (!mounted || choice == null) return;
        if (choice < 0) {
          _playEntry(e, url: e.replay!.embedUrl, subtitle: e.subtitle);
        } else {
          final selected = shorts[choice];
          _playEntry(e, url: selected.url,
              subtitle: selected.competition ?? 'Short highlights');
        }
        return;
      }
      _playEntry(e, url: e.url, subtitle: e.subtitle);
  }

  void _playEntry(_Entry e, {required String url, required String subtitle}) {
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PlayerScreen(
        title: e.title,
        subtitle: subtitle,
        url: url,
        related: _relatedFor(e),
      ),
    ));
  }

  void _open(Highlight h) => _openEntry(_Entry.fromHighlight(h, _soccer));

  Widget _message(IconData icon, String text, {VoidCallback? retry, String? retryLabel}) =>
      Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 44, color: Ui.dim),
          const SizedBox(height: 10),
          Text(
            text,
            style: TextStyle(
              color: Ui.muted,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (retry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(
                onPressed: retry, child: Text((retryLabel ?? 'Try again').tr)),
          ],
        ],
      );

  void _clearFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _sport = null;
    });
    _replayDate = null;
    if (_replays.enabled) _reloadReplays();
  }

  List<Widget> _feedSlivers(List<_Entry> list) {
    if ((_loading || _replayLoading) && list.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(
              children: [
                for (var i = 0; i < 6; i++)
                  Container(
                    height: 96,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Ui.card,
                      borderRadius: BorderRadius.circular(Ui.radius),
                      border: Border.all(color: Ui.line),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ];
    }
    if (list.isEmpty) {
      final filtered = _query.isNotEmpty || _replayDate != null || _sport != null;
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _replayFailed
              ? _message(
                  Icons.cloud_off_rounded,
                  'Could not load replays'.tr,
                  retry: _reloadReplays,
                )
              : _message(
                  Icons.search_off_rounded,
                  'No replays found'.tr,
                  retry: filtered ? _clearFilters : null,
                  retryLabel: 'Clear filters',
                ),
        ),
      ];
    }
    final rows = _feedRows(list);
    return [
      SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, i) {
            final e = rows[i];
            if (e is _Entry) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: SizedBox(
                  height: 96,
                  child: _cardFor(e, () => _openEntry(e)),
                ),
              );
            }
            final h = e as (String, int);
            return _dayHeader(h.$1, h.$2);
          },
          childCount: rows.length,
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Center(
            child: _replayMore
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : _replayNext != null
                    ? TextButton(
                        onPressed: _loadMoreReplays,
                        child: Text('Load older replays'.tr),
                      )
                    : const SizedBox.shrink(),
          ),
        ),
      ),
    ];
  }

  Widget _dayHeader(String label, int count) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
      child: Row(
        children: [
          Container(
            width: 4,
            height: 14,
            decoration: BoxDecoration(
              color: Ui.red,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                color: Ui.muted,
                fontSize: 12,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
            ),
          ),
          Text(
            '$count',
            style: TextStyle(
              color: Ui.dim,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundButton(IconData icon, String tip, VoidCallback onTap) =>
      Tooltip(
        message: tip,
        child: Material(
          color: Ui.card,
          shape: CircleBorder(side: BorderSide(color: Ui.line)),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Icon(icon, size: 20),
            ),
          ),
        ),
      );

  Widget _header(double top, int count) {
    final canPop = Navigator.of(context).canPop();
    return Container(
      padding: EdgeInsets.fromLTRB(16, top + 10, 16, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Ui.red.withValues(alpha: .20), Ui.bg],
        ),
      ),
      child: Stack(
        children: [
          const Positioned.fill(child: CustomPaint(painter: PitchPainter())),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (canPop) ...[
                    _roundButton(
                      Icons.arrow_back_rounded,
                      'Back',
                      () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Football Highlights'.tr,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 24,
                            height: 1.1,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          (_loading || _replayLoading) && count == 0
                              ? 'Loading…'
                              : '$count replays and highlights',
                          style: TextStyle(
                            color: Ui.muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _search,
                onChanged: _setQuery,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search teams or competitions'.tr,
                  hintStyle: TextStyle(color: Ui.dim),
                  prefixIcon: Icon(Icons.search_rounded, color: Ui.muted),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _search.clear();
                            _setQuery('');
                          },
                        ),
                  filled: true,
                  fillColor: Ui.card,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Ui.line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Ui.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: Ui.red.withValues(alpha: .7)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final base = _baseEntries();
    final sports = _sportTabs(base);
    final list = _sport == null
        ? base
        : base.where((e) => e.sport == _sport).toList();
    final mq = MediaQuery.of(context);

    // A Scaffold gives the page its Material text style (without it the text
    // is drawn with the yellow debug underline) and a SnackBar host.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AppRefresh(
        onRefresh: () async {
          unawaited(_loadCommunity());
          await _load(remote: true);
          final okFeed = !feed.lastRemoteFailed;
          final okReplays = _replays.enabled ? await _refreshReplays() : true;
          return okFeed && okReplays;
        },
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _header(mq.padding.top, list.length)),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  children: [
                    _Pill(
                      'Replays'.tr,
                      _sport == null,
                      () => setState(() => _sport = null),
                      count: base.length,
                    ),
                    for (final sp in sports)
                      _Pill(
                        sp.key,
                        _sport == sp.key,
                        () => setState(() => _sport = sp.key),
                        count: sp.value,
                      ),
                    _Pill(
                      _replayDate == null
                          ? 'Pick a date'.tr
                          : shortDate(DateTime.parse(_replayDate!)),
                      _replayDate != null,
                      _pickReplayDate,
                    ),
                    if (_replayDate != null)
                      _Pill('Newest'.tr, false, () {
                        _replayDate = null;
                        _reloadReplays();
                        setState(() {});
                      }),
                  ],
                ),
              ),
            ),
            ..._feedSlivers(list),
            SliverToBoxAdapter(child: SizedBox(height: 24 + mq.padding.bottom)),
          ],
        ),
      ),
    );
  }
}

String _matchTeamKey(String value) {
  var key = value.toLowerCase().replaceAll('&', 'and');
  key = key.replaceAll(RegExp(r'\d+'), '');
  key = key.replaceAll(RegExp(r'\b(fc|cf|afc|sc|club)\b'), '');
  key = key.replaceAll(RegExp(r'[^a-z0-9]'), '');
  const aliases = <String, String>{
    'manutd': 'manchesterunited',
    'manunited': 'manchesterunited',
    'manchesterutd': 'manchesterunited',
    'spurs': 'tottenhamhotspur',
    'tottenham': 'tottenhamhotspur',
    'wolves': 'wolverhamptonwanderers',
    'westham': 'westhamunited',
    'brightonandhovealbion': 'brighton',
    'newcastle': 'newcastleunited',
    'athleticbilbao': 'athleticclub',
    'inter': 'intermilan',
    'internazionale': 'intermilan',
    'psg': 'parissaintgermain',
  };
  return aliases[key] ?? key;
}

bool _sameReplayMatch(Replay replay, Highlight highlight) {
  final rh = _matchTeamKey(replay.home);
  final ra = _matchTeamKey(replay.away);
  final hh = _matchTeamKey(highlight.home);
  final ha = _matchTeamKey(highlight.away);
  if (rh.isEmpty || ra.isEmpty || hh.isEmpty || ha.isEmpty) return false;
  final teamsMatch = (rh == hh && ra == ha) || (rh == ha && ra == hh);
  if (!teamsMatch) return false;
  final date = highlight.date;
  if (date == null) return true;
  return date.difference(replay.kickoff).inHours.abs() <= 36;
}

/// One row of the merged feed: a full replay, optionally paired with
/// its short highlight, or a standalone highlight clip.
class _Entry {
  final Replay? replay;
  final Highlight? highlight;
  final List<Highlight> shortHighlights;
  final String sport;
  const _Entry._(this.replay, this.highlight, this.shortHighlights, this.sport);

  _Entry.fromReplay(Replay r, {List<Highlight> highlights = const []})
      : this._(r, null, highlights, r.sport);
  _Entry.fromHighlight(Highlight h, String sport)
      : this._(null, h, const [], sport);

  DateTime? get time => replay?.kickoff ?? highlight?.date;
  String get title => replay?.title ?? highlight!.title;
  String get url => replay?.embedUrl ?? highlight!.url;
  /// File name for a saved copy: "Team vs Team - 2026-12-01".
  String get downloadName {
    final d = time;
    if (d == null) return title;
    return '$title - ${d.year}-${two(d.month)}-${two(d.day)}';
  }

  String get league => replay?.league ?? highlight?.competition ?? '';

  String get subtitle {
    final r = replay;
    if (r != null) {
      return [
        'Replay',
        if (r.league.isNotEmpty) r.league,
        longDate(r.kickoff),
      ].join(' · ');
    }
    final h = highlight!;
    return [
      'Highlights',
      if (h.competition != null) h.competition!,
      if (h.date != null) longDate(h.date!),
    ].join(' · ');
  }
}

class _ReplayChoice extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _ReplayChoice({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Ui.bg,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Ui.red.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: Ui.red),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(
                  fontWeight: FontWeight.w900, fontSize: 15)),
                const SizedBox(height: 3),
                Text(subtitle, style: TextStyle(
                  color: Ui.muted, fontSize: 12)),
              ],
            )),
            const Icon(Icons.chevron_right_rounded),
          ],
        ),
      ),
    ),
  );
}

class _Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  const _Pill(this.label, this.selected, this.onTap, {this.count});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Ui.palette.onAccent : Ui.muted;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: selected ? Ui.red : Ui.card,
        borderRadius: BorderRadius.circular(99),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(99),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(99),
              border: Border.all(
                color: selected ? Colors.transparent : Ui.line,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: fg,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: fg.withValues(alpha: .65),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
