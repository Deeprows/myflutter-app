import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/login_gate.dart';
import '../services/feed_service.dart';
import '../services/remote_config.dart';
import '../models/ticker.dart';
import '../widgets/news_ticker.dart';
import '../theme/app_theme.dart';
import '../widgets/app_drawer.dart';
import '../services/subscription_service.dart';
import '../services/auth_service.dart';
import 'auth_screen.dart';
import 'plans_screen.dart';
import 'cast_screen.dart';
import 'shell_screen.dart';

/// First in-app page shown after the launch splash and authentication restore.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  DateTime? _lastBack;
  TickerData _ticker = TickerData.empty;
  bool _festiveDialogShowing = false;
  final _subscription = SubscriptionService.instance;

  @override
  void initState() {
    super.initState();
    _loadHomeTicker();
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkFestiveWelcome());
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _checkFestiveWelcome() async {
    if (!mounted || _festiveDialogShowing) return;
    _festiveDialogShowing = true;
    final prefs = await SharedPreferences.getInstance();
    final key = 'festive_offer_popup_seen_v2';
    if (prefs.getBool(key) == true || !mounted) {
      _festiveDialogShowing = false;
      return;
    }
    await prefs.setBool(key, true);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: const Color(0xFFFFD889).withValues(alpha: .65)),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF243C35), Color(0xFF111D1A), Color(0xFF171923)],
            ),
            boxShadow: [
              BoxShadow(color: Colors.black.withValues(alpha: .35), blurRadius: 30, offset: const Offset(0, 14)),
            ],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 66, height: 66,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFFFFD889).withValues(alpha: .16),
                border: Border.all(color: const Color(0xFFFFD889).withValues(alpha: .5)),
              ),
              child: const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFD889), size: 34),
            ),
            const SizedBox(height: 16),
            const Text('A festive gift for you!',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFFFE4AE), fontSize: 23, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            const Text(
              AuthService.instance.signedIn
                  ? 'Celebrate the season with 15 days of Deeprowss Premium, on us! Your complimentary access is being added to your account.'
                  : 'Celebrate the season with 15 days of Deeprowss Premium, on us! Sign up for free and your Premium gift will be added automatically.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: 14, height: 1.5, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 10),
            const Text('Enjoy uninterrupted entertainment, Premium movies and Smart Decoder benefits. Happy holidays!',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFD5E1DA), fontSize: 12.5, height: 1.45)),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.of(dialogContext).pop();
                  unawaited(_claimFestiveGift());
                },
                icon: const Icon(Icons.workspace_premium_rounded),
                label: Text(AuthService.instance.signedIn ? 'View my Premium' : 'Sign up & claim 15 days'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFFD889),
                  foregroundColor: const Color(0xFF1B2923),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900),
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Enjoy Deeprowss', style: TextStyle(color: Color(0xFFD5E1DA), fontWeight: FontWeight.w700)),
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
    await _subscription.refresh(force: true);
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PlansScreen()),
    );
  }

  Widget _festiveOfferCard() {
    final days = DateTime(2027, 1, 11)
        .difference(DateTime.now())
        .inSeconds;
    final daysToGo = days <= 0 ? 0 : (days / Duration.secondsPerDay).ceil();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _claimFestiveGift,
          child: Ink(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFFFFD889).withValues(alpha: .65)),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF244237), Color(0xFF14231E), Color(0xFF171923)],
              ),
            ),
            child: Row(children: [
              Container(
                width: 48, height: 48,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFD889).withValues(alpha: .16),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFD889), size: 26),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('YOUR FESTIVE PREMIUM GIFT',
                  style: TextStyle(color: Color(0xFFFFE4AE), fontSize: 11, fontWeight: FontWeight.w900, letterSpacing: .7)),
                const SizedBox(height: 4),
                const Text('Get 15 days of Premium FREE',
                  style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text('$daysToGo days to go · Register to claim your gift',
                  style: const TextStyle(color: Color(0xFFD5E1DA), fontSize: 11.5, fontWeight: FontWeight.w600)),
              ])),
              const Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFFFFD889), size: 17),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _loadHomeTicker() async {
    final data = await feed.loadTicker(remote: true);
    if (mounted) setState(() => _ticker = data);
  }

  void _handleBack() {
    final now = DateTime.now();
    if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Tap back again to exit app'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ));
  }

  Future<void> _openSection(BuildContext context, {required bool thread}) async {
    // Live Events remain available to guests, but Deeprowss Thread is an
    // account feature. Show the existing Log in / Sign up screen first.
    if (thread && !await ensureSignedIn(context)) return;
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ShellScreen(
          threadOnly: thread,
          liveOnly: !thread,
          initialTab: thread ? 3 : 0,
          restoreLastTab: false,
          onHome: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }

  Future<void> _openDecoder(BuildContext context) async {
    if (!await ensureSignedIn(context) || !context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const CastScreen()),
    );
  }

  /// Fades and slides a child up, one after another (index * 90ms delay).
  Widget _reveal(int index, Widget child) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: 420 + index * 90),
      curve: Curves.easeOutCubic,
      builder: (context, t, c) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(offset: Offset(0, 22 * (1 - t)), child: c),
      ),
      child: child,
    );
  }

  Widget _featureCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool featured = false,
    bool liveBadge = false,
  }) {
    final onAccent = Ui.palette.onAccent;
    return Padding(
      padding: EdgeInsets.only(bottom: RemoteConfig.instance.designDensity == 'compact' ? 7 : (RemoteConfig.instance.designDensity == 'spacious' ? 18 : 12)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Ui.radius),
          boxShadow: [
            if (featured)
              BoxShadow(
                color: Ui.red.withValues(alpha: Ui.isLight ? .18 : .22),
                blurRadius: 28,
                offset: const Offset(0, 10),
              )
            else
              BoxShadow(
                color: Colors.black.withValues(alpha: Ui.isLight ? .06 : .25),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Ink(
              padding: EdgeInsets.fromLTRB(14, featured ? 14 : 11, 12, featured ? 14 : 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: featured ? Ui.red.withValues(alpha: .6) : Ui.line,
                  width: featured ? 1.2 : 1,
                ),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: featured
                      ? [
                          Color.alphaBlend(Ui.red.withValues(alpha: .30), Ui.card),
                          Color.alphaBlend(Ui.red.withValues(alpha: .06), Ui.panel),
                        ]
                      : [
                          Ui.card.withValues(alpha: .96),
                          Ui.panel.withValues(alpha: .92),
                        ],
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: featured ? 50 : 44,
                    height: featured ? 50 : 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(15),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: featured
                            ? [Ui.red, Ui.redSoft]
                            : [
                                Ui.red.withValues(alpha: .26),
                                Ui.red.withValues(alpha: .10),
                              ],
                      ),
                      border: Border.all(
                        color: Ui.red.withValues(alpha: featured ? 0 : .30),
                      ),
                    ),
                    child: Icon(
                      icon,
                      color: featured ? onAccent : Ui.red,
                      size: featured ? 26 : 23,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (featured && liveBadge) ...[
                          const _LiveBadge(),
                          const SizedBox(height: 5),
                        ],
                        Text(
                          title,
                          style: TextStyle(
                            color: Ui.text,
                            fontSize: 14,
                            letterSpacing: .7,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            color: Ui.muted,
                            fontSize: 11.5,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: featured
                          ? Ui.red.withValues(alpha: .20)
                          : Ui.text.withValues(alpha: .07),
                    ),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 16,
                      color: featured ? Ui.red : Ui.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _remoteHomeContent() {
    final remote = RemoteConfig.instance;
    final sections = <Widget>[];
    var revealIndex = 0;
    sections.add(_reveal(revealIndex++, _festiveOfferCard()));
    if (remote.designWelcomeVisible) {
      sections.add(_reveal(
        revealIndex++,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Welcome 🤗', style: TextStyle(
              color: Ui.text, fontSize: 32, fontWeight: FontWeight.w900, letterSpacing: -.8,
            )),
            const SizedBox(height: 8),
            Text('Your entertainment. Your Community.', style: TextStyle(
              color: Ui.muted, fontSize: 14, height: 1.45,
            )),
            if (remote.designTickerVisible && _ticker.visible) ...[
              const SizedBox(height: 16),
              NewsTicker(data: _ticker),
            ],
          ],
        ),
      ));
      sections.add(SizedBox(height: remote.designHomeSpacing));
    }
    final cards = <String, Widget>{
      'live': _featureCard(
        icon: Icons.sensors_rounded,
        title: 'LIVE EVENTS',
        subtitle: 'Follow live matches, fixtures and football action.',
        featured: true,
        liveBadge: true,
        onTap: () => _openSection(context, thread: false),
      ),
      'thread': _featureCard(
        icon: Icons.forum_rounded,
        title: 'DEEPROWSS THREAD',
        subtitle: 'Join the conversation, AI predictions and Match Room.',
        featured: true,
        onTap: () => _openSection(context, thread: true),
      ),
      'decoder': _featureCard(
        icon: Icons.cast_connected_rounded,
        title: 'SMART DECODER',
        subtitle: 'Connect your TV, Kodi or browser receiver.',
        featured: true,
        onTap: () => _openDecoder(context),
      ),
    };
    for (final id in remote.designHomeSections) {
      final card = cards[id];
      if (card != null) sections.add(_reveal(revealIndex++, card));
    }
    return sections;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
      backgroundColor: Ui.bg,
      drawer: const FootboliveDrawer(),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        centerTitle: true,
        toolbarHeight: 56,
      ),
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          // Full-page rotating wallpaper with a dark readability overlay.
          const Positioned.fill(child: _HomeBackdrop()),
          // Logo sits lower, in the middle of the header area.
          SafeArea(
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.only(top: 18),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Image.asset(
                          'assets/icon/logo_header.png',
                          height: 68,
                          width: 68,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                          semanticLabel: 'Deeprowss',
                        ),
                        if (Ui.palette.christmas)
                          const Positioned(
                            top: -2,
                            right: 1,
                            child: CustomPaint(size: Size(30, 24), painter: _SantaCapPainter()),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 100, 20, 30),
              children: _remoteHomeContent(),
            ),
          ),
        ],
      ),
      ),
    );
  }
}


/// Small "LIVE" pill with a softly pulsing dot.
class _LiveBadge extends StatefulWidget {
  const _LiveBadge();

  @override
  State<_LiveBadge> createState() => _LiveBadgeState();
}

class _LiveBadgeState extends State<_LiveBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: Ui.red.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Ui.red.withValues(alpha: .35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: .35, end: 1).animate(_pulse),
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: Ui.red, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'LIVE NOW',
            style: TextStyle(
              color: Ui.red,
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Home background: a tinted gradient, two slowly breathing accent glows, faint
/// football-pitch line art and a soft vignette. Follows the active theme
/// colours (dark and light) and sits under the watermark and all content.
class _HomeBackdrop extends StatefulWidget {
  const _HomeBackdrop();

  @override
  State<_HomeBackdrop> createState() => _HomeBackdropState();
}

class _HomeBackdropState extends State<_HomeBackdrop> {
  static const _wallpapers = <String>[
    'https://image.tmdb.org/t/p/w1280/1pdfLvkbY9ohJlCjQH2CZjjYVvJ9.jpg',
    'https://pbs.twimg.com/media/GUnmAvTW0AAbh35.jpg',
    'https://images.mlssoccer.com/image/private/t_keep-aspect-ratio-e-mobile/f_auto/mls-mia/dsze8wsazzinknx5f5wf.jpg',
    'https://image.tmdb.org/t/p/w1280/8Vt6mWEReuy4Of61Lnj5Xj704m8.jpg',
    'https://image.tmdb.org/t/p/w1280/ptpr0kGAckfQkJeJIt8st5dglvd.jpg',
  ];
  Timer? _rotation;
  int _wallpaperIndex = 0;

  @override
  void initState() {
    super.initState();
    _rotation = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted) return;
      setState(() => _wallpaperIndex = (_wallpaperIndex + 1) % _wallpapers.length);
    });
  }

  @override
  void dispose() {
    _rotation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final light = Ui.isLight;
    final tint = Color.lerp(Ui.bg, Ui.red, light ? .10 : .16)!;
    final deep = Color.lerp(Ui.bg, Colors.black, light ? .04 : .35)!;
    return RepaintBoundary(
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 1100),
              switchInCurve: Curves.easeInOut,
              switchOutCurve: Curves.easeInOut,
              child: Image.network(
                _wallpapers[_wallpaperIndex],
                key: ValueKey(_wallpaperIndex),
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                errorBuilder: (_, __, ___) => ColoredBox(color: Ui.bg),
              ),
            ),
            // Dark brand tint keeps the page content readable over every image.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    tint.withValues(alpha: .62),
                    Ui.bg.withValues(alpha: .76),
                    deep.withValues(alpha: .90),
                  ],
                  stops: const [0, .48, 1],
                ),
              ),
            ),
            CustomPaint(
              painter: _PitchPainter(
                Ui.text.withValues(alpha: light ? .07 : .05),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Very faint football-pitch markings (centre circle, halfway line and the
/// penalty areas rising from the bottom edge).
class _PitchPainter extends CustomPainter {
  final Color color;
  const _PitchPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    final w = size.width, h = size.height;
    final cx = w / 2, cy = h * .72;
    canvas.drawCircle(Offset(cx, cy), w * .36, line);
    canvas.drawLine(Offset(0, cy), Offset(w, cy), line);
    canvas.drawCircle(Offset(cx, cy), 3, Paint()..color = color);
    // Penalty area and six-yard box at the bottom edge.
    canvas.drawRect(Rect.fromLTWH(cx - w * .34, h - w * .30, w * .68, w * .31), line);
    canvas.drawRect(Rect.fromLTWH(cx - w * .16, h - w * .12, w * .32, w * .13), line);
    // Penalty area at the top edge.
    canvas.drawRect(Rect.fromLTWH(cx - w * .34, -2, w * .68, w * .30), line);
  }

  @override
  bool shouldRepaint(_PitchPainter old) => old.color != color;
}


/// Tiny Santa hat overlay for the Deeprowss logo in the Christmas theme.
class _SantaCapPainter extends CustomPainter {
  const _SantaCapPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final red = Paint()..color = const Color(0xFFC6283D);
    final white = Paint()..color = const Color(0xFFFFF5E8);
    final hat = Path()
      ..moveTo(2, size.height * .78)
      ..quadraticBezierTo(size.width * .22, size.height * .08, size.width * .76, size.height * .48)
      ..quadraticBezierTo(size.width * .91, size.height * .60, size.width * .92, size.height * .78)
      ..close();
    canvas.drawPath(hat, red);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(1, size.height * .70, size.width * .94, size.height * .23),
        const Radius.circular(5),
      ),
      white,
    );
    canvas.drawCircle(Offset(size.width * .83, size.height * .40), 4.2, white);
  }

  @override
  bool shouldRepaint(covariant _SantaCapPainter oldDelegate) => false;
}
