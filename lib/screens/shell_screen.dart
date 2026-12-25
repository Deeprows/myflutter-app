import 'dart:async';

import '../models/channel.dart';
import '../models/cast_target.dart';
import '../services/stream_resolver.dart';
import '../utils/premium_gate.dart';
import 'decoder/decoder_flows.dart';
import 'decoder/decoder_movies_page.dart';
import 'basketball_screen.dart';
import '../utils/open_channel.dart';

import 'package:flutter/material.dart';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config.dart';

import '../player/mini_player.dart';
import '../services/ad_scheduler.dart';
import '../services/app_memory.dart';
import '../services/app_updater.dart';
import '../services/content_sync.dart';
import '../services/notice_service.dart';
import '../services/manual_ad_service.dart';
import '../services/subscription_service.dart';
import '../services/push_service.dart';
import '../services/remote_config.dart';
import '../theme/app_theme.dart';
import '../widgets/app_drawer.dart';
import '../widgets/brand_tag.dart';
import '../widgets/prediction_promo_card.dart';
import 'fan_thread_screen.dart';
import 'cast_screen.dart';
import 'decoder/decoder_common.dart' show DecoderMemory;
import 'fan_zone_screen.dart';
import 'fan_profile_screen.dart';
import '../services/auth_service.dart';
import 'ai_predict_screen.dart';
import 'auth_screen.dart';
import '../services/login_gate.dart';
import 'content_shortcut_screen.dart';
import 'highlights_screen.dart';
import 'live_screen.dart';
import 'movies_screen.dart';
import 'tv_screen.dart';
import 'search_screen.dart';
import '../utils/l10n.dart';

/// Live, predictions, weekly ranks, community posts and AI analysis.
class ShellScreen extends StatefulWidget {
  final VoidCallback? onHome;
  final bool threadOnly;
  final bool liveOnly;
  final int initialTab;
  final bool restoreLastTab;
  const ShellScreen({
    super.key,
    this.onHome,
    this.threadOnly = false,
    this.liveOnly = false,
    this.initialTab = 0,
    this.restoreLastTab = true,
  });

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> with WidgetsBindingObserver {
  int _index = 0;
  // Stack slots keep their old numbers so notification targets still work.
  // Main bottom bar is ordered/enabled remotely in app_config.json.
  // The dedicated Thread entry point keeps its own community navigation.
  List<int> get _order {
    if (widget.threadOnly) return const [-1, 3, 4, 6, 9, 8];
    const slots = <String, int>{
      'home': 0, 'basketball': 10, 'tv': 2, 'movies': 7,
      'thread': 3, 'search': 8,
    };
    final remote = RemoteConfig.instance;
    const featureForTab = <String, String>{
      'basketball': 'basketball',
      'tv': 'liveTv',
      'movies': 'movies',
      'thread': 'thread',
      'search': 'search',
    };
    final configured = remote.bottomBarItems.where((id) {
      final feature = featureForTab[id];
      return feature == null || remote.featureEnabled(feature);
    });
    final visible = configured.map((id) => slots[id]).whereType<int>().toList();
    // Keep a usable navigation bar if the remote file is accidentally empty.
    if (visible.isEmpty) return widget.liveOnly ? const [-1] : const [0];
    if (widget.liveOnly) {
      return visible.map((slot) => slot == 0 ? -1 : slot).toList();
    }
    return visible;
  }
  static const _tvTab = 6;
  static const _basketballTab = 10;
  static const _searchTab = 8;
  static const _profileTab = 9;
  final Set<int> _visited = {0};
  bool _profilePrompting = false;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  DateTime? _lastBack;
  Timer? _autoRefresh;
  Timer? _manualAdTimer;
  bool _manualAdShowing = false;
  bool _highlightsOpen = false;
  bool _moviesOpen = false;

  @override
  void initState() {
    super.initState();
    // Which page (if any) was open on top of the tab when the app last closed.
    PageMemory.captureLaunch();
    final lastPost = PageMemory.consume('post');
    if (lastPost != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FanThreadScreen(postId: '${lastPost['id']}'),
          ),
        );
      });
    }
    // Each entry point remembers its own selected tab.
    _index = widget.liveOnly ? 0 : (widget.threadOnly ? 3 : widget.initialTab);
    final savedTab = AppMemory.getInt(widget.threadOnly ? 'thread_tab' : 'tab');
    if (widget.restoreLastTab &&
        AuthService.instance.signedIn &&
        savedTab != null &&
        _order.contains(savedTab)) {
      _index = savedTab;
    }
    if (!_order.contains(_index)) _index = _order.first;
    _visited.add(_index);
    // A notification tap that launched the app, or one tapped while open.
    final pending = PushService.instance.tabRequest.value;
    if (pending != null) {
      // Guests stay on Live; other targets ask them to sign in first.
      final requested = AuthService.instance.signedIn ? _tabFor(pending) : 0;
      _index = _order.contains(requested) ? requested : _order.first;
      _visited.add(_index);
      AppMemory.setInt(widget.threadOnly ? 'thread_tab' : 'tab', _index);
      PushService.instance.tabRequest.value = null;
      if (pending == 1) _openHighlights();
      if (pending == 3) _openMovies();
    }
    // Restore the last open Decoder subpage as well as the ordinary app tab.
    // This runs after the shell has mounted so the Decoder route is pushed
    // onto the app's root navigator safely.
    final decoderPage = DecoderMemory.lastPage;
    // Restore a Decoder page only when the main app shell is launched.
    // Dedicated Live / Thread entry points are opened from HomeScreen during
    // normal navigation; restoring the persisted Decoder route there hijacks
    // the requested destination and makes Live appear to open Smart Decoder.
    if (!widget.liveOnly &&
        !widget.threadOnly &&
        decoderPage != null &&
        decoderPage.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).push<void>(MaterialPageRoute<void>(
          builder: (_) => CastScreen(initialPage: decoderPage),
        ));
      });
    }

    PushService.instance.tabRequest.addListener(_openRequestedTab);
    RemoteConfig.instance.changed.addListener(_onRemoteNavigationChanged);

    // Keep every list current without the person having to pull down.
    WidgetsBinding.instance.addObserver(this);
    _autoRefresh = Timer.periodic(
      const Duration(seconds: 60),
      (_) => ContentSync.request(),
    );

    unawaited(_startupFlow());
  }

  // One short pause between popups so they arrive one at a time, never
  // stacked or jumping in on top of each other.
  Future<void> _beat([int ms = 700]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Everything that greets the user on opening, strictly in order:
  /// 1. New account: profile setup (with guide) -> prediction promo card
  ///    (-> Predict page if they join).
  /// 2. App update prompt, then the admin notice.
  /// 3. Telegram invite: about 5 minutes later for new users (when idle);
  ///    returning users get it right after the start delay, as before.
  /// 4. The timed ads start counting after the steps above.
  Future<void> _startupFlow() async {
    var onboarding = false;
    try {
      final uid = AuthService.instance.user?.id ?? '';
      if (uid.isNotEmpty) {
        final prefs = await SharedPreferences.getInstance();
        onboarding = !(prefs.getBool('profile_setup_seen_$uid') ?? false);
      }
    } catch (_) {}

    if (onboarding) {
      // Keep the support/ad overlay away while they set up.
      AdScheduler.instance.hold();
      try {
        await _beat(600); // let the sign-in page finish closing
        if (mounted) await _maybeShowFirstProfile();
        await _beat();
      } finally {
        AdScheduler.instance.release();
      }
    } else {
      await _beat(2000);
    }
    if (!mounted) return;
    if (onboarding) {
      // New users are left alone first; the invite comes later, when they
      // are busy using the app and nothing else is open.
      unawaited(_telegramLater());
    } else {
      await _showTelegramInvite();
    }
    if (!mounted) return;
    await AppUpdater.instance.checkOnStart(context);
    if (!mounted) return;
    await NoticeService.instance.showOnStart(context);
    if (mounted) _scheduleManualAd();
  }

  /// Shows the Telegram invite about 5 minutes after setup, and only while
  /// the person is on a normal page (not in a player, a dialog or an ad).
  /// If something is open it waits and tries again every 30 seconds.
  Future<void> _telegramLater() async {
    await _beat(5 * 60 * 1000);
    while (mounted) {
      final idle = (ModalRoute.of(context)?.isCurrent ?? true) &&
          !_manualAdShowing &&
          !AdScheduler.instance.isShowing;
      if (idle) {
        await _showTelegramInvite();
        return;
      }
      await _beat(30 * 1000);
    }
  }

  Future<void> _showTelegramInvite() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('telegram_join_clicked') == true || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Theme(
        // The card is always dark, so everything inside uses the dark theme
        // (otherwise light-theme text colours can leak in as dark-on-dark).
        data: ThemeData.dark(useMaterial3: true),
        child: Dialog(
        backgroundColor: const Color(0xFF111827),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 26, 24, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76, height: 76,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [Color(0xFF36AEEA), Color(0xFF1677D2)]),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(Icons.telegram_rounded, color: Colors.white, size: 44),
              ),
              const SizedBox(height: 18),
              Text('Join Deeprowss on Telegram',
                textAlign: TextAlign.center,
                style: const TextStyle(inherit: false, color: Colors.white, fontSize: 22, height: 1.25, fontWeight: FontWeight.w900)),
              const SizedBox(height: 10),
              const Text('Get updates, new features, match alerts and announcements from our official community.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFB8C4D6), height: 1.45)),
              const SizedBox(height: 22),
              SizedBox(width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF229ED9),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  icon: const Icon(Icons.telegram_rounded),
                  label: const Text('JOIN TELEGRAM', style: TextStyle(fontWeight: FontWeight.w900)),
                  onPressed: () async {
                    final uri = Uri.parse(AppConfig.joinUrl);
                    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
                      await prefs.setBool('telegram_join_clicked', true);
                      if (dialogContext.mounted) Navigator.pop(dialogContext);
                    }
                  },
                )),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Maybe later', style: TextStyle(color: Color(0xFF9AA8BC))),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  void _scheduleManualAd() {
    _manualAdTimer?.cancel();
    if (!mounted || SubscriptionService.instance.isPremium) return;
    // Telegram's dialog has now appeared and been dismissed; wait two minutes.
    _manualAdTimer = Timer(const Duration(minutes: 2), () async {
      await _showManualAd();
      if (!mounted) return;
      // Repeat every ten minutes, independently of the existing support ad.
      _manualAdTimer = Timer.periodic(const Duration(minutes: 10), (_) {
        _showManualAd();
      });
    });
  }

  Future<void> _showManualAd() async {
    if (!mounted || _manualAdShowing || SubscriptionService.instance.isPremium) return;
    _manualAdShowing = true;
    try {
      await ManualAdService.instance.show(context);
    } finally {
      _manualAdShowing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) ContentSync.request(force: true);
  }

  @override
  void dispose() {
    _autoRefresh?.cancel();
    _manualAdTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    PushService.instance.tabRequest.removeListener(_openRequestedTab);
    RemoteConfig.instance.changed.removeListener(_onRemoteNavigationChanged);
    super.dispose();
  }

  void _onRemoteNavigationChanged() {
    if (!mounted || widget.threadOnly) return;
    final order = _order;
    if (!order.contains(_index)) {
      setState(() {
        _index = order.first;
        _visited.add(_index);
      });
      AppMemory.setInt('tab', _index);
    } else {
      setState(() {});
    }
  }

  void _openRequestedTab() {
    final tab = PushService.instance.tabRequest.value;
    if (tab == null) return;
    PushService.instance.tabRequest.value = null;
    final requested = _tabFor(tab);
    final target = _order.contains(requested) ? requested : _order.first;
    if (!AuthService.instance.signedIn) {
      final needsLogin = target != 0 || tab == 1 || tab == 3;
      if (mounted && needsLogin) ensureSignedIn(context);
      return;
    }
    if (mounted && target != _index) {
      setState(() {
        _index = target;
        _visited.add(target);
      });
      AppMemory.setInt(widget.threadOnly ? 'thread_tab' : 'tab', target);
    }
    if (tab == 1) _openHighlights();
    if (tab == 3) _openMovies();
  }

  // Old notification tab numbers -> the tabs that exist now.
  int _tabFor(int tab) {
    switch (tab) {
      case 3:
      case 1:
      case 2:
      case 5:
        return 0; // Highlights and Movies open on top of Live
      default:
        return tab;
    }
  }

  // Highlight notifications still open their original content after tab 1
  // becomes Fan Zone. Wait until the notification target has been assigned.
  void _openHighlights() {
    if (!RemoteConfig.instance.featureEnabled('highlights')) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Highlights are temporarily unavailable.')),
      );
      return;
    }
    if (_highlightsOpen) return;
    _highlightsOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!await ensureSignedIn(context)) {
        _highlightsOpen = false;
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const ContentShortcutScreen(
            title: 'Highlights',
            child: HighlightsScreen(),
          ),
        ),
      );
      _highlightsOpen = false;
    });
  }

  // Movie notifications open the Movies page on top of the current tab.
  void _openMovies() {
    if (!RemoteConfig.instance.featureEnabled('movies')) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Movies are temporarily unavailable.')),
      );
      return;
    }
    if (_moviesOpen) return;
    _moviesOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (!await ensureSignedIn(context)) {
        _moviesOpen = false;
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const ContentShortcutScreen(
            title: 'Movies',
            child: MoviesScreen(),
          ),
        ),
      );
      _moviesOpen = false;
    });
  }

  /// Match Smart Decoder's TV Channels action: offer Watch in App,
  /// Cast to TV / Kodi, or Send to receiver for every selected channel.
  Future<void> _decoderChannelTapped(BuildContext ctx, Channel channel) async {
    final resolved = StreamResolver.resolve(channel.url);
    final target = CastTarget(
      title: channel.name,
      url: resolved.url,
      kind: resolved.kind,
      referer: channel.referer,
      userAgent: channel.userAgent,
    );
    if (!await PremiumGate.allowTvChannel(ctx, channel.name) || !ctx.mounted) return;
    await chooseConnectivity(
      ctx,
      target,
      onWatchInApp: () => openChannelPlayer(ctx, channel),
    );
  }

  Widget _profilePage() {
    final id = AuthService.instance.user?.id ?? '';
    if (id.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text('Profile'.tr)),
        body: Center(
          child: FilledButton.icon(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AuthScreen()),
              );
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.login_rounded),
            label: const Text('Sign in'),
          ),
        ),
      );
    }
    return FanProfileScreen(key: ValueKey(id), userId: id, embedded: true);
  }

  // The first time a person taps Home, show their profile editor. After that
  // it never appears again; they use the Profile tab to edit later.
  Future<void> _maybeShowFirstProfile() async {
    if (_profilePrompting) return;
    final uid = AuthService.instance.user?.id ?? '';
    if (uid.isEmpty) return;
    _profilePrompting = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'profile_setup_seen_$uid';
      if (prefs.getBool(key) ?? false) return;
      if (!mounted) return;
      final result = await showFirstTimeProfileEditor(context, uid);
      if (result == null) return; // could not open (offline): ask next time
      await prefs.setBool(key, true);
      if (result && mounted) ContentSync.request(force: true);
      // New fans: invite them into the weekly prediction game (shown once).
      final promoKey = 'predict_promo_seen_$uid';
      if (mounted && !(prefs.getBool(promoKey) ?? false)) {
        await prefs.setBool(promoKey, true);
        final join = await showPredictionPromo(context);
        if (join == true && mounted) {
          // Open the Predict page (same one as the Predict button on the
          // Thread page), not the AI Predict tab.
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const FanZoneScreen(
                active: true,
                page: FanZonePage.predict,
                pushed: true,
              ),
            ),
          );
        }
      }
    } catch (_) {
    } finally {
      _profilePrompting = false;
    }
  }

  void _onBack() {
    final state = _scaffoldKey.currentState;
    if (state != null && state.isDrawerOpen) {
      state.closeDrawer();
      return;
    }
    if (widget.onHome != null) {
      widget.onHome!();
      return;
    }
    final now = DateTime.now();
    if (_lastBack != null &&
        now.difference(_lastBack!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Tap back more to exit'.tr),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// One bottom-bar item: icon over a single-line label. The label shrinks
  /// to fit its slot and ignores the phone's font scale, so long names such
  /// as "Match Room" never wrap or break mid-word.
  Widget _navItem(IconData icon, String label, bool selected) {
    final color = selected
        ? Ui.red
        : (Ui.isLight ? const Color(0xFF3B4250) : Ui.navOff);
    return SizedBox(
      width: 58,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: RemoteConfig.instance.designNavigationIconSize, color: color),
          SizedBox(height: RemoteConfig.instance.designDensity == 'compact' ? 2 : (RemoteConfig.instance.designDensity == 'spacious' ? 7 : 4)),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: RemoteConfig.instance.designNavigationLabelSize,
                height: 1.1,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<NavigationDestination> _navDestinations() {
    final items = <(IconData, IconData, String)>[];
    if (widget.threadOnly) {
      items.add((Icons.home_rounded, Icons.home_rounded, 'Home'));
      items.addAll([
        (Icons.forum_rounded, Icons.forum_rounded, 'Thread'.tr),
        (Icons.auto_awesome_rounded, Icons.auto_awesome_rounded, 'AI Predict'.tr),
        (Icons.groups_rounded, Icons.groups_rounded, 'Match Room'.tr),
        (Icons.person_rounded, Icons.person_rounded, 'Profile'.tr),
        (Icons.search_rounded, Icons.search_rounded, 'Search'.tr),
      ]);
    } else {
      const definitions = <String, (IconData, IconData, String)>{
        'home': (Icons.home_rounded, Icons.home_rounded, 'Home'),
        'basketball': (Icons.sports_basketball_rounded, Icons.sports_basketball_rounded, 'Basketball'),
        'tv': (Icons.live_tv_rounded, Icons.live_tv_rounded, 'TV channels'),
        'movies': (Icons.movie_rounded, Icons.movie_rounded, 'Movies'),
        'thread': (Icons.forum_rounded, Icons.forum_rounded, 'Thread'),
        'search': (Icons.search_rounded, Icons.search_rounded, 'Search'),
      };
      for (final id in RemoteConfig.instance.bottomBarItems) {
        final item = definitions[id];
        if (item == null) continue;
        final label = id == 'thread' || id == 'search' ? item.$3.tr : item.$3;
        items.add((item.$1, item.$2, label));
      }
      // Match the same safe fallback used by _order.
      if (items.isEmpty) items.add((Icons.home_rounded, Icons.home_rounded, 'Home'));
    }
    return [
      for (final it in items)
        NavigationDestination(
          icon: _navItem(it.$1, it.$3, false),
          selectedIcon: _navItem(it.$2, it.$3, true),
          label: it.$3,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawer: FootboliveDrawer(
          onHome: widget.onHome,
          // Already on Thread: the drawer entry just closes the menu.
          onThread: widget.threadOnly ? () {} : null,
        ),
        extendBody: false,
        body: SafeArea(
          top: false,
          bottom: true,
          child: Stack(
            children: [
              IndexedStack(
              index: _index,
              children: [
                const LiveScreen(),
                // Slot 1 remains reserved for the Highlights notification route.
                const SizedBox.shrink(),
                _visited.contains(2)
                    ? ContentShortcutScreen(
                        title: 'TV Channels',
                        child: TvScreen(onChannelTap: _decoderChannelTapped),
                      )
                    : const SizedBox.shrink(),
                FanZoneScreen(
                  active: _index == 3,
                  page: FanZonePage.banter,
                  threadHeader: true,
                ),
                AiPredictScreen(active: _index == 4),
                const SizedBox.shrink(),
                // Match Room: live match rooms as cards.
                _visited.contains(_tvTab)
                    ? FanZoneScreen(
                        active: _index == _tvTab,
                        page: FanZonePage.rooms,
                        embedded: true,
                      )
                    : const SizedBox.shrink(),
                _visited.contains(7)
                    ? const DecoderMoviesPage()
                    : const SizedBox.shrink(),
                _visited.contains(_searchTab)
                    ? SearchScreen(active: _index == _searchTab)
                    : const SizedBox.shrink(),
                _visited.contains(_profileTab)
                    ? _profilePage()
                    : const SizedBox.shrink(),
                _visited.contains(_basketballTab)
                    ? BasketballScreen(active: _index == _basketballTab)
                    : const SizedBox.shrink(),
              ],
            ),
            // Small brand mark on Live.
              if (_index == 0)
                const Positioned(right: 8, bottom: 6, child: BrandTag()),
            ],
          ),
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (RemoteConfig.instance.designMiniPlayerVisible) const MiniPlayer(),
            // Keep the same bottom navigation on Live Events and Thread.
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: Ui.line)),
              ),
              child: NavigationBarTheme(
                data: NavigationBarThemeData(
                  labelTextStyle: WidgetStateProperty.resolveWith<TextStyle?>(
                    (states) {
                      final on = states.contains(WidgetState.selected);
                      return TextStyle(
                        fontSize: 10,
                        height: 1.0,
                        fontWeight: on ? FontWeight.w800 : FontWeight.w700,
                        color: on ? Ui.red : Ui.navOff,
                      );
                    },
                  ),
                  iconTheme: WidgetStateProperty.resolveWith<IconThemeData?>(
                    (states) => IconThemeData(
                      size: 26,
                      color: states.contains(WidgetState.selected)
                          ? Ui.red
                          : Ui.navOff,
                    ),
                  ),
                ),
                child: NavigationBar(
                height: RemoteConfig.instance.designNavigationHeight,
                backgroundColor: Ui.isLight ? Ui.panel : Ui.bg,
                indicatorColor: Colors.transparent,
                // Labels are drawn by _navItem (auto-shrinking, one line).
                labelBehavior:
                    NavigationDestinationLabelBehavior.alwaysHide,
                selectedIndex: _order.contains(_index)
                    ? _order.indexOf(_index)
                    : 0,
                onDestinationSelected: (i) async {
                  final target = _order[i];
                  if (target == -1) {
                    widget.onHome?.call();
                    return;
                  }
                  // Live is open to everyone; every other tab needs login.
                  if (target != 0 && !AuthService.instance.signedIn) {
                    await ensureSignedIn(context);
                    return;
                  }
                  setState(() {
                    _index = target;
                    _visited.add(target);
                  });
                  AppMemory.setInt(widget.threadOnly ? 'thread_tab' : 'tab', target);
                  if (target == 3) _maybeShowFirstProfile();
                },
                destinations: _navDestinations(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
