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
import '../utils/posted_at.dart';
import '../services/push_service.dart';
import '../services/support_gate.dart';
import '../services/content_sync.dart';
import '../theme/app_theme.dart';
import '../widgets/app_refresh.dart';
import '../utils/format.dart';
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
  String? _comp;
  bool _listMode = false;
  final _search = TextEditingController();

  // ---- Matchora replays ----------------------------------------------------
  final _replays = ReplayService();
  final _scroll = ScrollController();
  bool _replayMode = false;
  List<Replay> _replayItems = const [];
  String? _replayNext; // cursor for the next (older) page, null = no more
  bool _replayLoading = false; // first page of the current filter
  bool _replayMore = false; // older page
  bool _replayFailed = false;
  String? _replayDate; // YYYY-MM-DD, null = newest
  String? _replaySport; // client-side filter on the loaded replays
  Timer? _replayDebounce;
  int _replayGen = 0; // drops answers that belong to an older filter

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadCommunity();
    _load().then((_) {
      if (AppConfig.highlightsUrl.isNotEmpty) _load(remote: true);
    });
    PushService.instance.target.addListener(_onTarget);
    ContentSync.tick.addListener(_onSync);
  }

  void _onSync() {
    if (_replayMode) unawaited(_refreshReplays());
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

  List<MapEntry<String, int>> get _competitions {
    final counts = <String, int>{};
    for (final h in _all) {
      final c = h.competition;
      if (c != null) counts[c] = (counts[c] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(8).toList();
  }

  // ---- replays: loading ----------------------------------------------------

  static String _ymd(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

  List<Replay> get _visibleReplays => _replaySport == null
      ? _replayItems
      : _replayItems.where((r) => r.sport == _replaySport).toList();

  List<MapEntry<String, int>> get _replaySports {
    final counts = <String, int>{};
    for (final r in _replayItems) {
      if (r.sport.isNotEmpty) counts[r.sport] = (counts[r.sport] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(8).toList();
  }

  void _setQuery(String v) {
    setState(() => _query = v);
    if (_replayMode) {
      _replayDebounce?.cancel();
      _replayDebounce =
          Timer(const Duration(milliseconds: 450), _reloadReplays);
    }
  }

  void _setReplayMode(bool on) {
    if (_replayMode == on) return;
    setState(() => _replayMode = on);
    if (!on) return;
    if (_replayItems.isEmpty) {
      unawaited(_reloadReplays(showCache: true));
    } else {
      unawaited(_refreshReplays());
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
      _replaySport = null;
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
    if (!_replayMode || !_scroll.hasClients) return;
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

  void _openReplay(Replay r) {
    SupportGate.guard(context, () {
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          title: r.title,
          subtitle: [
            'Replay',
            if (r.league.isNotEmpty) r.league,
            longDate(r.kickoff),
          ].join(' · '),
          url: r.embedUrl,
        ),
      ));
    });
  }

  /// Day headers (a `(label, count)` record) and replays, newest first.
  List<Object> _replayEntries(List<Replay> list) {
    final now = DateTime.now();
    final groups = <String, List<Replay>>{};
    for (final r in list) {
      groups.putIfAbsent(dayLabel(r.kickoff, now), () => []).add(r);
    }
    return [
      for (final e in groups.entries) ...[
        (e.key, e.value.length),
        ...e.value,
      ],
    ];
  }

  Widget _replayMessage(IconData icon, String text, {VoidCallback? retry}) =>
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
            OutlinedButton(onPressed: retry, child: Text('Try again'.tr)),
          ],
        ],
      );

  List<Widget> _replaySlivers() {
    final list = _visibleReplays;
    if (_replayLoading && list.isEmpty) {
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
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _replayFailed
              ? _replayMessage(
                  Icons.cloud_off_rounded,
                  'Could not load replays'.tr,
                  retry: _reloadReplays,
                )
              : _replayMessage(
                  Icons.search_off_rounded,
                  'No replays found'.tr,
                  retry: _replayDate != null || _query.isNotEmpty
                      ? () {
                          _search.clear();
                          _query = '';
                          _replayDate = null;
                          _reloadReplays();
                        }
                      : null,
                ),
        ),
      ];
    }
    final entries = _replayEntries(list);
    return [
      SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, i) {
            final e = entries[i];
            if (e is Replay) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: SizedBox(
                  height: 96,
                  child: ReplayCard(item: e, onTap: () => _openReplay(e)),
                ),
              );
            }
            final h = e as (String, int);
            return _dayHeader(h.$1, h.$2);
          },
          childCount: entries.length,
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

  void _open(Highlight h) {
    SupportGate.guard(context, () {
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          title: h.title,
          subtitle: [
            'Highlights',
            if (h.competition != null) h.competition!,
            if (h.date != null) longDate(h.date!),
          ].join(' · '),
          url: h.url,
        ),
      ));
    });
  }

  /// Lays the filtered highlights out as: a featured banner for the newest
  /// one, then one section per day. Inside a day, an odd leftover becomes a
  /// full-width row and the rest sit two per line, so no half-empty rows.
  List<_Row> _rows(List<Highlight> filtered, bool featured) {
    final rows = <_Row>[];
    var rest = filtered;
    if (featured && filtered.isNotEmpty) {
      rows.add(_Row.hero(filtered.first));
      rest = filtered.sublist(1);
    }
    final now = DateTime.now();
    final groups = <String, List<Highlight>>{};
    for (final h in rest) {
      final key = h.date == null ? 'Earlier' : dayLabel(h.date!, now);
      groups.putIfAbsent(key, () => []).add(h);
    }
    for (final e in groups.entries) {
      rows.add(_Row.header(e.key, e.value.length));
      final items = e.value;
      if (_listMode) {
        for (final h in items) {
          rows.add(_Row.wide(h));
        }
        continue;
      }
      var i = 0;
      if (items.length.isOdd) {
        rows.add(_Row.wide(items.first));
        i = 1;
      }
      for (; i < items.length; i += 2) {
        rows.add(_Row.pair(items[i], items[i + 1]));
      }
    }
    return rows;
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

  Widget _buildRow(_Row r) {
    switch (r.kind) {
      case _RowKind.header:
        return _dayHeader(r.label, r.count);
      case _RowKind.hero:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
          child: SizedBox(
            height: 210,
            child: HighlightCard(
              item: r.items.first,
              style: HighlightCardStyle.hero,
              onTap: () => _open(r.items.first),
            ),
          ),
        );
      case _RowKind.wide:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SizedBox(
            height: 96,
            child: HighlightCard(
              item: r.items.first,
              style: HighlightCardStyle.wide,
              onTap: () => _open(r.items.first),
            ),
          ),
        );
      case _RowKind.pair:
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: SizedBox(
            height: 196,
            child: Row(
              children: [
                for (var i = 0; i < r.items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: HighlightCard(
                      item: r.items[i],
                      onTap: () => _open(r.items[i]),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
    }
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

  Widget _header(double top) {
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
                          _replayMode
                              ? (_replayLoading && _replayItems.isEmpty
                                  ? 'Loading…'
                                  : '${_visibleReplays.length} full-match replays')
                              : _loading
                                  ? 'Loading…'
                                  : '${_all.length} match replays and goals',
                          style: TextStyle(
                            color: Ui.muted,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _roundButton(
                    _listMode
                        ? Icons.grid_view_rounded
                        : Icons.view_agenda_outlined,
                    _listMode ? 'Grid view' : 'List view',
                    () => setState(() => _listMode = !_listMode),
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

  Widget _skeleton() {
    Widget block(double h) => Expanded(
          child: Container(
            height: h,
            decoration: BoxDecoration(
              color: Ui.card,
              borderRadius: BorderRadius.circular(Ui.radius),
              border: Border.all(color: Ui.line),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        children: [
          Row(children: [block(210)]),
          const SizedBox(height: 14),
          Row(children: [block(196), const SizedBox(width: 10), block(196)]),
          const SizedBox(height: 10),
          Row(children: [block(196), const SizedBox(width: 10), block(196)]),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final filtered = _all.where((h) {
      if (_comp != null && h.competition != _comp) return false;
      return q.isEmpty || h.name.toLowerCase().contains(q);
    }).toList();
    final rows = _rows(filtered, q.isEmpty);
    final mq = MediaQuery.of(context);

    // A Scaffold gives the page its Material text style (without it the text
    // is drawn with the yellow debug underline) and a SnackBar host.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AppRefresh(
        onRefresh: () async {
          if (_replayMode) return _refreshReplays();
          unawaited(_loadCommunity());
          await _load(remote: true);
          return !feed.lastRemoteFailed;
        },
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(child: _header(mq.padding.top)),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  children: [
                    _Pill(
                      'All'.tr,
                      !_replayMode && _comp == null,
                      () {
                        _setReplayMode(false);
                        setState(() => _comp = null);
                      },
                      count: _all.length,
                    ),
                    if (_replays.enabled)
                      _Pill(
                        'Replays'.tr,
                        _replayMode,
                        () => _setReplayMode(true),
                      ),
                    if (!_replayMode)
                      ...[
                        for (final c in _competitions)
                          _Pill(
                            c.key,
                            _comp == c.key,
                            () {
                              _setReplayMode(false);
                              setState(() => _comp = c.key);
                            },
                            count: c.value,
                          ),
                      ]
                    else ...[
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
                        }),
                      for (final sp in _replaySports)
                        _Pill(
                          sp.key,
                          _replaySport == sp.key,
                          () => setState(() => _replaySport =
                              _replaySport == sp.key ? null : sp.key),
                          count: sp.value,
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (_replayMode)
              ..._replaySlivers()
            else ...[
            if (_loading)
              SliverToBoxAdapter(child: _skeleton())
            else if (filtered.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.search_off_rounded, size: 44, color: Ui.dim),
                    const SizedBox(height: 10),
                    Text(
                      'No highlights found'.tr,
                      style: TextStyle(
                        color: Ui.muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_query.isNotEmpty || _comp != null) ...[
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () {
                          _search.clear();
                          setState(() {
                            _query = '';
                            _comp = null;
                          });
                        },
                        child: Text('Clear filters'.tr),
                      ),
                    ],
                  ],
                ),
              )
            else
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _buildRow(rows[i]),
                  childCount: rows.length,
                ),
              ),
            ],
            SliverToBoxAdapter(child: SizedBox(height: 24 + mq.padding.bottom)),
          ],
        ),
      ),
    );
  }
}

enum _RowKind { header, hero, wide, pair }

/// One line of the feed: a day header, the featured banner, a full-width
/// card, or two half-width cards side by side.
class _Row {
  final _RowKind kind;
  final String label;
  final int count;
  final List<Highlight> items;
  const _Row.header(this.label, this.count)
      : kind = _RowKind.header,
        items = const [];
  _Row.hero(Highlight h)
      : kind = _RowKind.hero,
        label = '',
        count = 1,
        items = [h];
  _Row.wide(Highlight h)
      : kind = _RowKind.wide,
        label = '',
        count = 1,
        items = [h];
  _Row.pair(Highlight a, Highlight b)
      : kind = _RowKind.pair,
        label = '',
        count = 2,
        items = [a, b];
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
