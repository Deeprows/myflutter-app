import 'dart:convert' show HtmlEscape, HtmlEscapeMode, utf8;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show Factory, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/gestures.dart' show EagerGestureRecognizer, OneSequenceGestureRecognizer;
import '../services/pip_service.dart';
import '../services/geckoview_service.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../config.dart';
import '../models/movie.dart';
import '../models/basketball_game.dart';
import '../models/fixture.dart';
import '../models/matchora_event.dart';
import '../models/movie_info.dart';
import '../services/ad_shield.dart';
import '../services/dailymotion_check.dart';
import '../services/background_playback.dart';
import '../services/movie_library.dart';
import '../services/partner_browser.dart';
import '../services/player_html.dart';
import '../services/settings_service.dart';
import '../services/stream_resolver.dart';
import '../services/feed_service.dart';
import '../services/tmdb_service.dart';
import '../theme/app_theme.dart';
import '../theme/theme_watermark.dart';
import '../widgets/cast_button.dart';
import '../widgets/live_dot.dart';
import '../widgets/match_chat.dart';
import '../services/remote_config.dart';
import '../services/support_gate.dart';
import '../widgets/movie_card.dart' show MoviePoster;
import '../widgets/movie_info_panel.dart';
import '../widgets/stream_loading_overlay.dart';
import '../utils/premium_gate.dart';
import 'trailer_player_screen.dart';
import 'browser_screen.dart' show siteOf;

/// One suggestion shown under the player ("more to watch"). [card] draws the
/// tile (the player gives it the tap handler); [url] is what plays when the
/// tile is tapped.
class PlayerRelated {
  final String title;
  final String? subtitle;
  final String? homeLogo;
  final String? awayLogo;
  final String url;
  final Widget Function(VoidCallback onTap) card;
  final VoidCallback? onOpen;
  const PlayerRelated({
    required this.title,
    required this.url,
    required this.card,
    this.subtitle,
    this.onOpen,
  });
}

/// One selectable URL variant belonging to a channel.
class PlayerStreamSource {
  final String url;
  final String? referer;
  final String? userAgent;
  const PlayerStreamSource(this.url, {this.referer, this.userAgent});
}

/// WebView based player. Plays:
///  * m3u8 (hls.js), mpd (dash.js) and direct video files through a built-in
///    HTML5 player page,
///  * anything else (embed pages, iframes, player links) as a normal web page.
class PlayerScreen extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String url;
  final String? altUrl;

  /// 3rd and 4th stream sources (the player then shows Switch 1/4 and
  /// a numbered picker).
  final List<String> moreUrls;
  /// Additional channel feeds (Matchora, IPTV Nexus and the user's own list).
  final List<PlayerStreamSource> extraStreams;
  final bool isLive;

  /// Optional per-stream headers (IPTV Nexus). The referer becomes the
  /// player page origin; the user agent replaces the default one.
  final String? referer;
  final String? userAgent;
  final String? altReferer;
  final String? altUserAgent;

  /// Set for football matches ("Home vs Away"): the stream page then shows
  /// the compact controls and the live chat instead of the info panel.
  final String? chatMatch;
  final bool matchPlayer;

  /// Event-specific Matchora feeds and manually configured fixture streams.
  final List<MatchoraChannel> matchoraChannels;
  final List<ManualMatchStream> manualStreams;

  /// Set for movies and series: the page then shows slim controls and the
  /// TMDB details (overview, cast, ...) instead of the stream help box.
  final Movie? movie;

  /// Related content listed under the player (replays and highlights).
  final List<PlayerRelated> related;

  const PlayerScreen({
    super.key,
    required this.title,
    required this.url,
    this.subtitle,
    this.homeLogo,
    this.awayLogo,
    this.altUrl,
    this.moreUrls = const [],
    this.extraStreams = const [],
    this.referer,
    this.userAgent,
    this.altReferer,
    this.altUserAgent,
    this.isLive = false,
    this.chatMatch,
    this.matchPlayer = false,
    this.matchoraChannels = const [],
    this.manualStreams = const [],
    this.movie,
    this.related = const [],
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  late final WebViewController _wc;
  final GlobalKey _videoKey = GlobalKey();

  String _displayChannelName(String value) {
    var name = value.trim();
    final providerPrefix = RegExp(
      r'^\s*(?:(?:abisnews|sportsguru)\s*[·|:–—-]*\s*)+',
      caseSensitive: false,
    );
    name = name.replaceFirst(providerPrefix, '').trim();
    return name.isEmpty ? 'Alternative channel' : name;
  }

  late final List<({String url, String? ref, String? ua, String name})> _entries = () {
    final out = <({String url, String? ref, String? ua, String name})>[
      (url: widget.url, ref: widget.referer, ua: widget.userAgent, name: 'Main stream'),
    ];
    void add(String? u, {String? ref, String? ua, String? name}) {
      final t = (u ?? '').trim();
      if (t.isEmpty || out.any((e) => e.url.trim() == t)) return;
      final host = Uri.tryParse(t)?.host.replaceFirst('www.', '') ?? '';
      out.add((url: u!, ref: ref, ua: ua, name: _displayChannelName((name ?? (host.isEmpty ? 'Alternative channel' : host)).trim())));
    }

    add(widget.altUrl, ref: widget.altReferer, ua: widget.altUserAgent, name: 'Stream 2');
    for (var i = 0; i < widget.moreUrls.length; i++) {
      add(widget.moreUrls[i], name: 'Stream ' + (i + 3).toString());
    }
    for (final source in widget.extraStreams) {
      add(source.url, ref: source.referer, ua: source.userAgent);
    }
    for (final channel in widget.matchoraChannels) {
      add(channel.url, ref: channel.referer ?? 'https://matchora.pro/', name: channel.name);
    }
    for (final stream in widget.manualStreams) {
      add(stream.url, name: stream.name);
    }
    return out;
  }();
  late final List<String> _sources = [for (final e in _entries) e.url];
  bool _isFlyEmbedSource(int i) {
    if (i < 0 || i >= _entries.length) return false;
    final url = _entries[i].url.toLowerCase();
    final referer = (_entries[i].ref ?? '').toLowerCase();
    final name = _entries[i].name.toLowerCase();
    return url.contains('flyembed') ||
        referer.contains('flyembed') ||
        name.contains('flyembed');
  }

  String _sourceName(int i) {
    if (_isFlyEmbedSource(i)) {
      var number = 0;
      for (var n = 0; n <= i; n++) {
        if (_isFlyEmbedSource(n)) number++;
      }
      return 'Channel $number';
    }
    return _displayChannelName(_entries[i].name);
  }

  String _sourceLogoUrl(int i) {
    // Matchora is a feed/provider, not the broadcaster. Its brand must never
    // be exposed on public alternative-stream cards. The tray uses our logo.
    if (_isMatchoraSource(i)) return '';
    final name = _sourceName(i).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    // Prefer the broadcaster's own brand domain over the streaming host:
    // stream URLs often point to generic embed providers, not channel logos.
    const brandDomains = <String, String>{
      'persiana sports': 'persiana.tv',
      'persiana sports 3': 'persiana.tv',
      'play sports': 'playsports.be',
      'play sports 4': 'playsports.be',
      'sky sport': 'skysports.com',
      'sky sports': 'skysports.com',
      'sky sport a': 'skysports.com',
      'sony sports': 'sonysports.com',
      'sony sports network': 'sonysports.com',
      'ten 1': 'ten.com.au',
      'arena sport': 'arenasport.tv',
      'bein sports': 'beinsports.com',
      'super sport': 'supersport.com',
      'supersport': 'supersport.com',
      'itv': 'itv.com',
      'espn': 'espn.com',
      'fox sports': 'foxsports.com',
      'tnt sports': 'tntsports.co.uk',
    };
    String? brand;
    for (final entry in brandDomains.entries) {
      if (name == entry.key || name.startsWith('${entry.key} ')) {
        brand = entry.value;
        break;
      }
    }
    final host = brand ?? (Uri.tryParse(_sources[i])?.host.replaceFirst('www.', '') ?? '');
    return host.isEmpty ? '' : 'https://www.google.com/s2/favicons?domain=$host&sz=128';
  }
  late final List<String?> _referers = [for (final e in _entries) e.ref];
  late final List<String?> _agents = [for (final e in _entries) e.ua];
  int _srcIdx = 0;
  final Set<int> _failedSourceIndices = <int>{};
  bool _showAllRelated = false;
  bool _relatedMatchesLoading = false;
  List<Fixture> _relatedFootballMatches = const [];
  List<BasketballGame> _relatedBasketballMatches = const [];

  /// Second attempt for a stream the page could not play: the player page is
  /// loaded as if it came from the stream's own site. That needs no CORS
  /// permission and sends the site's own Referer (what hotlink protection
  /// expects), so links that only fail under the app domain still play.
  /// Attempt chain for the built-in player: 0 = app player origin,
  /// 1 = same origin but no Referer sent, 2 = the stream's own origin.
  int _attempt = 0;

  /// How an embed page (iframe / .php player page) is opened:
  /// 0 = "clean embed": the app downloads the embed page itself, removes ad
  ///     networks from it and shows it as the top page, so the ad shield can
  ///     see (and remove) the ad cards it draws. Falls back to 1 if the page
  ///     can't be fetched.
  /// 1 = inside an iframe on a page that presents itself as the player
  ///     origin (your site, so hosts that only allow your domain accept it),
  /// 2 = iframe on the alternative page origin,
  /// 3 = opened directly with the player origin as Referer,
  /// 4 = opened directly with no Referer. Reload tries the next one.
  static const _modeCount = 5;
  int _embedMode = AppConfig.cleanEmbedFirst ? 0 : 1;

  String _embedBase(String url, String origin) => url.toLowerCase().startsWith('http://')
      ? origin.replaceFirst('https://', 'http://')
      : origin;

  /// Automatically moves to the next untried source after a confirmed
  /// playback failure. It never loops back to a source that already failed.
  void _failoverToNextSource() {
    if (!mounted) return;
    _failedSourceIndices.add(_srcIdx);
    for (var i = 0; i < _sources.length; i++) {
      if (_failedSourceIndices.contains(i)) continue;
      setState(() {
        _srcIdx = i;
        _error = false;
        _streamReady = false;
        _pageLoading = true;
        _waitingForEmbedFrame = false;
      });
      _attempt = 0;
      _embedMode = AppConfig.cleanEmbedFirst ? 0 : 1;
      _start();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 2),
          content: Text('Trying alternative stream ${i + 1}/${_sources.length}…'),
        ),
      );
      return;
    }
    setState(() {
      _error = true;
      _pageLoading = false;
      _streamReady = false;
    });
  }

  void _reload() {
    _failedSourceIndices.remove(_srcIdx);
    if (_stream.kind == StreamKind.embed) {
      if (_isMatchoraSource(_srcIdx)) {
        // Matchora channel URLs must stay embedded. Opening the channel URL
        // directly (modes 4/5) can show Matchora's "Watch free at matchora"
        // landing/branding page instead of retrying the selected stream.
        // Retry only through the two iframe origins; never use direct mode.
        _embedMode = _embedMode == 1 ? 2 : 1;
      } else {
        _embedMode = (_embedMode + 1) % _modeCount;
      }
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text('Reloading (method ${_embedMode + 1}/$_modeCount)'),
      ));
    }
    _start();
  }

  bool get _ownOrigin => _attempt >= 2;

  /// Kinds found by [StreamResolver.sniff] for links without a file extension.
  final Map<String, StreamKind?> _sniffed = {};

  String _streamOrigin(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return AppConfig.playerOrigin;
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}/';
  }

  /// Page origin for the built-in player. Uses the stream's own referer when
  /// it has one. Plain http:// streams get an http:// origin, because a
  /// WebView blocks http requests made from an https page (mixed content).
  String _playerBase(String streamUrl) {
    final ref = (_referers[_srcIdx] ?? '').trim();
    if (ref.startsWith('http://') || ref.startsWith('https://')) return ref;
    if (streamUrl.toLowerCase().startsWith('http://')) {
      return AppConfig.playerOrigin.replaceFirst('https://', 'http://');
    }
    return AppConfig.playerOrigin;
  }

  bool _error = false;
  bool _geckoFallbackAttempted = false;
  bool _openingGeckoView = false;
  bool _usingGeckoView = false;
  bool _settled = false;
  bool _pageLoading = true;
  bool _waitingForEmbedFrame = false;
  bool _streamReady = false;
  bool _landscape = false;
  bool _showLandscapeStreamPicker = true;
  int _landscapePickerEpoch = 0;

  void _revealLandscapeStreamPicker() {
    if (!_landscape || _sources.length < 2 || !mounted) return;
    ++_landscapePickerEpoch;
    // Show the alternative-channel tray over the playing video.
    // Revealing or interacting with the tray must never pause playback.
    if (!_showLandscapeStreamPicker) {
      setState(() => _showLandscapeStreamPicker = true);
    }
  }

  void _dismissLandscapeStreamPicker({bool resume = false}) {
    ++_landscapePickerEpoch;
    if (mounted && _showLandscapeStreamPicker) {
      setState(() => _showLandscapeStreamPicker = false);
    }
    if (resume) _wc.runJavaScript(_videosJs('v.play()')).catchError((_) {});
  }

  void _resetLandscapeStreamPicker() {
    ++_landscapePickerEpoch;
    _showLandscapeStreamPicker = true;
  }
  String _initialHost = '';

  // Pop-up / redirect blocking. Cross-site hops are only trusted during the
  // first load (short links, embed redirects); after that, the page may not
  // send the player to another website by itself.
  DateTime _startedAt = DateTime.now();
  final Set<String> _allowedSites = {};
  static const _gateWindow = Duration(seconds: 5);
  bool _pipEnabled = false;

  MovieInfo? _info; // TMDB details of a movie page
  bool _infoLoading = false;
  Future<TmdbTrailer?>? _trailerFuture;

  Widget? _fullscreenWidget;
  VoidCallback? _fullscreenHidden;

  ResolvedStream get _stream {
    final r = StreamResolver.resolve(_sources[_srcIdx]);
    final k = _sniffed[r.url];
    return k == null ? r : ResolvedStream(r.url, k);
  }

  @override
  void initState() {
    super.initState();
    ThemeDecor.hold();
    _loadRelatedMatches();
    WakelockPlus.enable();
    WidgetsBinding.instance.addObserver(this);
    BackgroundPlayback.start(
      widget.title,
      _onStopTapped,
      onPlay: () => _wc.runJavaScript(_videosJs('v.play()')).catchError((_) {}),
      onPause: () {
        // Forget which videos were playing so the "resume after minimise"
        // logic cannot restart them (matters when App Lock pauses playback).
        _wc.runJavaScript('window.__dwWas=[];').catchError((_) {});
        _wc.runJavaScript(_videosJs('v.pause()')).catchError((_) {});
      },
      onSeekBy: (sec) => _wc
          .runJavaScript(_videosJs(
              'v.currentTime=Math.max(0,v.currentTime+($sec))'))
          .catchError((_) {}),
    );

    _wc = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(AppConfig.userAgent)
      ..addJavaScriptChannel('DwPlayer', onMessageReceived: (m) {
        if (m.message == 'embed-loaded' && mounted) {
          setState(() {
            _waitingForEmbedFrame = false;
            _pageLoading = false;
          });
        }
        if (m.message == 'playing' && mounted) {
          setState(() {
            _streamReady = true;
            _pageLoading = false;
          });
        }
        if (m.message == 'fail' && mounted && _stream.usesHtmlPlayer) {
          if (_attempt < 2) {
            _start(attempt: _attempt + 1);
          } else {
            _failoverToNextSource();
          }
        }
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) {
          if (mounted) setState(() => _pageLoading = true);
          _keepVisible();
          _killPopups();
        },
        onProgress: (_) => _killPopups(),
        onPageFinished: (_) {
          _settled = true;
          _handlePageFinished();
          _keepVisible();
          _killPopups();
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame == true && mounted) {
            _failoverToNextSource();
          }
        },
        onNavigationRequest: _onNavigation,
      ));

    final p = _wc.platform;
    if (p is AndroidWebViewController) {
      p.setMediaPlaybackRequiresUserGesture(false);
      p.setCustomWidgetCallbacks(
        onShowCustomWidget: _showFullscreen,
        onHideCustomWidget: _hideFullscreen,
      );
      final cookies = WebViewCookieManager().platform;
      if (cookies is AndroidWebViewCookieManager) {
        cookies.setAcceptThirdPartyCookies(p, true);
      }
    }

    Settings.floatingPlayer().then((v) {
      if (mounted) setState(() => _pipEnabled = v);
    });
    // Android uses GeckoView as the primary engine. The Flutter WebView stays
    // configured as the fallback when GeckoView exits or reports a load error.
    if (defaultTargetPlatform == TargetPlatform.android) {
      _openInGeckoView(automatic: true);
    } else {
      _start();
    }

    final movie = widget.movie;
    if (movie != null) MovieLibrary.instance.addToHistory(movie);
    if (movie != null && TmdbService.enabled) {
      _trailerFuture = tmdb.trailerFor(movie);
      _infoLoading = true;
      tmdb.info(movie).then((i) {
        if (mounted) {
          setState(() {
            _info = i;
            _infoLoading = false;
          });
        }
      });
    }
  }

  Future<void> _loadRelatedMatches() async {
    if (!widget.matchPlayer && widget.chatMatch == null) return;
    final category = '${widget.subtitle ?? ''} ${widget.title}'.toLowerCase();
    final basketball = category.contains('basketball') || category.contains('nba') ||
        category.contains('nbl') || category.contains('euroleague');
    if (!basketball && !(category.contains('football') || category.contains('soccer') || widget.chatMatch != null)) return;
    if (mounted) setState(() => _relatedMatchesLoading = true);
    try {
      if (basketball) {
        final results = await Future.wait([
          FeedService().loadBasketballGames(remote: true),
          FeedService().loadAbisnewsBasketballGames(remote: true),
        ]);
        final seen = <String>{};
        final games = <BasketballGame>[];
        for (final game in [...results[0], ...results[1]]) {
          final key = '${game.home.toLowerCase()}|${game.away.toLowerCase()}';
          if (key == '${widget.title.toLowerCase()}' || !seen.add(key)) continue;
          final available = game.channels.isNotEmpty || game.embedUrl.trim().isNotEmpty;
          if (available) games.add(game);
        }
        if (mounted) setState(() => _relatedBasketballMatches = games.take(12).toList());
      } else {
        final fixtures = await FeedService().loadFixtures(remote: true);
        final current = widget.chatMatch ?? widget.title;
        final matches = fixtures.where((f) =>
          f.title.toLowerCase() != current.toLowerCase() &&
          f.hasStream &&
          (f.url.trim().isNotEmpty || f.manualStreams.any((m) => m.url.trim().isNotEmpty))
        ).toList();
        if (mounted) setState(() => _relatedFootballMatches = matches.take(12).toList());
      }
    } catch (_) {
      // Related suggestions are optional; never interrupt playback.
    } finally {
      if (mounted) setState(() => _relatedMatchesLoading = false);
    }
  }

  // ------------------------------------------------- background playback

  /// "Stop" on the background-playback notification: close the player.
  void _onStopTapped() {
    if (!mounted) return;
    _wc.runJavaScript(
        "document.querySelectorAll('video').forEach(function(v){try{v.pause()}catch(e){}})")
        .catchError((_) {});
    Navigator.of(context).maybePop();
  }

  /// JS that runs [action] on every <video> of the page (v = the video).
  String _videosJs(String action) =>
      "document.querySelectorAll('video').forEach(function(v){try{$action}catch(e){}})";

  /// Stops the page from pausing itself because it thinks it is hidden.
  void _keepVisible() {
    _wc.runJavaScript(BackgroundPlayback.keepVisibleJs).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_usingGeckoView) {
      if (state == AppLifecycleState.resumed) {
        // GeckoView closed (load failure, crash, or user selected WebView).
        _usingGeckoView = false;
        _geckoFallbackAttempted = true;
        _start();
      }
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive) {
      if (BackgroundPlayback.castActive) return; // the TV is playing
      _wc.runJavaScript(BackgroundPlayback.rememberPlayingJs)
          .catchError((_) {});
      // If the page still paused its video, start it again.
      for (final ms in const [400, 1500]) {
        Future.delayed(Duration(milliseconds: ms), () {
          if (mounted) {
            _wc.runJavaScript(BackgroundPlayback.resumePlayingJs)
                .catchError((_) {});
          }
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      if (BackgroundPlayback.castActive) return;
      _wc.runJavaScript(BackgroundPlayback.resumePlayingJs)
          .catchError((_) {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BackgroundPlayback.stop(_onStopTapped);
    WakelockPlus.disable();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    ThemeDecor.release();
    super.dispose();
  }

  // ---------------------------------------------------------------- loading

  Future<void> _handlePageFinished() async {
    // Matchora sometimes redirects an unavailable channel to its promotional
    // landing page. Never expose that page as if it were a playable stream.
    if (_isMatchoraSource(_srcIdx)) {
      try {
        final result = await _wc.runJavaScriptReturningResult(
          "(() => { const t = (document.body?.innerText || '').toLowerCase(); " 
          "const h = location.hostname.toLowerCase(); " 
          "return t.includes('watch free at matchora') || " 
          "((h === 'matchora.st' || h.endsWith('.matchora.st') || " 
          "h === 'matchora.pro' || h.endsWith('.matchora.pro')) && " 
          "(t.includes('watch free') || t.includes('subscribe'))); })()",
        );
        final promotional = result == true || result.toString() == 'true';
        if (!mounted) return;
        if (promotional) {
          _failoverToNextSource();
          return;
        }
      } catch (_) {
        // Cross-origin / inaccessible pages remain covered during navigation.
      }
    }
    if (_waitingForEmbedFrame) return;
    if (mounted) setState(() => _pageLoading = false);
  }

  Future<void> _start({int attempt = 0}) async {
    _attempt = attempt;
    // Use the clean, in-app embed path for Matchora. Its alternate direct-page
    // modes can expose the provider's "watch free" marketing page on failure.
    if (_isMatchoraSource(_srcIdx)) _embedMode = 0;
    if (attempt == 0 &&
        StreamResolver.resolve(_sources[_srcIdx]).kind == StreamKind.embed &&
        !_sniffed.containsKey(StreamResolver.resolve(_sources[_srcIdx]).url)) {
      final idx = _srcIdx;
      final u = StreamResolver.resolve(_sources[idx]).url;
      final k = await StreamResolver.sniff(u,
          referer: _referers[idx], userAgent: _agents[idx]);
      if (!mounted || idx != _srcIdx) return;
      _sniffed[u] = k;
    }
    final s = _stream;
    setState(() {
      _error = false;
      _settled = false;
      _pageLoading = true;
      _waitingForEmbedFrame = false;
      _streamReady = false;
    });
    if (s.kind == StreamKind.invalid) {
      _failoverToNextSource();
      return;
    }
    _initialHost = Uri.tryParse(s.url)?.host ?? '';
    _startedAt = DateTime.now();
    _allowedSites
      ..clear()
      ..add(siteOf(_initialHost));
    try {
      await _wc.setUserAgent(_agents[_srcIdx] ?? AppConfig.userAgent);
      if (s.usesHtmlPlayer) {
        final low = await Settings.forceLowQuality();
        await _wc.loadHtmlString(
          buildPlayerHtml(s, lowQuality: low, noReferrer: _attempt == 1),
          baseUrl: _ownOrigin ? _streamOrigin(s.url) : _playerBase(s.url),
        );
      } else if (s.dailymotionId != null) {
        // Dailymotion refuses to play when its embed page is opened as a bare
        // page, so show it inside an iframe like a normal website embed.
        final src = const HtmlEscape(HtmlEscapeMode.attribute)
            .convert(DailymotionCheck.playerUrl(s.dailymotionId!));
        await _wc.loadHtmlString(
          '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1"></head>'
          '<body style="margin:0;background:#000"><iframe src="$src" style="position:fixed;inset:0;width:100%;height:100%;border:0" '
          'allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></body></html>',
          baseUrl: AppConfig.embedOrigin,
        );
      } else if (_embedMode == 0) {
        final loaded = await _loadCleanEmbed(s.url);
        if (!loaded && _isMatchoraSource(_srcIdx)) {
          if (mounted) {
            _failoverToNextSource();
          }
          return; // Do not fall back to Matchora's promotional landing page.
        }
        if (!loaded) {
          final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(s.url);
          _waitingForEmbedFrame = true;
          await _wc.loadHtmlString(
            '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1"></head>'
            '<body style="margin:0;background:#000"><iframe src="$src" onload="DwPlayer.postMessage(\'embed-loaded\')" style="position:fixed;inset:0;width:100%;height:100%;border:0" '
            'allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></body></html>',
            baseUrl: _embedBase(s.url, RemoteConfig.instance.embedPageOrigin),
          );
        }
      } else if (_embedMode <= 2) {
        final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(s.url);
        _waitingForEmbedFrame = true;
        await _wc.loadHtmlString(
          '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1"></head>'
          '<body style="margin:0;background:#000"><iframe src="$src" onload="DwPlayer.postMessage(\'embed-loaded\')" style="position:fixed;inset:0;width:100%;height:100%;border:0" '
          'allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></body></html>',
          baseUrl: _embedBase(
              s.url,
              _embedMode <= 1
                  ? RemoteConfig.instance.embedPageOrigin
                  : RemoteConfig.instance.altEmbedPageOrigin),
        );
      } else if (_embedMode == 3) {
        await _wc.loadRequest(Uri.parse(s.url), headers: {
          'Referer': _embedBase(s.url, RemoteConfig.instance.embedPageOrigin)
        });
      } else {
        await _wc.loadRequest(Uri.parse(s.url));
      }
    } catch (_) {
      if (mounted) {
        _failoverToNextSource();
      }
    }
  }

  /// Opens the current source in Mozilla GeckoView. Android only; all other
  /// Deeprowss clients continue using their existing playback engine.
  Future<void> _openInGeckoView({bool automatic = false}) async {
    if (defaultTargetPlatform != TargetPlatform.android || _openingGeckoView) return;
    _openingGeckoView = true;
    _usingGeckoView = true;
    _wc.runJavaScript(_videosJs('v.pause()')).catchError((_) {});
    if (automatic) _geckoFallbackAttempted = true;
    try {
      final opened = await GeckoViewService.open(
        _sources[_srcIdx],
        title: widget.title,
      );
      if (!opened) {
        _usingGeckoView = false;
        if (mounted) _start();
        if (mounted && !automatic) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('GeckoView could not be opened. Using WebView instead.')),
          );
        }
      }
    } catch (_) {
      _usingGeckoView = false;
      if (mounted) _start();
      if (mounted && !automatic) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('GeckoView is unavailable. Using WebView instead.')),
        );
      }
    } finally {
      _openingGeckoView = false;
    }
  }

  /// Method 0. Downloads the embed page, removes ad-network scripts / frames
  /// from it, puts the ad guard first in it and shows it as the top page.
  /// Returns false (caller falls back to the plain iframe) when the page can't
  /// be fetched, isn't HTML, or the guard can't be added.
  Future<bool> _loadCleanEmbed(String url) async {
    final idx = _srcIdx;
    final client = http.Client();
    try {
      final base = _embedBase(url, RemoteConfig.instance.embedPageOrigin);
      final ref = (_referers[idx] ?? '').trim();
      final req = http.Request('GET', Uri.parse(url))
        ..followRedirects = true
        ..headers.addAll({
          'User-Agent': _agents[idx] ?? AppConfig.userAgent,
          'Referer': ref.startsWith('http') ? ref : base,
          'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
        });
      final res = await client.send(req).timeout(const Duration(seconds: 8));
      final type = (res.headers['content-type'] ?? '').toLowerCase();
      if (res.statusCode >= 400 ||
          (type.isNotEmpty && !type.contains('html'))) {
        return false;
      }
      final bytes =
          await res.stream.toBytes().timeout(const Duration(seconds: 8));
      if (!mounted || idx != _srcIdx) return true; // user moved on
      final sourceHtml = utf8.decode(bytes, allowMalformed: true);
      if (RegExp(r'watch\s+free\s+at\s+matchora', caseSensitive: false)
          .hasMatch(sourceHtml)) {
        if (mounted) {
          setState(() {
            _error = true;
            _pageLoading = false;
            _streamReady = false;
          });
        }
        return true; // Handled: keep the provider landing page out of view.
      }
      final html = AdShield.sanitizeEmbedHtml(sourceHtml, url);
      if (html == null) return false;
      await _wc.loadHtmlString(html, baseUrl: url);
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  bool get _gateOpen =>
      !_settled && DateTime.now().difference(_startedAt) < _gateWindow;

  /// Keeps ad redirects out. Frames and sub-resources (what embeds are made
  /// of) are never affected. Top-level navigation to another website is only
  /// trusted while the first page is loading; afterwards it is blocked and a
  /// snackbar offers ALLOW in case the redirect was legitimate.
  NavigationDecision _onNavigation(NavigationRequest r) {
    if (!r.isMainFrame) {
      // Frames/sub-resources stay allowed (embeds are made of them), except
      // known ad networks.
      return AdShield.isAdSubframe(r.url)
          ? NavigationDecision.prevent
          : NavigationDecision.navigate;
    }
    final uri = Uri.tryParse(r.url);
    if (uri == null) return NavigationDecision.prevent;
    if (AdShield.isAdUrl(r.url)) return NavigationDecision.prevent;
    // Never let a Matchora stream escape into its standalone promotional site.
    // Its embedded player may use other hosts; only the Matchora landing
    // domains are blocked as top-level pages for Matchora-sourced channels.
    final navHost = uri.host.toLowerCase();
    if (_isMatchoraSource(_srcIdx) &&
        (navHost == 'matchora.st' || navHost.endsWith('.matchora.st') ||
         navHost == 'matchora.pro' || navHost.endsWith('.matchora.pro'))) {
      return NavigationDecision.prevent;
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
      return NavigationDecision.navigate;
    }
    // intent://, market://, custom app schemes: never leave the app.
    if (scheme != 'http' && scheme != 'https') {
      return NavigationDecision.prevent;
    }
    final site = siteOf(uri.host);
    if (_gateOpen) {
      _allowedSites.add(site);
      return NavigationDecision.navigate;
    }
    if (_allowedSites.contains(site) ||
        site == siteOf(Uri.parse(AppConfig.playerOrigin).host)) {
      return NavigationDecision.navigate;
    }
    _noteBlocked(uri);
    return NavigationDecision.prevent;
  }

  /// Blocked redirects are dropped silently (no notification).
  void _noteBlocked(Uri uri) {}

  /// Neutralises pop-ups opened by the page itself and by transparent
  /// click-catcher overlays (window.open / target=_blank links).
  // Matchora's promotional banner can be injected after the initial page
  // load, including inside same-origin nested frames. Keep removing it as the
  // page mutates instead of relying on a one-time body-text check.
  static const String _matchoraPromoGuardJs = r"""
    (() => {
      const phrase = /watch\s+free\s+at\s+matchora(?:\.st)?/i;
      const visit = (doc) => {
        try {
          if (!doc || !doc.documentElement) return;
          const clean = () => {
            const bodyText = (doc.body && doc.body.innerText || '').toLowerCase();
            if (phrase.test(bodyText)) {
              const nodes = doc.querySelectorAll('body *');
              let hidden = false;
              for (const el of nodes) {
                const text = (el.innerText || el.textContent || '').trim();
                if (text && phrase.test(text) && text.length < 500) {
                  const target = el.closest('a,button,[role="button"],section,div') || el;
                  target.style.setProperty('display','none','important');
                  target.setAttribute('aria-hidden','true');
                  hidden = true;
                }
              }
              if (!hidden && phrase.test(bodyText)) {
                doc.body.style.setProperty('display','none','important');
                doc.documentElement.style.setProperty('background','#000','important');
              }
            }
          };
          clean();
          if (!doc.__dwMatchoraGuard) {
            doc.__dwMatchoraGuard = true;
            new MutationObserver(clean).observe(doc.documentElement, {
              childList:true, subtree:true, characterData:true
            });
          }
          for (const frame of doc.querySelectorAll('iframe')) {
            try { if (frame.contentDocument) visit(frame.contentDocument); } catch (_) {}
          }
        } catch (_) {}
      };
      visit(document);
    })();
  """;

  void _killPopups() {
    if (_stream.usesHtmlPlayer) return; // our own page has no ads
    _wc.runJavaScript(AdShield.adShieldJs).catchError((_) {});
    if (_isMatchoraSource(_srcIdx)) {
      _wc.runJavaScript(_matchoraPromoGuardJs).catchError((_) {});
    }
  }

  // ------------------------------------------------------------- fullscreen

  Future<void> _applyOrientation({required bool landscape}) async {
    if (landscape) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _showFullscreen(Widget widget, void Function() onHidden) {
    if (!mounted) return;
    setState(() {
      _fullscreenWidget = widget;
      _fullscreenHidden = onHidden;
      _landscape = true;
      _resetLandscapeStreamPicker();
    });
    _applyOrientation(landscape: true);
  }

  void _hideFullscreen() {
    if (!mounted) return;
    setState(() {
      _fullscreenWidget = null;
      _fullscreenHidden = null;
      _resetLandscapeStreamPicker();
    });
    if (_landscape) _revealLandscapeStreamPicker();
    _applyOrientation(landscape: _landscape);
  }

  void _toggleLandscape() {
    setState(() {
      _landscape = !_landscape;
      _resetLandscapeStreamPicker();
    });
    if (_landscape) _revealLandscapeStreamPicker();
    _applyOrientation(landscape: _landscape);
  }

  // ---------------------------------------------------------------- actions

  bool _isMatchoraSource(int index) {
    if (index < 0 || index >= _sources.length) return false;
    final url = _sources[index].trim();
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    final name = _entries[index].name.toLowerCase();
    final referer = (_referers[index] ?? '').toLowerCase();
    // Matchora links can arrive through manually added or merged provider
    // feeds, not only the dedicated matchoraChannels collection.
    return host == 'matchora.st' ||
        host.endsWith('.matchora.st') ||
        host == 'matchora.pro' ||
        host.endsWith('.matchora.pro') ||
        name.contains('matchora') ||
        referer.contains('matchora.') ||
        widget.matchoraChannels.any((channel) => channel.url.trim() == url);
  }

  void _switchSource() {
    final next = (_srcIdx + 1) % _sources.length;
    _failedSourceIndices.remove(next);
    setState(() => _srcIdx = next);
    _embedMode = AppConfig.cleanEmbedFirst ? 0 : 1;
    _start();
  }

  void _pickSource(int i) {
    if (i < 0 || i >= _sources.length) return;
    if (i == _srcIdx) {
      _dismissLandscapeStreamPicker(resume: true);
      return;
    }
    _failedSourceIndices.remove(i);
    setState(() {
      _srcIdx = i;
      _showLandscapeStreamPicker = false;
      ++_landscapePickerEpoch;
    });
    _embedMode = AppConfig.cleanEmbedFirst ? 0 : 1;
    _start();
  }

  /// Numbered stream picker: 1 2 3 4 (shown when a match has 3+ sources).
  Widget _sourcePicker() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('Stream', style: TextStyle(color: Ui.muted, fontSize: 11, fontWeight: FontWeight.w800)),
        const SizedBox(width: 7),
        for (var i = 0; i < _sources.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: InkWell(
              onTap: () => _pickSource(i),
              borderRadius: BorderRadius.circular(99),
              child: Container(
                constraints: const BoxConstraints(minWidth: 30, minHeight: 27),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i == _srcIdx ? Ui.red : Ui.card,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: i == _srcIdx ? Ui.red : Ui.line),
                ),
                child: Text((i + 1).toString(), style: TextStyle(fontSize: 11, height: 1, fontWeight: FontWeight.w800, color: i == _srcIdx ? Colors.white : Ui.muted)),
              ),
            ),
          ),
      ],
    );
  }
  Future<void> _enterPip() async {
    try {
      if (await PipService.isAvailable() && await PipService.enter()) return;
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Floating player is not supported here')));
  }

  /// What the cast button sends to the TV: the stream that plays right now.
  /// Web embeds cannot be sent as a link (the sheet then offers mirroring).
  CastTarget _castTarget() {
    final st = _stream;
    final alternatives = <CastTarget>[];
    final seen = <String>{(st.url ?? '').trim()};
    for (final entry in _entries) {
      final candidate = entry.url.trim();
      if (candidate.isEmpty || !seen.add(candidate)) continue;
      alternatives.add(CastTarget(
        title: entry.name,
        url: candidate,
        kind: StreamResolver.kindOfUrl(candidate),
        referer: entry.ref,
        userAgent: entry.ua,
      ));
    }
    return CastTarget(
      title: widget.title,
      url: st.kind == StreamKind.invalid ? null : st.url,
      kind: st.kind,
      referer: _referers[_srcIdx],
      userAgent: _agents[_srcIdx],
      streams: alternatives,
    );
  }

  /// The TV took over: stop the phone's own video so it doesn't play twice.
  void _onCastStarted() {
    _wc.runJavaScript('window.__dwWas=[];').catchError((_) {});
    _wc.runJavaScript(_videosJs('v.pause()')).catchError((_) {});
  }

  /// Bookmark next to "Cast to screen": saves the movie for later.
  Widget _watchLaterButton(Movie m) {
    return ListenableBuilder(
      listenable: MovieLibrary.instance,
      builder: (context, _) {
        final saved = MovieLibrary.instance.isSaved(m);
        return IconButton(
          tooltip: saved ? 'Remove from Watch later' : 'Save to Watch later',
          onPressed: () async {
            final now = await MovieLibrary.instance.toggleWatchLater(m);
            if (!context.mounted) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(
                  duration: const Duration(seconds: 2),
                  content: Text(
                      now ? 'Saved to Watch later' : 'Removed from Watch later')));
          },
          icon: Icon(
            saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined,
            color: saved ? Ui.red : null,
          ),
        );
      },
    );
  }

  void _onBack() {
    if (_fullscreenWidget != null) {
      _fullscreenHidden?.call();
      _hideFullscreen();
    } else if (_landscape) {
      _toggleLandscape();
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final fs = _fullscreenWidget != null;
    final immersive = _landscape || fs;

    final video = ColoredBox(
      key: _videoKey,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          WebViewWidget(
            controller: _wc,
            // Keep video-control taps inside the WebView instead of allowing
            // surrounding Flutter gesture recognizers to intercept them.
            gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
              Factory<OneSequenceGestureRecognizer>(
                () => EagerGestureRecognizer(),
              ),
            },
          ),
          // Keep the player surface black until the page loads and, for
          // direct video streams, until the first real playback event.
          if (!_error && (_pageLoading || (_stream.usesHtmlPlayer && !_streamReady)))
            const Positioned.fill(child: StreamLoadingOverlay()),
          if (_error)
            Positioned.fill(
              child: StreamLoadingOverlay(
                failed: true,
                message: _stream.kind == StreamKind.invalid
                    ? 'This channel link is not valid. Select another channel or use the alternative button.'
                    : 'The stream may be offline or temporarily unavailable. Select another channel or use the alternative button.',
              ),
            ),
        ],
      ),
    );

    return PopScope(
      canPop: !immersive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        backgroundColor: immersive ? Colors.black : Ui.bg,
        body: Stack(
          children: [
            if (immersive)
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  // Observe input without competing with WebView controls.
                  onPointerDown: _landscape
                      ? (_) => _revealLandscapeStreamPicker()
                      : null,
                  child: video,
                ),
              )
            else
              _portraitBody(video),
            if (_landscape && !fs) ...[
              Positioned(
                left: 12,
                top: 12,
                child: _RoundButton(
                    icon: Icons.arrow_back_rounded, onTap: _onBack),
              ),
              Positioned(
                right: 12,
                top: 12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 8),
                    Container(
                      margin: const EdgeInsets.only(right: 8),
                      decoration: const BoxDecoration(
                          color: Color(0x99000000), shape: BoxShape.circle),
                      child: CastButton(
                        target: _castTarget,
                        onCastStarted: _onCastStarted,
                        onCastOptionsOpened: _onCastStarted,
                        color: Colors.white,
                      ),
                    ),
                    _RoundButton(
                        icon: Icons.screen_rotation_rounded,
                        onTap: _toggleLandscape),
                  ],
                ),
              ),
            ],
            if (fs)
              Positioned.fill(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: Colors.black, child: _fullscreenWidget),
                    Listener(
                      behavior: HitTestBehavior.translucent,
                      // Observe input without intercepting native fullscreen
                      // video controls or their mute button.
                      onPointerDown: (_) => _revealLandscapeStreamPicker(),
                      child: const SizedBox.expand(),
                    ),
                  ],
                ),
              ),
            if (immersive && _landscape && _sources.length > 1 && _showLandscapeStreamPicker)
              Positioned(
                left: 12, right: 12, top: 12,
                child: Material(
                  color: const Color(0xB8171B22),
                  borderRadius: BorderRadius.circular(17),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(17),
                      border: Border.all(color: Colors.white.withValues(alpha: .28)),
                      boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 5))],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [
                          const Icon(Icons.swap_horiz_rounded, color: Colors.white70, size: 17),
                          const SizedBox(width: 6),
                          const Expanded(child: Text('ALTERNATIVE CHANNELS', style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: 1))),
                          TextButton.icon(
                            onPressed: () => _dismissLandscapeStreamPicker(resume: true),
                            style: TextButton.styleFrom(foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                            icon: const Icon(Icons.play_arrow_rounded, size: 17),
                            label: const Text('Play', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => _dismissLandscapeStreamPicker(),
                            borderRadius: BorderRadius.circular(20),
                            child: const Padding(padding: EdgeInsets.all(5), child: Icon(Icons.close_rounded, color: Colors.white70, size: 19)),
                          ),
                        ]),
                        const SizedBox(height: 7),
                        SizedBox(
                          height: 58,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _sources.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 7),
                            itemBuilder: (context, i) {
                              final selected = i == _srcIdx;
                              final logo = _sourceLogoUrl(i);
                              return InkWell(
                                onTap: () => _pickSource(i),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  width: 116,
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: selected ? Ui.red.withValues(alpha: .22) : Colors.white.withValues(alpha: .045),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: selected ? const Color(0xFF79BDEB) : Colors.white.withValues(alpha: .15), width: selected ? 1.5 : 1),
                                  ),
                                  child: Row(children: [
                                    Container(
                                      width: 30, height: 30,
                                      padding: const EdgeInsets.all(3),
                                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
                                      child: _isMatchoraSource(i)
                                        ? Image.asset(
                                            'assets/icon/logo_header.png',
                                            fit: BoxFit.contain,
                                            errorBuilder: (_, __, ___) => const Icon(Icons.live_tv_rounded, color: Colors.black87, size: 21),
                                          )
                                        : logo.isEmpty
                                            ? const Icon(Icons.live_tv_rounded, color: Colors.black87, size: 21)
                                            : Image.network(logo, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.live_tv_rounded, color: Colors.black87, size: 21)),
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(_sourceName(i), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 10.5, height: 1.1, fontWeight: FontWeight.w800)),
                                        if (selected) const Text('NOW PLAYING', maxLines: 1, style: TextStyle(color: Color(0xFF91D1FF), fontSize: 7, fontWeight: FontWeight.w900)),
                                      ],
                                    )),
                                  ]),
                                ),
                              );
                            },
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
    );
  }

  /// Single slim row on football match pages:
  /// Stream 1 2 3 4  ·  reload icon  ·  rotate icon.
  Widget _compactControls({double side = 10, double top = 6, bool tip = false}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(side, top, side, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _mergedControlRow(),
          if (tip && RemoteConfig.instance.streamHintVisible) ...[
            const SizedBox(height: 8),
            _tipBoard(),
          ],
        ],
      ),
    );
  }

  Widget _mergedControlRow() {
    return Row(
      children: [
        Expanded(
          child: _sources.length > 1
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: _sourcePicker(),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 8),
        _IconAction(
            icon: Icons.screen_rotation_rounded,
            tooltip: 'Rotate',
            onTap: _toggleLandscape),
      ],
    );
  }

  /// Slim instruction board between the stream / reload / rotate row and the
  /// live chat.
  Widget _tipBoard() {
    const blue = Color(0xFF1877F2);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: blue.withValues(alpha: Ui.isLight ? .08 : .16),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: blue.withValues(alpha: .35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.info_rounded, size: 15, color: blue),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              RemoteConfig.instance.streamHintText,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.3,
                fontWeight: FontWeight.w700,
                color: Ui.text,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Title block with the movie's artwork as a faded background: TMDB's wide
  /// backdrop when it has one, otherwise the poster, blurred.
  Widget _movieHeader(MovieInfo? info) {
    final m = widget.movie!;
    final wide = info != null && info.backdrop.isNotEmpty;
    final bg = wide ? info.backdrop : m.image;
    Widget art = Image.network(
      bg,
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    if (!wide) {
      art = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: art,
      );
    }
    return ClipRect(
      child: Stack(
        children: [
          if (bg.startsWith('http')) Positioned.fill(child: art),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Ui.bg.withValues(alpha: bg.startsWith('http') ? .35 : 0),
                    Ui.bg.withValues(alpha: .78),
                    Ui.bg,
                  ],
                  stops: const [0, .62, 1],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  width: 100,
                  height: 150,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withValues(alpha: .55),
                          blurRadius: 18,
                          offset: const Offset(0, 8)),
                    ],
                  ),
                  child: MoviePoster(movie: m),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(widget.title,
                          style: const TextStyle(
                              fontSize: 22,
                              height: 1.15,
                              fontWeight: FontWeight.w900)),
                      if (widget.subtitle != null) ...[
                        const SizedBox(height: 6),
                        Text(widget.subtitle!,
                            style: TextStyle(
                                color: Ui.muted,
                                fontSize: 13,
                                fontWeight: FontWeight.w600)),
                      ],
                      if (info != null && info.tagline.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(info.tagline,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: Ui.dim,
                                fontSize: 12.5,
                                fontStyle: FontStyle.italic)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _downloadMovie() async {
    final movie = widget.movie;
    if (movie == null) return;
    if (!movie.hasDownload) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A download link is not available for this title.')),
      );
      return;
    }
    final key = (movie.isSeries ? 'tv:' : 'movie:') +
        (movie.tmdbId?.toString() ?? movie.title.toLowerCase());
    if (!await PremiumGate.allowDownload(context, key)) return;
    if (!mounted) return;
    await PartnerBrowser.instance.download(context, movie.downloadUrl);
  }

  Widget _trailerSection() {
    final future = _trailerFuture;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<TmdbTrailer?>(
      future: future,
      builder: (context, snapshot) {
        final trailer = snapshot.data;
        if (trailer == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Trailer', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => TrailerPlayerScreen(
                    title: trailer.title,
                    youtubeKey: trailer.youtubeKey,
                    poster: trailer.poster,
                  ),
                )),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox(
                    height: 170,
                    width: double.infinity,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.network(
                          'https://img.youtube.com/vi/' + trailer.youtubeKey + '/hqdefault.jpg',
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => widget.movie!.hasImage
                              ? Image.network(widget.movie!.image, fit: BoxFit.cover)
                              : Container(color: Ui.card),
                        ),
                        Container(color: Colors.black.withValues(alpha: .25)),
                        const Center(child: Icon(Icons.play_circle_fill_rounded, size: 58, color: Colors.white)),
                        Positioned(
                          left: 12,
                          bottom: 10,
                          right: 12,
                          child: Text(
                            'TRAILER · ' + widget.movie!.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Movie / series page: title, slim controls, TMDB details and movie actions.
  Widget _movieBody() {
    final info = _info;
    return ListView(
      padding: const EdgeInsets.only(bottom: 28),
      children: [
        _movieHeader(info),
        if (RemoteConfig.instance.designPlayerControlsVisible)
          _compactControls(side: 16, top: 6),
        if (RemoteConfig.instance.playerHintsEnabled)
          _playerHintBoard('movie'),
        MovieInfoPanel(
            movie: widget.movie!, info: info, loading: _infoLoading),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _downloadMovie,
              style: FilledButton.styleFrom(
                backgroundColor: Ui.red,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.download_rounded),
              label: const Text('Download', style: TextStyle(fontWeight: FontWeight.w900)),
            ),
          ),
        ),
        _trailerSection(),
      ],
    );
  }

  Widget _portraitBody(Widget video) {
    // Match prediction cards explicitly pass chatMatch. Keep comments available
    // on that match page even if a stale remote config disables global chat.
    final match = widget.matchPlayer || widget.chatMatch != null;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w900),
                  ),
                ),
                if (widget.movie != null) _watchLaterButton(widget.movie!),
                if (!match)
                  CastButton(
                    target: _castTarget,
                    onCastStarted: _onCastStarted,
                    onCastOptionsOpened: _onCastStarted,
                  ),
                if (_pipEnabled)
                  IconButton(
                    tooltip: 'Floating player',
                    onPressed: _enterPip,
                    icon: const Icon(Icons.picture_in_picture_alt_rounded),
                  ),
                if (widget.isLive && !match)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                        color: Ui.red, borderRadius: BorderRadius.circular(99)),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        LiveDot(size: 6),
                        SizedBox(width: 6),
                        Text('LIVE',
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          AspectRatio(aspectRatio: 16 / 9, child: video),
          if (match) _matchOverviewBar(),
          if (match) _matchPlayerTools(),
          if (match)
            Expanded(child: _matchBody())
          else if (widget.movie != null)
            Expanded(child: _movieBody())
          else
            Expanded(child: _defaultBody()),
        ],
      ),
    );
  }

  bool get _isHighlightsOrReplay {
    final label = '${widget.title} ${widget.subtitle ?? ''}'.toLowerCase();
    return label.contains('highlight') || label.contains('replay') || label.contains('full match');
  }

  Widget _playerHintMarquee(String type) => ValueListenableBuilder<int>(
    valueListenable: RemoteConfig.instance.changed,
    builder: (context, _, __) => _PlayerHintMarquee(
      text: RemoteConfig.instance.playerHint(type),
    ),
  );

  Widget _playerHintBoard(String type) => ValueListenableBuilder<int>(
    valueListenable: RemoteConfig.instance.changed,
    builder: (context, _, __) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: Ui.card,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: Ui.line),
        ),
        child: Row(children: [
          Icon(Icons.info_outline_rounded, size: 15, color: Ui.redSoft),
          const SizedBox(width: 8),
          Expanded(child: _PlayerHintMarquee(
            text: RemoteConfig.instance.playerHint(type),
          )),
        ]),
      ),
    ),
  );

  /// Match identity strip with the cast action in place of the old share icon.
  Widget _matchOverviewBar() {
    final parts = widget.title.split(RegExp(r'\s+vs\s+', caseSensitive: false));
    final home = parts.isNotEmpty ? parts.first.trim() : widget.title;
    final away = parts.length > 1 ? parts.last.trim() : '';
    String initials(String value) {
      final words = value.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      if (words.isEmpty) return '•';
      return words.length == 1
          ? words.first.substring(0, 1).toUpperCase()
          : (words.first.substring(0, 1) + words.last.substring(0, 1)).toUpperCase();
    }
    Widget team(String name, String logo) {
      final value = logo.trim();
      final imageUrl = RegExp(r'^\d+$').hasMatch(value)
          ? 'https://media.api-sports.io/football/teams/$value.png'
          : value;
      final uri = Uri.tryParse(imageUrl);
      final validImage = uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;
      return Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: Colors.white.withValues(alpha: .09),
            child: validImage
                ? ClipOval(child: Image.network(imageUrl, width: 40, height: 40,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => Text(initials(name),
                      style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900))))
                : Text(initials(name), style: const TextStyle(
                    color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900)),
          ),
          const SizedBox(height: 5),
          Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
        ]),
      );
    }
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 11),
      child: Row(children: [
        team(home, widget.homeLogo ?? ''),
        Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 7, height: 7, decoration: const BoxDecoration(
              color: Color(0xFFFF5265), shape: BoxShape.circle)),
            const SizedBox(width: 5),
            const Text('LIVE', style: TextStyle(
              color: Color(0xFFFF5265), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1)),
          ]),
          if ((widget.subtitle ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 105),
              child: Text(widget.subtitle!, maxLines: 2, textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 9.5)),
            ),
          ],
        ]),
        team(away, widget.awayLogo ?? ''),
        Container(width: 1, height: 42, color: Colors.white24,
          margin: const EdgeInsets.symmetric(horizontal: 7)),
        CastButton(
          target: _castTarget,
          onCastStarted: _onCastStarted,
          onCastOptionsOpened: _onCastStarted,
          color: Colors.white,
        ),
      ]),
    );
  }

  /// Compact playback actions and guidance directly under the match video.
  Widget _matchPlayerTools() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 31,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: Ui.card,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: Ui.line),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 14, color: Ui.redSoft),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _playerHintMarquee('live'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 7),
          _IconAction(
            icon: Icons.fullscreen_rounded,
            tooltip: 'Full screen',
            onTap: _toggleLandscape,
          ),
        ],
      ),
    );
  }

  Widget _matchBody() {
    // One unified list: primary/backup fixture URLs, Matchora/provider feeds,
    // and every manually posted Fixtures JSON stream. _entries already
    // removes duplicate URLs and preserves each stream's playback headers.
    final channels = _entries;
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 104),
          children: [
            if (channels.isNotEmpty) ...[
              _relatedMatchHeading('AVAILABLE CHANNELS', channels.length),
              SizedBox(
                height: 66,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  itemCount: channels.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 9),
                  itemBuilder: (context, index) => SizedBox(
                    width: 190,
                    child: _matchChannelTile(
                      name: _sourceName(index),
                      url: channels[index].url,
                      quality: '',
                      detail: '',
                      playing: index == _srcIdx,
                    ),
                  ),
                ),
              ),
            ] else
              _matchEmpty('No channels are currently available for this match.'),
            if (_entries.length <= 2) ...[
              if (_relatedMatchesLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Center(child: SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )),
                ),
              if (_relatedBasketballMatches.isNotEmpty) ...[
                _relatedMatchHeading('RELATED BASKETBALL MATCHES', _relatedBasketballMatches.length),
                for (final game in _relatedBasketballMatches)
                  _relatedBasketballTile(
                    title: '${game.home} vs ${game.away}',
                    subtitle: game.league,
                    live: game.live,
                    onTap: () => _openRelatedBasketball(game),
                  ),
              ],
              if (_relatedFootballMatches.isNotEmpty) ...[
                _relatedMatchHeading('RELATED FOOTBALL MATCHES', _relatedFootballMatches.length),
                for (final game in _relatedFootballMatches)
                  _relatedBasketballTile(
                    title: game.title,
                    subtitle: game.league,
                    live: game.phaseAt(DateTime.now()) == MatchPhase.live,
                    onTap: () => _openRelatedFootball(game),
                  ),
              ],
            ],
          ],
        ),
        if (widget.chatMatch != null)
          Positioned(
            left: 14,
            right: 14,
            bottom: 8,
            child: MatchChat(matchName: widget.chatMatch!),
          ),
      ],
    );
  }

  Widget _relatedMatchHeading(String title, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
    child: Row(children: [
      Container(width: 4, height: 18, decoration: BoxDecoration(
        color: Ui.red, borderRadius: BorderRadius.circular(4))),
      const SizedBox(width: 9),
      Expanded(child: Text(title, style: const TextStyle(
        fontSize: 12, letterSpacing: .6, fontWeight: FontWeight.w900))),
      Text('$count', style: TextStyle(color: Ui.dim, fontSize: 11, fontWeight: FontWeight.w800)),
    ]),
  );

  Widget _relatedBasketballTile({
    required String title,
    required String subtitle,
    required bool live,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: Ui.card,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: live ? Ui.red.withValues(alpha: .65) : Ui.line),
          ),
          child: Row(children: [
            Container(width: 34, height: 34,
              decoration: BoxDecoration(color: Ui.red.withValues(alpha: .12), borderRadius: BorderRadius.circular(9)),
              child: Icon(Icons.sports_basketball_rounded, color: Ui.redSoft, size: 19)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
              const SizedBox(height: 3),
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Ui.muted, fontSize: 10)),
            ])),
            if (live) const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Text('LIVE', style: TextStyle(color: Color(0xFFFF6477), fontSize: 9, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(width: 5),
            Icon(Icons.play_circle_outline_rounded, color: Ui.redSoft, size: 20),
          ]),
        ),
      ),
    ),
  );

  void _openRelatedBasketball(BasketballGame game) {
    final url = game.embedUrl.trim().isNotEmpty
        ? game.embedUrl.trim()
        : game.channels.first.url.trim();
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => PlayerScreen(
      title: '${game.home} vs ${game.away}',
      subtitle: 'Live Basketball · ${game.league}',
      url: url,
      referer: 'https://matchora.st/',
      isLive: true,
      matchPlayer: true,
      matchoraChannels: game.channels,
    )));
  }

  void _openRelatedFootball(Fixture game) {
    final url = game.url.trim().isNotEmpty
        ? game.url.trim()
        : game.manualStreams.first.url.trim();
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => PlayerScreen(
      title: game.title,
      subtitle: 'Live Football · ${game.league}',
      url: url,
      altUrl: game.altUrl,
      moreUrls: game.moreUrls,
      manualStreams: game.manualStreams,
      isLive: true,
      matchPlayer: true,
      chatMatch: game.title,
    )));
  }

  Widget _matchEmpty(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 22),
    child: Center(child: Text(message,
      textAlign: TextAlign.center,
      style: TextStyle(color: Ui.muted, fontSize: 12))),
  );

  Widget _matchChannelTile({
    required String name,
    required String url,
    required String quality,
    required String detail,
    bool playing = false,
  }) {
    final index = _sources.indexWhere((source) => source.trim() == url.trim());
    final active = index >= 0 && index == _srcIdx;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        // Use the active palette so light themes never pair black cards
        // with black text, while dark themes retain their deep card surface.
        color: Ui.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: index < 0 ? null : () {
            setState(() {
              _srcIdx = index;
              _attempt = 0;
              _error = false;
            });
            _start();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? Ui.red : Ui.line,
                width: active ? 1.4 : 1,
              ),
            ),
            child: Row(children: [
              Container(
                width: 27,
                height: 27,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Image.asset(
                  'assets/icon/icon.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.live_tv_rounded,
                    color: Colors.black87,
                    size: 21,
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Ui.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    )),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Ui.muted, fontSize: 10.5)),
                  ],
                ],
              )),
              if (quality.isNotEmpty) ...[
                _matchQuality(quality),
                const SizedBox(width: 6),
              ],
              _matchQuality('FHD'),
              if (active || playing) ...[
                const SizedBox(width: 7),
                Icon(Icons.sensors_rounded, color: Ui.red, size: 17),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _matchQuality(String value) => Container(
    margin: const EdgeInsets.only(left: 3),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
    decoration: BoxDecoration(
      border: Border.all(color: Ui.line),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(value.toUpperCase(),
      style: TextStyle(
        color: Ui.isLight ? Ui.text.withValues(alpha: .72) : Ui.muted,
        fontSize: 10,
        fontWeight: FontWeight.w900,
      )),
  );

  /// Opens a suggestion in place of the current player.
  Future<void> _openRelated(PlayerRelated r) async {
    // Stop this stream before replacing the route with the selected channel.
    try {
      await _wc.runJavaScript(_videosJs('v.pause()'));
    } catch (_) {}
    if (r.onOpen != null) {
      r.onOpen!.call();
      return;
    }
    SupportGate.guard(context, () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          title: r.title,
          subtitle: r.subtitle,
          url: r.url,
          related: widget.related,
        ),
      ));
    });
  }

  /// Slim controls (stream numbers, reload, rotate) followed by related
  /// content. Players opened without suggestions keep the title block.
  Widget _defaultBody() {
    final current = widget.url.trim();
    final related = RemoteConfig.instance.designPlayerRelatedVisible
        ? widget.related.where((r) => r.url.trim() != current).toList()
        : const <PlayerRelated>[];
    final visibleCount = _showAllRelated || related.length <= 8
        ? related.length
        : 8;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        if (RemoteConfig.instance.designPlayerControlsVisible)
          _compactControls(side: 0, top: 8),
        if (_isHighlightsOrReplay && RemoteConfig.instance.playerHintsEnabled)
          _playerHintBoard('highlights'),
        const SizedBox(height: 12),
        Text(widget.title,
            style: const TextStyle(
                fontSize: 22, height: 1.15, fontWeight: FontWeight.w900)),
        if (widget.subtitle != null) ...[
          const SizedBox(height: 5),
          Row(
            children: [
              Icon(Icons.live_tv_rounded, size: 15, color: Ui.redSoft),
              const SizedBox(width: 6),
              Text(widget.subtitle!,
                  style: TextStyle(
                      color: Ui.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Ui.red.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const LiveDot(size: 6),
                  const SizedBox(width: 5),
                  Text('LIVE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Ui.redSoft)),
                ]),
              ),
            ],
          ),
        ],
        if (related.isNotEmpty) ...[
          const SizedBox(height: 24),
          Row(
            children: [
              Container(
                width: 4, height: 19,
                decoration: BoxDecoration(color: Ui.red, borderRadius: BorderRadius.circular(4)),
              ),
              const SizedBox(width: 9),
              const Expanded(child: Text('RELATED TV CHANNELS',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: .7))),
              Text('${related.length}', style: TextStyle(color: Ui.dim, fontSize: 12, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 12),
          for (final r in related.take(visibleCount))
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: SizedBox(height: 76, child: r.card(() => _openRelated(r))),
            ),
          if (related.length > 8)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Center(
                child: TextButton.icon(
                  onPressed: () => setState(
                      () => _showAllRelated = !_showAllRelated),
                  icon: Icon(_showAllRelated
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded),
                  label: Text(_showAllRelated
                      ? 'Show less'
                      : 'View more (' + (related.length - 8).toString() + ')'),
                  style: TextButton.styleFrom(
                    foregroundColor: Ui.redSoft,
                    textStyle: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _IconAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _IconAction(
      {required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          width: 38,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Ui.card,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: Ui.line),
          ),
          child: Icon(icon, size: 18, color: Ui.text),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _RoundButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x99000000),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: Colors.white, size: 21),
        ),
      ),
    );
  }
}


/// A slim, continuously scrolling playback tip, similar to a broadcast ticker.
class _PlayerHintMarquee extends StatefulWidget {
  final String text;
  const _PlayerHintMarquee({required this.text});

  @override
  State<_PlayerHintMarquee> createState() => _PlayerHintMarqueeState();
}

class _PlayerHintMarqueeState extends State<_PlayerHintMarquee>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 17),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: Ui.muted,
      fontSize: 10.5,
      height: 1,
      fontWeight: FontWeight.w600,
      letterSpacing: .08,
    );
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final textWidth = painter.width;
    const gap = 38.0;

    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (textWidth <= constraints.maxWidth) {
            return Align(
              alignment: Alignment.centerLeft,
              child: Text(widget.text, maxLines: 1, style: style),
            );
          }
          return SizedBox(
            height: 18,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final distance = textWidth + gap;
                return Transform.translate(
                  offset: Offset(-_controller.value * distance, 0),
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(widget.text, maxLines: 1, softWrap: false, style: style),
                        const SizedBox(width: gap),
                        Text(widget.text, maxLines: 1, softWrap: false, style: style),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
).hasMatch(value)
          ? 'https://media.api-sports.io/football/teams/$value.png'
          : value;
      final uri = Uri.tryParse(imageUrl);
      final validImage = uri != null &&
          (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.isNotEmpty;
      return Expanded(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: Colors.white.withValues(alpha: .09),
          child: validImage
              ? ClipOval(child: Image.network(imageUrl, width: 40, height: 40,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => Text(initials(name),
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900))))
              : Text(initials(name), style: const TextStyle(
                  color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900)),
        ),
        const SizedBox(height: 5),
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
      ]),
    );
    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 11),
      child: Row(children: [
        team(home),
        Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 7, height: 7, decoration: const BoxDecoration(
              color: Color(0xFFFF5265), shape: BoxShape.circle)),
            const SizedBox(width: 5),
            const Text('LIVE', style: TextStyle(
              color: Color(0xFFFF5265), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: 1)),
          ]),
          if ((widget.subtitle ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 105),
              child: Text(widget.subtitle!, maxLines: 2, textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Colors.white.withValues(alpha: .58), fontSize: 9.5)),
            ),
          ],
        ]),
        team(away),
        Container(width: 1, height: 42, color: Colors.white24,
          margin: const EdgeInsets.symmetric(horizontal: 7)),
        CastButton(
          target: _castTarget,
          onCastStarted: _onCastStarted,
          onCastOptionsOpened: _onCastStarted,
          color: Colors.white,
        ),
      ]),
    );
  }

  /// Compact playback actions and guidance directly under the match video.
  Widget _matchPlayerTools() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 31,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(
                color: Ui.card,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: Ui.line),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 14, color: Ui.redSoft),
                  const SizedBox(width: 7),
                  Expanded(
                    child: _playerHintMarquee('live'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 7),
          _IconAction(
            icon: Icons.fullscreen_rounded,
            tooltip: 'Full screen',
            onTap: _toggleLandscape,
          ),
        ],
      ),
    );
  }

  Widget _matchBody() {
    // One unified list: primary/backup fixture URLs, Matchora/provider feeds,
    // and every manually posted Fixtures JSON stream. _entries already
    // removes duplicate URLs and preserves each stream's playback headers.
    final channels = _entries;
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 104),
          children: [
            if (channels.isNotEmpty)
              ...channels.asMap().entries.map((entry) => _matchChannelTile(
                name: _sourceName(entry.key),
                url: entry.value.url,
                quality: '',
                detail: '',
                playing: entry.key == _srcIdx,
              ))
            else
              _matchEmpty('No channels are currently available for this match.'),
            if (_entries.length <= 2) ...[
              if (_relatedMatchesLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Center(child: SizedBox(
                    width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )),
                ),
              if (_relatedBasketballMatches.isNotEmpty) ...[
                _relatedMatchHeading('RELATED BASKETBALL MATCHES', _relatedBasketballMatches.length),
                for (final game in _relatedBasketballMatches)
                  _relatedBasketballTile(
                    title: '${game.home} vs ${game.away}',
                    subtitle: game.league,
                    live: game.live,
                    onTap: () => _openRelatedBasketball(game),
                  ),
              ],
              if (_relatedFootballMatches.isNotEmpty) ...[
                _relatedMatchHeading('RELATED FOOTBALL MATCHES', _relatedFootballMatches.length),
                for (final game in _relatedFootballMatches)
                  _relatedBasketballTile(
                    title: game.title,
                    subtitle: game.league,
                    live: game.phaseAt(DateTime.now()) == MatchPhase.live,
                    onTap: () => _openRelatedFootball(game),
                  ),
              ],
            ],
          ],
        ),
        if (widget.chatMatch != null)
          Positioned(
            left: 14,
            right: 14,
            bottom: 8,
            child: MatchChat(matchName: widget.chatMatch!),
          ),
      ],
    );
  }

  Widget _relatedMatchHeading(String title, int count) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
    child: Row(children: [
      Container(width: 4, height: 18, decoration: BoxDecoration(
        color: Ui.red, borderRadius: BorderRadius.circular(4))),
      const SizedBox(width: 9),
      Expanded(child: Text(title, style: const TextStyle(
        fontSize: 12, letterSpacing: .6, fontWeight: FontWeight.w900))),
      Text('$count', style: TextStyle(color: Ui.dim, fontSize: 11, fontWeight: FontWeight.w800)),
    ]),
  );

  Widget _relatedBasketballTile({
    required String title,
    required String subtitle,
    required bool live,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: Ui.card,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: live ? Ui.red.withValues(alpha: .65) : Ui.line),
          ),
          child: Row(children: [
            Container(width: 34, height: 34,
              decoration: BoxDecoration(color: Ui.red.withValues(alpha: .12), borderRadius: BorderRadius.circular(9)),
              child: Icon(Icons.sports_basketball_rounded, color: Ui.redSoft, size: 19)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
              const SizedBox(height: 3),
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Ui.muted, fontSize: 10)),
            ])),
            if (live) const Padding(
              padding: EdgeInsets.only(left: 8),
              child: Text('LIVE', style: TextStyle(color: Color(0xFFFF6477), fontSize: 9, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(width: 5),
            Icon(Icons.play_circle_outline_rounded, color: Ui.redSoft, size: 20),
          ]),
        ),
      ),
    ),
  );

  void _openRelatedBasketball(BasketballGame game) {
    final url = game.embedUrl.trim().isNotEmpty
        ? game.embedUrl.trim()
        : game.channels.first.url.trim();
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => PlayerScreen(
      title: '${game.home} vs ${game.away}',
      subtitle: 'Live Basketball · ${game.league}',
      url: url,
      referer: 'https://matchora.st/',
      isLive: true,
      matchPlayer: true,
      matchoraChannels: game.channels,
    )));
  }

  void _openRelatedFootball(Fixture game) {
    final url = game.url.trim().isNotEmpty
        ? game.url.trim()
        : game.manualStreams.first.url.trim();
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => PlayerScreen(
      title: game.title,
      subtitle: 'Live Football · ${game.league}',
      url: url,
      altUrl: game.altUrl,
      moreUrls: game.moreUrls,
      manualStreams: game.manualStreams,
      isLive: true,
      matchPlayer: true,
      chatMatch: game.title,
    )));
  }

  Widget _matchEmpty(String message) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 22),
    child: Center(child: Text(message,
      textAlign: TextAlign.center,
      style: TextStyle(color: Ui.muted, fontSize: 12))),
  );

  Widget _matchChannelTile({
    required String name,
    required String url,
    required String quality,
    required String detail,
    bool playing = false,
  }) {
    final index = _sources.indexWhere((source) => source.trim() == url.trim());
    final active = index >= 0 && index == _srcIdx;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        // Use the active palette so light themes never pair black cards
        // with black text, while dark themes retain their deep card surface.
        color: Ui.card,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: index < 0 ? null : () {
            setState(() {
              _srcIdx = index;
              _attempt = 0;
              _error = false;
            });
            _start();
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? Ui.red : Ui.line,
                width: active ? 1.4 : 1,
              ),
            ),
            child: Row(children: [
              Container(
                width: 27,
                height: 27,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Image.asset(
                  'assets/icon/icon.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.live_tv_rounded,
                    color: Colors.black87,
                    size: 21,
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Ui.text,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                    )),
                  if (detail.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Ui.muted, fontSize: 10.5)),
                  ],
                ],
              )),
              if (quality.isNotEmpty) ...[
                _matchQuality(quality),
                const SizedBox(width: 6),
              ],
              _matchQuality('FHD'),
              if (active || playing) ...[
                const SizedBox(width: 7),
                Icon(Icons.sensors_rounded, color: Ui.red, size: 17),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _matchQuality(String value) => Container(
    margin: const EdgeInsets.only(left: 3),
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
    decoration: BoxDecoration(
      border: Border.all(color: Ui.line),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(value.toUpperCase(),
      style: TextStyle(
        color: Ui.isLight ? Ui.text.withValues(alpha: .72) : Ui.muted,
        fontSize: 10,
        fontWeight: FontWeight.w900,
      )),
  );

  /// Opens a suggestion in place of the current player.
  Future<void> _openRelated(PlayerRelated r) async {
    // Stop this stream before replacing the route with the selected channel.
    try {
      await _wc.runJavaScript(_videosJs('v.pause()'));
    } catch (_) {}
    if (r.onOpen != null) {
      r.onOpen!.call();
      return;
    }
    SupportGate.guard(context, () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          title: r.title,
          subtitle: r.subtitle,
          url: r.url,
          related: widget.related,
        ),
      ));
    });
  }

  /// Slim controls (stream numbers, reload, rotate) followed by related
  /// content. Players opened without suggestions keep the title block.
  Widget _defaultBody() {
    final current = widget.url.trim();
    final related = RemoteConfig.instance.designPlayerRelatedVisible
        ? widget.related.where((r) => r.url.trim() != current).toList()
        : const <PlayerRelated>[];
    final visibleCount = _showAllRelated || related.length <= 8
        ? related.length
        : 8;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        if (RemoteConfig.instance.designPlayerControlsVisible)
          _compactControls(side: 0, top: 8),
        if (_isHighlightsOrReplay && RemoteConfig.instance.playerHintsEnabled)
          _playerHintBoard('highlights'),
        const SizedBox(height: 12),
        Text(widget.title,
            style: const TextStyle(
                fontSize: 22, height: 1.15, fontWeight: FontWeight.w900)),
        if (widget.subtitle != null) ...[
          const SizedBox(height: 5),
          Row(
            children: [
              Icon(Icons.live_tv_rounded, size: 15, color: Ui.redSoft),
              const SizedBox(width: 6),
              Text(widget.subtitle!,
                  style: TextStyle(
                      color: Ui.muted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Ui.red.withValues(alpha: .13),
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const LiveDot(size: 6),
                  const SizedBox(width: 5),
                  Text('LIVE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Ui.redSoft)),
                ]),
              ),
            ],
          ),
        ],
        if (related.isNotEmpty) ...[
          const SizedBox(height: 24),
          Row(
            children: [
              Container(
                width: 4, height: 19,
                decoration: BoxDecoration(color: Ui.red, borderRadius: BorderRadius.circular(4)),
              ),
              const SizedBox(width: 9),
              const Expanded(child: Text('RELATED TV CHANNELS',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, letterSpacing: .7))),
              Text('${related.length}', style: TextStyle(color: Ui.dim, fontSize: 12, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 12),
          for (final r in related.take(visibleCount))
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: SizedBox(height: 76, child: r.card(() => _openRelated(r))),
            ),
          if (related.length > 8)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Center(
                child: TextButton.icon(
                  onPressed: () => setState(
                      () => _showAllRelated = !_showAllRelated),
                  icon: Icon(_showAllRelated
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded),
                  label: Text(_showAllRelated
                      ? 'Show less'
                      : 'View more (' + (related.length - 8).toString() + ')'),
                  style: TextButton.styleFrom(
                    foregroundColor: Ui.redSoft,
                    textStyle: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _IconAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _IconAction(
      {required this.icon, required this.tooltip, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          width: 38,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Ui.card,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: Ui.line),
          ),
          child: Icon(icon, size: 18, color: Ui.text),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _RoundButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x99000000),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: Colors.white, size: 21),
        ),
      ),
    );
  }
}


/// A slim, continuously scrolling playback tip, similar to a broadcast ticker.
class _PlayerHintMarquee extends StatefulWidget {
  final String text;
  const _PlayerHintMarquee({required this.text});

  @override
  State<_PlayerHintMarquee> createState() => _PlayerHintMarqueeState();
}

class _PlayerHintMarqueeState extends State<_PlayerHintMarquee>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 17),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: Ui.muted,
      fontSize: 10.5,
      height: 1,
      fontWeight: FontWeight.w600,
      letterSpacing: .08,
    );
    final painter = TextPainter(
      text: TextSpan(text: widget.text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final textWidth = painter.width;
    const gap = 38.0;

    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (textWidth <= constraints.maxWidth) {
            return Align(
              alignment: Alignment.centerLeft,
              child: Text(widget.text, maxLines: 1, style: style),
            );
          }
          return SizedBox(
            height: 18,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final distance = textWidth + gap;
                return Transform.translate(
                  offset: Offset(-_controller.value * distance, 0),
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(widget.text, maxLines: 1, softWrap: false, style: style),
                        const SizedBox(width: gap),
                        Text(widget.text, maxLines: 1, softWrap: false, style: style),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
