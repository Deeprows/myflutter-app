import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../services/ad_shield.dart';
import '../services/dailymotion_check.dart';
import '../config.dart';
import '../models/fan_post_link.dart';
import '../services/embed_info.dart';
import '../services/player_html.dart';
import '../services/remote_config.dart';
import '../services/stream_resolver.dart';
import '../services/video_thumbs.dart';
import '../screens/browser_screen.dart' show openExternally;
import '../theme/app_theme.dart';
import 'viewport_autoplay.dart';

/// A lightweight play card. In the feed, tapping it opens the post (like a
/// Twitter timeline); inside the post, the video plays right there.
class FanPostVideo extends StatefulWidget {
  final String url;
  final bool inline;

  /// When set, tapping the preview calls this (e.g. open the post) instead of
  /// starting playback.
  final VoidCallback? onTapPreview;

  /// Start playing as soon as the card is shown (used on the post page).
  final bool autoPlay;

  /// Post page: tapping the preview opens the full-screen, X-style video
  /// viewer instead of playing inside the card.
  final VoidCallback? onOpenViewer;

  /// True inside the full-screen viewer: no card border/margin, the video is
  /// centred and uses the space it is given.
  final bool viewer;

  /// Play when scrolled into view and pause when scrolled away (muted, like
  /// X / Facebook). Only one video plays at a time.
  final bool autoPlayInView;

  /// Thread-page inline videos autoplay with sound; ordinary feed previews stay muted.
  final bool soundOnAutoplay;
  const FanPostVideo({
    super.key,
    required this.url,
    required this.inline,
    this.onTapPreview,
    this.autoPlay = false,
    this.onOpenViewer,
    this.viewer = false,
    this.autoPlayInView = true,
    this.soundOnAutoplay = false,
  });
  @override
  State<FanPostVideo> createState() => _FanPostVideoState();
}

class _FanPostVideoState extends State<FanPostVideo>
    with WidgetsBindingObserver {
  WebViewController? _controller;
  OverlayEntry? _fullscreenEntry;
  VoidCallback? _fullscreenHidden;
  final Set<String> _allowedSites = {};
  DateTime _startedAt = DateTime.now();
  bool _settled = false;
  static const _redirectGate = Duration(seconds: 5);
  bool _loading = false, _failed = false;

  /// False while an embed is still drawing itself: the poster picture covers
  /// the player so the viewer never sees a blank / "Loading…" page.
  bool _embedReady = true;

  /// Dailymotion says this video cannot be embedded (owner turned it off,
  /// private or removed): show a clear message instead of "Forbidden".
  bool _dmBlocked = false;

  /// True while the WebView shows a page we built ourselves (our HTML5 player
  /// for m3u8/mp4/mpd, or an embed iframe). Such a page has no reason to
  /// navigate anywhere, so every top-level hop to another site is an ad.
  bool _htmlMode = false;

  Future<void> _loadHtml(WebViewController c, String html, {String? baseUrl}) {
    _htmlMode = true;
    return c.loadHtmlString(html, baseUrl: baseUrl);
  }

  /// Same page origin the match page uses for streams (plain-http streams get
  /// an http origin so they are not blocked as mixed content).
  String _streamBase(String streamUrl) {
    if (streamUrl.toLowerCase().startsWith('http://')) {
      return AppConfig.playerOrigin.replaceFirst('https://', 'http://');
    }
    return AppConfig.playerOrigin;
  }
  String get _url => fanVideoUrl(widget.url);

  // Shape of the video box (width / height). Starts from a guess based on the
  // link (Shorts are portrait) and follows the real video once
  // the player can measure it. [_manualRatio] wins when the viewer picks a shape.
  late EmbedInfo _info = embedInfoFor(widget.url);
  late double _ratio = _info.ratio;
  double? _manualRatio;

  static const _shapes = [kLandscape, 1.0, kPortrait];

  void _cycleShape() {
    final cur = _manualRatio ?? _ratio;
    var nearest = 0;
    for (var i = 1; i < _shapes.length; i++) {
      if ((_shapes[i] - cur).abs() < (_shapes[nearest] - cur).abs()) nearest = i;
    }
    setState(() => _manualRatio = _shapes[(nearest + 1) % _shapes.length]);
  }

  void _onMeasured(String message) {
    if (_manualRatio != null) return;
    final parts = message.split('x');
    if (parts.length != 2) return;
    final w = double.tryParse(parts[0]), h = double.tryParse(parts[1]);
    if (w == null || h == null || w <= 0 || h <= 0) return;
    final r = (w / h).clamp(0.4, 2.4).toDouble();
    if ((r - _ratio).abs() > 0.02 && mounted) setState(() => _ratio = r);
  }

  String _iframeHtml(String src, {String script = '', bool scroll = false}) {
    final safe = const HtmlEscape(HtmlEscapeMode.attribute).convert(src);
    return '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1"></head><body style="margin:0;background:#000"><iframe src="$safe" style="position:fixed;inset:0;width:100%;height:100%;border:0" allow="autoplay; encrypted-media; fullscreen; picture-in-picture; clipboard-write" allowfullscreen scrolling="${scroll ? 'yes' : 'no'}"></iframe>$script</body></html>';
  }

  /// X's video-only widget renders the attached clip without the surrounding
  /// post text, author header, or engagement controls. The standard Tweet.html
  /// iframe intentionally renders the complete post, so it must not be used
  /// for this player.
  String _twitterVideoHtml(String id) {
    final postUrl = 'https://x.com/i/status/$id';
    final safeUrl = const HtmlEscape(HtmlEscapeMode.attribute).convert(postUrl);
    return '''<!doctype html>
<html><head>
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<style>html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden}
.twitter-video{margin:0!important;max-width:100%!important}
blockquote.twitter-video,blockquote.twitter-video a{color:transparent!important;text-decoration:none!important;font-size:0!important}</style>
</head><body>
<blockquote class="twitter-video" data-theme="dark" data-lang="en" data-media-max-width="560">
<a href="$safeUrl">&nbsp;</a>
</blockquote>
<script async src="https://platform.twitter.com/widgets.js" charset="utf-8"></script>
$_tweetSizeScript
$_tweetReadyScript
</body></html>''';
  }

  /// X's embed tells its page how big the post is. Forward that as a size so
  /// the box fits the post (video included) instead of a fixed guess.
  /// Tells the app when X's player iframe has really appeared, so the poster
  /// picture stays visible until then (no "Loading video…" flash).
  static const _tweetReadyScript = r'''<script>
(function () {
  var n = 0;
  var t = setInterval(function () {
    n++;
    if (document.querySelector('iframe')) {
      clearInterval(t);
      setTimeout(function () { try { DwPlayer.postMessage('ready'); } catch (x) {} }, 500);
    } else if (n > 80) { clearInterval(t); }
  }, 150);
})();
</script>''';

  static const _tweetSizeScript = r'''<script>
window.addEventListener('message', function (e) {
  try {
    var d = e.data;
    if (typeof d === 'string') d = JSON.parse(d);
    var p = d && d['twttr.embed'];
    if (p && p.method === 'twttr.private.resize' && p.params && p.params[0]) {
      var o = p.params[0];
      if (o.width > 0 && o.height > 0) {
        FanSize.postMessage(Math.round(o.width) + 'x' + Math.round(o.height));
      }
    }
  } catch (x) {}
});
</script>''';

  // ---------------------------------------------------------------- thumbnail
  // Real poster picture (YouTube / Vimeo / Dailymotion / X) so the card looks
  // like a Twitter timeline video before it starts.
  VideoThumb? _thumb;
  double? _thumbRatio;

  void _loadThumb() {
    if (_nativeEligible) return; // the native player shows the first frame
    VideoThumbs.lookup(widget.url, _info.kind).then((t) {
      if (!mounted || t == null) return;
      setState(() {
        _thumb = t;
        _thumbRatio = t.ratio;
        if (t.ratio != null && _manualRatio == null && _controller == null) {
          _ratio = t.ratio!.clamp(0.4, 2.4).toDouble();
        }
      });
    });
  }

  // ------------------------------------------------- native (ExoPlayer) video
  // Direct files (mp4, webm...) and HLS / DASH streams play in Android's own
  // player: sharp full-resolution picture (adaptive streams pick the best
  // quality), the real video shape from the first frame, muted looping
  // autoplay in the feed, a mute button and a time badge - like X. If a host
  // refuses the native player we fall back to the web player below.
  static bool _soundOn = false; // remembered between videos, like X

  late final StreamKind _streamKind = StreamResolver.resolve(_url).kind;
  VideoPlayerController? _vp;
  bool _vpFailed = false, _vpReady = false, _vpInitializing = false, _wantPlay = false;

  bool get _nativeEligible =>
      !_vpFailed &&
      (_streamKind == StreamKind.hls ||
          _streamKind == StreamKind.video ||
          _streamKind == StreamKind.dash);

  VideoFormat? get _vpFormat {
    switch (_streamKind) {
      case StreamKind.hls:
        return VideoFormat.hls;
      case StreamKind.dash:
        return VideoFormat.dash;
      default:
        return null;
    }
  }

  Future<void> _initNative({bool play = false}) async {
    if (!mounted) return;
    if (play) _wantPlay = true;
    if (_vp != null) {
      _applyNativePlay();
      return;
    }
    if (_vpInitializing) return;
    _vpInitializing = true;
    setState(() {});
    final stream = StreamResolver.resolve(_url);
    final c = VideoPlayerController.networkUrl(
      Uri.parse(stream.url),
      formatHint: _vpFormat,
      httpHeaders: {
        'User-Agent': AppConfig.userAgent,
        'Referer': AppConfig.playerOrigin,
      },
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: !widget.viewer),
    );
    _vp = c;
    try {
      await c.initialize().timeout(const Duration(seconds: 20));
      if (!mounted || _vp != c) {
        if (_vp != c) unawaited(c.dispose());
        return;
      }
      await c.setLooping(true);
      await c.setVolume(widget.viewer || widget.autoPlay || _soundOn || (widget.autoPlayInView && widget.soundOnAutoplay) ? 1 : 0);
      c.addListener(_onVpTick);
      final ar = c.value.aspectRatio;
      if (_manualRatio == null && ar.isFinite && ar > 0) {
        _ratio = ar.clamp(0.4, 2.4).toDouble();
      }
      _vpInitializing = false;
      setState(() => _vpReady = true);
      _applyNativePlay();
    } catch (_) {
      _vpInitializing = false;
      _nativeFailed();
    }
  }

  void _onVpTick() {
    final c = _vp;
    if (c != null && c.value.hasError) _nativeFailed();
  }

  void _nativeFailed() {
    if (_vpFailed) return;
    final wasPlaying = _wantPlay;
    _releaseNative(notify: false);
    _vpFailed = true;
    if (!mounted) return;
    setState(() {});
    // Hand over to the web player (handles referer-locked hosts, odd files).
    if (wasPlaying || widget.autoPlay) _play(muted: !(widget.viewer || widget.autoPlay || (widget.autoPlayInView && widget.soundOnAutoplay)));
  }

  void _applyNativePlay() {
    final c = _vp;
    if (c == null || !_vpReady) return;
    if (_wantPlay) {
      unawaited(c.play());
    } else {
      unawaited(c.pause());
    }
  }

  void _releaseNative({bool notify = true}) {
    final c = _vp;
    _vp = null;
    _vpReady = false;
    _vpInitializing = false;
    if (c != null) {
      c.removeListener(_onVpTick);
      unawaited(c.dispose().catchError((Object _) {}));
    }
    if (notify && mounted) setState(() {});
  }

  void _toggleNativeSound() {
    final c = _vp;
    if (c == null) return;
    final on = c.value.volume > 0;
    unawaited(c.setVolume(on ? 0 : 1));
    if (!widget.viewer) _soundOn = !on;
  }

  void _onNativeTap() {
    final cb = widget.viewer ? null : (widget.onTapPreview ?? widget.onOpenViewer);
    if (cb != null) {
      cb();
      return;
    }
    final c = _vp;
    if (c == null) return;
    if (c.value.isPlaying) {
      _wantPlay = false;
      _userStopped = true;
      unawaited(c.pause());
    } else {
      _wantPlay = true;
      _userStopped = false;
      unawaited(c.play());
    }
  }

  String _fmtDuration(Duration d) {
    if (d.isNegative) d = Duration.zero;
    final m = d.inMinutes, s = d.inSeconds.remainder(60);
    final two = s.toString().padLeft(2, '0');
    if (d.inHours > 0) return '${d.inHours}:${(m % 60).toString().padLeft(2, '0')}:$two';
    return '$m:$two';
  }

  Widget _pill(Widget child) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: const Color(0xB3000000),
      borderRadius: BorderRadius.circular(6),
    ),
    child: child,
  );

  Widget _roundButton(IconData icon, VoidCallback onTap, {double size = 34, double iconSize = 18}) =>
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: const BoxDecoration(color: Color(0xB3000000), shape: BoxShape.circle),
          child: Icon(icon, color: Colors.white, size: iconSize),
        ),
      );

  Widget _nativeOverlay(VideoPlayerValue v) {
    final dur = v.duration;
    final live = dur == Duration.zero || dur.inHours >= 6;
    final shown = live ? null : (v.isPlaying ? dur - v.position : dur);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!v.isPlaying && !v.isBuffering)
          Center(
            child: Container(
              width: 60,
              height: 60,
              decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
              child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
            ),
          ),
        if (v.isBuffering)
          const Center(
            child: SizedBox(
              width: 34,
              height: 34,
              child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
            ),
          ),
        if (!widget.viewer)
          Positioned(
            left: 10,
            bottom: 12,
            child: _pill(Text(
              live ? 'LIVE' : _fmtDuration(shown!),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            )),
          ),
        Positioned(
          right: 10,
          bottom: widget.viewer ? 30 : 10,
          child: _roundButton(
            v.volume > 0 ? Icons.volume_up_rounded : Icons.volume_off_rounded,
            _toggleNativeSound,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: VideoProgressIndicator(
            _vp!,
            allowScrubbing: widget.viewer,
            padding: widget.viewer
                ? const EdgeInsets.symmetric(vertical: 10)
                : EdgeInsets.zero,
            colors: const VideoProgressColors(
              playedColor: Colors.white,
              bufferedColor: Color(0x55FFFFFF),
              backgroundColor: Color(0x33FFFFFF),
            ),
          ),
        ),
      ],
    );
  }

  Widget _nativeView() {
    final c = _vp!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onNativeTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          Center(
            child: AspectRatio(
              aspectRatio: c.value.aspectRatio > 0 ? c.value.aspectRatio : _ratio,
              child: VideoPlayer(c),
            ),
          ),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (_, v, __) => _nativeOverlay(v),
          ),
        ],
      ),
    );
  }

  void _startPlayback() {
    if (_nativeEligible) {
      _userStopped = false;
      _initNative(play: true);
    } else {
      _play();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_viewportMode) AutoPlayCoordinator.winner.addListener(_onWinner);
    _loadThumb();
    if (widget.autoPlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller == null && _vp == null) _startPlayback();
      });
    }
  }

  /// Viewport autoplay is for cards inside a scrolling list (feed / thread),
  /// not the full-screen viewer or the composer preview.
  bool get _viewportMode =>
      widget.autoPlayInView && !widget.viewer && !widget.autoPlay;

  bool _userStopped = false;

  void _onVisible(double f) {
    if (!_viewportMode) return;
    AutoPlayCoordinator.report(this, f);
    if (f <= 0.05) _userStopped = false; // scrolled away: allow replay later
    if (_nativeEligible) {
      // Load frame one (thumbnail + real shape) as the card nears the screen,
      // free the decoder once it is fully scrolled away.
      if (f > 0.05 && _vp == null && !_vpInitializing) {
        _initNative();
      } else if (f <= 0 && _vp != null) {
        _wantPlay = false;
        _releaseNative();
      }
    }
  }

  void _onWinner() {
    if (!mounted) return;
    final mine = AutoPlayCoordinator.winner.value == this;
    if (_nativeEligible) {
      if (mine && !_userStopped) {
        _initNative(play: true);
      } else if (!mine) {
        _wantPlay = false;
        _vp?.pause();
      }
      return;
    }
    if (mine && _controller == null && !_userStopped && !_failed) {
      _play(muted: !widget.soundOnAutoplay);
    } else if (!mine && _controller != null) {
      _stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _stop();
    } else if (_viewportMode) {
      _onWinner();
    } else if (_vp != null && !_userStopped && (widget.viewer || widget.autoPlay)) {
      _wantPlay = true;
      _applyNativePlay();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.of(context)) {
      _stop();
    } else if (_viewportMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onWinner());
    }
  }

  Future<void> _restoreSystemUi() async {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _showFullscreen(Widget child, void Function() onHidden) {
    if (!mounted || _fullscreenEntry != null) return;
    _fullscreenHidden = onHidden;
    _fullscreenEntry = OverlayEntry(
      builder: (_) => Positioned.fill(
        child: Material(
          color: Colors.black,
          child: SafeArea(
            left: false, right: false, top: false, bottom: false,
            child: SizedBox.expand(child: child),
          ),
        ),
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_fullscreenEntry!);
    unawaited(SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  void _hideFullscreen() {
    final entry = _fullscreenEntry;
    if (entry == null) return;
    _fullscreenEntry = null;
    _fullscreenHidden = null;
    entry.remove();
    entry.dispose();
    unawaited(_restoreSystemUi());
  }

  void _backFromFullscreen() {
    _fullscreenHidden?.call();
    _hideFullscreen();
  }

  NavigationDecision _navigation(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) return NavigationDecision.prevent;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'about' || scheme == 'data' || scheme == 'blob') {
      return NavigationDecision.navigate;
    }
    if (scheme != 'http' && scheme != 'https') return NavigationDecision.prevent;
    if (!request.isMainFrame) {
      return AdShield.isAdSubframe(request.url)
          ? NavigationDecision.prevent : NavigationDecision.navigate;
    }
    if (AdShield.isAdUrl(request.url)) return NavigationDecision.prevent;
    final host = uri.host.toLowerCase();
    final isYoutube = host == 'youtube.com' || host.endsWith('.youtube.com') ||
        host == 'youtu.be' || host.endsWith('.youtu.be');
    if (isYoutube && !uri.path.startsWith('/embed/')) {
      String? id;
      if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
        id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
      } else {
        id = uri.queryParameters['v'];
        if ((id == null || id.isEmpty) && uri.pathSegments.length > 1 &&
            ['shorts', 'live'].contains(uri.pathSegments.first)) id = uri.pathSegments[1];
      }
      if (id != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) {
        unawaited(_controller?.loadRequest(Uri.https(
          'www.youtube-nocookie.com', '/embed/$id',
          const {'autoplay':'1','playsinline':'1','rel':'0','controls':'1'},
        )) ?? Future<void>.value());
      }
      return NavigationDecision.prevent;
    }
    // Our own player / iframe page never needs to leave itself: any top-level
    // jump to another site (ad redirect, "open in browser") is dropped.
    if (_htmlMode) {
      final ytEmbed = (host == 'youtube-nocookie.com' || host == 'www.youtube-nocookie.com' ||
              host == 'www.youtube.com') &&
          uri.path.startsWith('/embed/');
      return ytEmbed ? NavigationDecision.navigate : NavigationDecision.prevent;
    }
    final site = _siteOf(host);
    if (!_settled && DateTime.now().difference(_startedAt) < _redirectGate) {
      _allowedSites.add(site);
      return NavigationDecision.navigate;
    }
    if (_allowedSites.contains(site) ||
        site == _siteOf(Uri.parse(AppConfig.playerOrigin).host)) {
      return NavigationDecision.navigate;
    }
    // Drop top-level ad/affiliate hand-offs. Embedded media frames remain allowed.
    return NavigationDecision.prevent;
  }

  String _siteOf(String host) {
    final parts = host.toLowerCase().split('.');
    return parts.length < 2 ? host.toLowerCase() : parts.sublist(parts.length - 2).join('.');
  }

  void _stop() {
    _backFromFullscreen();
    if (_vp != null) {
      _wantPlay = false;
      unawaited(_vp!.pause());
    }
    final c = _controller;
    if (c != null) {
      _controller = null;
      unawaited(c.loadHtmlString('<html></html>').catchError((Object _) {}));
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    AutoPlayCoordinator.winner.removeListener(_onWinner);
    AutoPlayCoordinator.remove(this);
    WidgetsBinding.instance.removeObserver(this);
    _backFromFullscreen();
    unawaited(_restoreSystemUi());
    _releaseNative(notify: false);
    final c = _controller;
    if (c != null)
      unawaited(c.loadHtmlString('<html></html>').catchError((Object _) {}));
    super.dispose();
  }

  /// 0 = app player origin, 1 = same origin but no Referer, 2 = stream's own
  /// origin (see the match player page).
  int _attempt = 0;

  /// Embed pages: 0 = iframe on a page presenting as the player origin,
  /// 1 = direct with that origin as Referer, 2 = direct, no Referer.
  /// Tapping "Retry video" after a failure tries the next one.
  int _embedMode = 0;

  String _embedBase(String url, String origin) => url.toLowerCase().startsWith('http://')
      ? origin.replaceFirst('https://', 'http://')
      : origin;

  void _playTap() {
    _userStopped = false;
    if (_failed) _embedMode = (_embedMode + 1) % 4;
    _startPlayback();
  }

  bool get _ownOrigin => _attempt >= 2;

  String _streamOrigin(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return AppConfig.playerOrigin;
    return '${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}/';
  }

  bool _muted = false;

  Future<void> _play({int attempt = 0, bool muted = false}) async {
    _attempt = attempt;
    _muted = muted;
    setState(() {
      _loading = true;
      _failed = false;
      _dmBlocked = false;
      _embedReady = false;
    });
    // Never keep the cover up forever (slow hosts, odd embeds).
    Future<void>.delayed(const Duration(seconds: 10), () {
      if (mounted && !_embedReady) setState(() => _embedReady = true);
    });
    var stream = StreamResolver.resolve(_url);
    final initialUri = Uri.tryParse(_url);
    _startedAt = DateTime.now();
    _settled = false;
    _htmlMode = false;
    _allowedSites
      ..clear()
      ..add(_siteOf(initialUri?.host ?? ''));
    final c = WebViewController();
    c
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel('FanSize', onMessageReceived: (m) => _onMeasured(m.message))
      ..addJavaScriptChannel('DwPlayer', onMessageReceived: (m) {
        if (m.message == 'ready') {
          if (mounted && !_embedReady) setState(() => _embedReady = true);
        } else if (m.message == 'fail' && _attempt < 2 && mounted) {
          _play(attempt: _attempt + 1, muted: _muted);
        }
      })
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            c.runJavaScript(AdShield.adShieldJs).catchError((_) {});
          },
          onProgress: (_) {
            // Like the match page: keep sweeping pop-ups / click-catchers
            // while an embed page is loading (our own player page needs none).
            if (!_htmlMode) c.runJavaScript(AdShield.adShieldJs).catchError((_) {});
          },
          onPageFinished: (_) {
            _settled = true;
            c.runJavaScript(AdShield.adShieldJs).catchError((_) {});
            c.runJavaScript(embedSizeJs).catchError((_) {});
            if (_muted) {
              c.runJavaScript("document.querySelectorAll('video').forEach(function(v){v.muted=true;v.play&&v.play().catch(function(){});});").catchError((_) {});
            }
            if (mounted) {
              setState(() {
                _loading = false;
                if (_info.kind != EmbedKind.twitter) _embedReady = true;
              });
            }
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame == true && mounted)
              setState(() {
                _failed = true;
                _loading = false;
              });
          },
          onNavigationRequest: _navigation,
        ),
      );
    if (!mounted) return;
    setState(() => _controller = c);
    final platform = c.platform;
    if (platform is AndroidWebViewController) {
      unawaited(platform.setMediaPlaybackRequiresUserGesture(false));
      platform.setCustomWidgetCallbacks(
        onShowCustomWidget: _showFullscreen,
        onHideCustomWidget: _hideFullscreen,
      );
      final cookies = WebViewCookieManager().platform;
      if (cookies is AndroidWebViewCookieManager) {
        unawaited(cookies.setAcceptThirdPartyCookies(platform, true));
      }
    }
    try {
      // Browser-like agent (no "wv"): X serves its full player to it instead
      // of an "open the app" page.
      await c.setUserAgent(AppConfig.userAgent);
      if (_info.kind == EmbedKind.twitter) {
        final id = tweetIdFrom(_url);
        if (id == null) throw const FormatException('Invalid X post URL');
        // Use X's dedicated video widget instead of Tweet.html. Tweet.html
        // displays the entire post (author, text and actions) around the clip.
        _ratio = _thumbRatio ?? kLandscape;
        await _loadHtml(c, _twitterVideoHtml(id),
          baseUrl: 'https://platform.twitter.com',
        );
        return;
      } else if (_info.kind == EmbedKind.vimeo && initialUri != null) {
        final id = _vimeoId(initialUri);
        if (id == null) throw FormatException('Invalid Vimeo video URL');
        await _loadHtml(c, 
          _iframeHtml('https://player.vimeo.com/video/$id?autoplay=1&title=0&byline=0&portrait=0${_muted ? '&muted=1' : ''}'),
          baseUrl: AppConfig.embedOrigin,
        );
        return;
      } else if (_info.kind == EmbedKind.dailymotion && initialUri != null) {
        final id = _dailymotionId(initialUri);
        if (id == null) throw FormatException('Invalid Dailymotion video URL');
        if (await DailymotionCheck.check(id) == DailymotionEmbed.blocked) {
          if (!mounted || _controller != c) return;
          setState(() {
            _dmBlocked = true;
            _failed = true;
            _loading = false;
          });
          return;
        }
        if (!mounted || _controller != c) return;
        await _loadHtml(c,
          _iframeHtml(DailymotionCheck.playerUrl(id) + (_muted ? '&mute=1' : '')),
          baseUrl: AppConfig.embedOrigin,
        );
        return;
      }
      if (_attempt == 0 &&
          stream.kind == StreamKind.embed &&
          _youtubeId(initialUri) == null &&
          _info.kind == EmbedKind.generic) {
        // Direct link without a file extension: ask the server what it is.
        final k = await StreamResolver.sniff(stream.url);
        if (!mounted || _controller != c) return;
        if (k != null) stream = ResolvedStream(stream.url, k);
      }
      final youtubeId = _youtubeId(initialUri);
      if (youtubeId != null) {
        await _loadHtml(c, 
          '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1"></head><body style="margin:0;background:#000"><iframe src="https://www.youtube-nocookie.com/embed/$youtubeId?autoplay=1&playsinline=1&rel=0&controls=1${_muted ? '&mute=1' : ''}" style="position:fixed;inset:0;width:100%;height:100%;border:0" allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></body></html>',
          baseUrl: 'https://www.youtube-nocookie.com',
        );
      } else if (stream.usesHtmlPlayer) {
        await c.setUserAgent(AppConfig.userAgent);
        await _loadHtml(c,
          buildPlayerHtml(stream, lowQuality: false, noReferrer: _attempt == 1),
          baseUrl: _ownOrigin ? _streamOrigin(stream.url) : _streamBase(stream.url),
        );
      } else if (Uri.parse(_url).host == 'www.youtube.com' &&
          Uri.parse(_url).path.startsWith('/embed/')) {
        final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(_url);
        await _loadHtml(c, 
          '<html><meta name="viewport" content="width=device-width,initial-scale=1"><body style="margin:0;background:black"><iframe src="$src" style="border:0;width:100%;height:100%" allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe></body></html>',
          baseUrl: AppConfig.embedOrigin,
        );
      } else {
        // Embed page: same desktop-like agent as the match page's player.
        await c.setUserAgent(AppConfig.userAgent);
        final target = stream.kind == StreamKind.invalid ? _url : stream.url;
        if (_embedMode <= 1 && stream.kind == StreamKind.embed) {
          final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(target);
          await _loadHtml(c,
            '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1"></head><body style="margin:0;background:#000"><iframe src="$src" style="position:fixed;inset:0;width:100%;height:100%;border:0" allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></body></html>',
            baseUrl: _embedBase(
                target,
                _embedMode == 0
                    ? RemoteConfig.instance.embedPageOrigin
                    : RemoteConfig.instance.altEmbedPageOrigin),
          );
        } else {
          _htmlMode = false;
          if (_embedMode == 2 && stream.kind == StreamKind.embed) {
            await c.loadRequest(Uri.parse(target), headers: {
              'Referer': _embedBase(target, RemoteConfig.instance.embedPageOrigin)
            });
          } else {
            await c.loadRequest(Uri.parse(target));
          }
        }
      }
    } catch (_) {
      if (mounted)
        setState(() {
          _failed = true;
          _loading = false;
        });
    }
  }


  String? _vimeoId(Uri? uri) {
    if (uri == null) return null;
    final match = RegExp(r'/(?:video/)?(\d{6,})').firstMatch(uri.path);
    return match?.group(1);
  }

  String? _dailymotionId(Uri? uri) => DailymotionCheck.idFrom(uri);

  String? _youtubeId(Uri? uri) {
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (!(host == 'youtube.com' || host.endsWith('.youtube.com') || host == 'youtu.be')) return null;
    String? id;
    if (host == 'youtu.be') {
      id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : null;
    } else if (uri.pathSegments.length > 1 && ['embed','shorts','live'].contains(uri.pathSegments.first)) {
      id = uri.pathSegments[1];
    } else {
      id = uri.queryParameters['v'];
    }
    return id != null && RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id) ? id : null;
  }

  String get _playLabel {
    if (_failed) return 'Retry video';
    switch (_info.kind) {
      case EmbedKind.twitter:
        return 'Play X video';
      case EmbedKind.vimeo:
        return 'Play Vimeo video';
      case EmbedKind.dailymotion:
        return 'Play Dailymotion video';
      case EmbedKind.filemoon:
        return 'Play Filemoon video';
      case EmbedKind.hls:
        return 'Play HLS stream';
      case EmbedKind.direct:
        return 'Play video';
      default:
        return 'Play video';
    }
  }

  Widget _blockedCard() => ColoredBox(
    color: const Color(0xFF171A20),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.block_rounded, color: Colors.white70, size: 34),
            const SizedBox(height: 8),
            const Text(
              'The owner of this Dailymotion video does not allow it to be '
              'played outside Dailymotion.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 13, height: 1.35),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => openExternally(widget.url),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Open on Dailymotion'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _thumbImage(VideoThumb t) {
    final fit = _ratio < 1 ? BoxFit.contain : BoxFit.cover;
    Widget dark() => const ColoredBox(color: Color(0xFF171A20));
    return CachedNetworkImage(
      imageUrl: t.url,
      fit: fit,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, __) => dark(),
      errorWidget: (_, __, ___) => t.fallback == null
          ? dark()
          : CachedNetworkImage(
              imageUrl: t.fallback!,
              fit: fit,
              placeholder: (_, __) => dark(),
              errorWidget: (_, __, ___) => dark(),
            ),
    );
  }

  Widget _preview() {
    if (_dmBlocked) return _blockedCard();
    final t = _thumb;
    return InkWell(
      onTap: widget.viewer
          ? _playTap
          : (widget.onTapPreview ?? widget.onOpenViewer ?? _playTap),
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [
          const ColoredBox(color: Color(0xFF171A20)),
          if (t != null) _thumbImage(t),
          // Soft bottom shade so the badge / play button stay readable.
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x00000000), Color(0x66000000)],
              ),
            ),
          ),
          Center(
            child: _vpInitializing || _loading
                ? const SizedBox(
                    width: 34,
                    height: 34,
                    child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: const BoxDecoration(
                          color: Color(0x99000000),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          _failed ? Icons.refresh_rounded : Icons.play_arrow_rounded,
                          size: 40,
                          color: Colors.white,
                        ),
                      ),
                      if (_failed) ...[
                        const SizedBox(height: 8),
                        Text(
                          _playLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            shadows: [Shadow(blurRadius: 5, color: Colors.black)],
                          ),
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _content() {
    if (_vp != null && _vpReady) return _nativeView();
    if (_controller != null && !_failed) return _player();
    return _preview();
  }

  Widget _player() => Stack(
    children: [
      WebViewWidget(controller: _controller!),
      if (!_embedReady)
        Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFF171A20)),
              if (_thumb != null) _thumbImage(_thumb!),
              const ColoredBox(color: Color(0x55000000)),
              const Center(
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      if (_loading && _embedReady) const LinearProgressIndicator(),
      Positioned(
        top: widget.viewer ? null : 4,
        bottom: widget.viewer ? 4 : null,
        right: 4,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.viewer) ...[
            IconButton.filled(
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
              ),
              onPressed: _cycleShape,
              tooltip: 'Change video shape',
              icon: const Icon(Icons.aspect_ratio_rounded, size: 18),
            ),
            const SizedBox(width: 4),
            IconButton.filled(
              visualDensity: VisualDensity.compact,
              style: IconButton.styleFrom(
                backgroundColor: Colors.black54,
                foregroundColor: Colors.white,
              ),
              onPressed: () {
                _userStopped = true;
                _stop();
              },
              tooltip: 'Stop video',
              icon: const Icon(Icons.close, size: 18),
            ),
            ],
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    // In the feed keep tall (portrait) videos from taking over the screen;
    // on the post page they can use most of it.
    final maxFraction = widget.onTapPreview != null ? 0.66 : 0.82;
    if (widget.viewer) {
      return PopScope(
        canPop: _fullscreenEntry == null,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop && _fullscreenEntry != null) _backFromFullscreen();
        },
        child: ColoredBox(
          color: Colors.black,
          child: LayoutBuilder(
            builder: (context, box) {
              final w = box.maxWidth.isFinite ? box.maxWidth : screen.width;
              final maxH = box.maxHeight.isFinite ? box.maxHeight : screen.height;
              final h = (w / (_manualRatio ?? _ratio))
                  .clamp(w * 0.45, math.max(w * 0.45, maxH * 0.92))
                  .toDouble();
              return Center(
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  child: SizedBox(
                    width: w,
                    height: h,
                    child: _content(),
                  ),
                ),
              );
            },
          ),
        ),
      );
    }
    final card = PopScope(
      canPop: _fullscreenEntry == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _fullscreenEntry != null) _backFromFullscreen();
      },
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 2),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.black,
          border: Border.all(color: Ui.line),
          borderRadius: BorderRadius.circular(16),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final w = box.maxWidth.isFinite ? box.maxWidth : screen.width;
            final maxH = math.max(w * 0.5, screen.height * maxFraction);
            final h = (w / (_manualRatio ?? _ratio)).clamp(w * 0.45, maxH).toDouble();
            return AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: w,
                height: h,
                child: _content(),
              ),
            );
          },
        ),
      ),
    );
    return _viewportMode
        ? ViewportWatcher(onVisible: _onVisible, child: card)
        : card;
  }
}
