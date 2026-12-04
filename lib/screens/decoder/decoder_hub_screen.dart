import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/cast_target.dart';
import '../../models/channel.dart';
import '../../services/cast_service.dart';
import '../../services/decoder_number.dart';
import '../../services/install_id.dart';
import '../../services/subscription_service.dart';
import '../../services/stream_resolver.dart';
import '../../utils/open_channel.dart';
import '../content_shortcut_screen.dart';
import '../highlights_screen.dart';
import '../tv_screen.dart';
import '../../services/webrtc_mirror_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/premium_gate.dart';
import 'decoder_cast_page.dart';
import 'decoder_fixtures_page.dart';
import 'decoder_movies_page.dart';
import 'decoder_channels_page.dart';
import 'decoder_common.dart';
import 'decoder_flows.dart';
import 'decoder_guide_page.dart';
import 'decoder_mirror_page.dart';
import 'decoder_receiver_page.dart';
import 'decoder_remote_page.dart';

/// Deeprowss Decoder: one page per way of getting video to a bigger screen.
class DecoderHubScreen extends StatefulWidget {
  /// The channel / video the user came from (cast button in a player).
  final CastTarget? target;
  final VoidCallback? onCastStarted;

  /// Decoder subpage to reopen straight away (cast, mirror, receiver, remote, channels).
  final String? initialPage;
  const DecoderHubScreen({super.key, this.target, this.onCastStarted, this.initialPage});

  @override
  State<DecoderHubScreen> createState() => _DecoderHubScreenState();
}

class _DecoderHubScreenState extends State<DecoderHubScreen> {
  final CastService svc = CastService.instance;
  final DeeprowssMirrorService mirror = DeeprowssMirrorService.instance;
  String? _number;
  String _deviceId = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      DecoderMemory.save('hub');
      // Smart Decoder requires registration; Premium is not required to enter.
      final allowed = await PremiumGate.allowDecoder(context);
      if (!mounted) return;
      if (!allowed) {
        Navigator.of(context).maybePop();
        return;
      }
      final n = await DecoderNumber.get();
      final deviceId = SubscriptionService.instance.accountId ?? await InstallId.get();
      if (mounted) setState(() { _number = n; _deviceId = deviceId; });
      final restore = _pageFor(widget.initialPage);
      if (restore != null) _open(restore.$1, restore.$2);
    });
  }

  @override
  void dispose() {
    // Leaving the Decoder altogether: nothing to restore next time.
    DecoderMemory.save(null);
    super.dispose();
  }

  (Widget, String)? _pageFor(String? id) {
    switch (id) {
      case 'cast':
        return (const DecoderCastPage(), 'cast');
      case 'mirror':
        return (const DecoderMirrorPage(), 'mirror');
      case 'receiver':
        return (const DecoderReceiverPage(), 'receiver');
      case 'remote':
        return (const DecoderRemotePage(), 'remote');
      case 'control':
        return (const DecoderControlPage(), 'control');
      case 'channels':
        return (const DecoderChannelsPage(), 'channels');
      case 'tvchannels':
        return (ContentShortcutScreen(title: 'TV Channels', child: TvScreen(onChannelTap: _channelTapped)), 'tvchannels');
      case 'fixtures':
        return (const DecoderFixturesPage(), 'fixtures');
      case 'movies':
        return (const DecoderMoviesPage(), 'movies');
      case 'highlights':
        return (ContentShortcutScreen(title: 'Football Highlights', child: const HighlightsScreen()), 'highlights');
    }
    return null;
  }

  Future<void> _open(Widget page, String id) async {
    if (id == 'fixtures') {
      if (!await PremiumGate.allowLiveEvents(context) || !mounted) return;
    } else if (id == 'cast' || id == 'mirror' || id == 'receiver' || id == 'remote' || id == 'control') {
      if (!await PremiumGate.allowCast(context) || !mounted) return;
    } else if (!await PremiumGate.allowDecoder(context) || !mounted) {
      return;
    }
    DecoderMemory.save(id);
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
    DecoderMemory.save('hub');
  }

  /// The app's real TV Channels page. Tapping a channel opens the
  /// Watch in App / Cast to TV / Send to receiver popup.
  Future<void> _openTvChannels() => _open(
        ContentShortcutScreen(
          title: 'TV Channels',
          child: TvScreen(onChannelTap: _channelTapped),
        ),
        'tvchannels',
      );

  Future<void> _channelTapped(BuildContext ctx, Channel c) async {
    final r = StreamResolver.resolve(c.url);
    final target = CastTarget(
      title: c.name,
      url: r.url,
      kind: r.kind,
      referer: c.referer,
      userAgent: c.userAgent,
    );
    if (!await PremiumGate.allowTvChannel(ctx, c.name) || !ctx.mounted) return;
    await chooseConnectivity(ctx, target, onWatchInApp: () => openChannelPlayer(ctx, c));
  }

  Future<void> _openReceiver() async {
    if (!await PremiumGate.consumeReceiverAccess(context) || !mounted) return;
    await _open(const DecoderReceiverPage(), 'receiver');
  }

  /// Square icon tile used by every card on this page.
  Widget _iconTile(IconData icon, {double size = 46, bool solid = false}) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .32),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: solid
                ? [Ui.red, Ui.redSoft]
                : [Ui.red.withValues(alpha: .26), Ui.red.withValues(alpha: .09)],
          ),
          border: Border.all(color: Ui.red.withValues(alpha: solid ? 0 : .30)),
        ),
        child: Icon(icon, color: solid ? Ui.palette.onAccent : Ui.red, size: size * .52),
      );

  Widget _arrowDot({bool accent = false}) => Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: accent ? Ui.red.withValues(alpha: .20) : Ui.text.withValues(alpha: .07),
        ),
        child: Icon(Icons.arrow_forward_rounded, size: 16, color: accent ? Ui.red : Ui.muted),
      );

  Widget _pill(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: Ui.red,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(text,
            style: TextStyle(color: Ui.palette.onAccent, fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: .8)),
      );

  /// Wide highlighted card: the main entry of the Watch category.
  Widget _featuredCard(IconData icon, String title, String subtitle, VoidCallback onTap, {String? badge}) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          boxShadow: [BoxShadow(color: Ui.red.withValues(alpha: Ui.isLight ? .14 : .20), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Ink(
              padding: const EdgeInsets.fromLTRB(12, 12, 11, 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: Ui.red.withValues(alpha: .55), width: 1.2),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.alphaBlend(Ui.red.withValues(alpha: .28), Ui.card),
                    Color.alphaBlend(Ui.red.withValues(alpha: .05), Ui.panel),
                  ],
                ),
              ),
              child: Row(children: [
                _iconTile(icon, size: 48, solid: true),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (badge != null) ...[_pill(badge), const SizedBox(height: 7)],
                    Text(title, style: TextStyle(color: Ui.text, fontSize: 15.5, fontWeight: FontWeight.w900, letterSpacing: .3)),
                    const SizedBox(height: 3),
                    Text(subtitle, style: TextStyle(color: Ui.muted, fontSize: 11, height: 1.3)),
                  ]),
                ),
                const SizedBox(width: 8),
                _arrowDot(accent: true),
              ]),
            ),
          ),
        ),
      );

  /// Half-width card used in pairs (compact: icon beside the text).
  Widget _gridCard(IconData icon, String title, String subtitle, VoidCallback onTap) => Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Ui.line),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(Ui.red.withValues(alpha: .08), Ui.card), Ui.card],
              ),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              _iconTile(icon, size: 42),
              const SizedBox(width: 8),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, maxLines: 2, softWrap: true, overflow: TextOverflow.visible,
                      style: TextStyle(color: Ui.text, fontSize: 14, fontWeight: FontWeight.w900, height: 1.15)),
                  const SizedBox(height: 3),
                  Text(subtitle, maxLines: 3, softWrap: true, overflow: TextOverflow.visible,
                      style: TextStyle(color: Ui.muted, fontSize: 10.5, height: 1.25)),
                ]),
              ),
            ]),
          ),
        ),
      );

  /// One row inside the grouped Decoder tools card.
  Widget _toolRow(IconData icon, String title, String subtitle, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            _iconTile(icon, size: 38),
            const SizedBox(width: 9),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: TextStyle(color: Ui.text, fontSize: 14, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(subtitle, style: TextStyle(color: Ui.muted, fontSize: 10.5, height: 1.25)),
              ]),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right_rounded, size: 20, color: Ui.muted),
          ]),
        ),
      );

  Widget _groupCard(List<Widget> rows) => Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Ui.line),
          color: Ui.card,
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: Ui.isLight ? .05 : .22), blurRadius: 16, offset: const Offset(0, 6))],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (var i = 0; i < rows.length; i++) ...[
              rows[i],
              if (i != rows.length - 1)
                Divider(height: 1, thickness: 1, indent: 47, endIndent: 12, color: Ui.line),
            ],
          ]),
        ),
      );

  Widget _manualCard() => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const DecoderGuidePage()),
            ),
            child: Ink(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Ui.red.withValues(alpha: .35)),
                gradient: LinearGradient(
                  colors: [Color.alphaBlend(Ui.red.withValues(alpha: .14), Ui.card), Ui.card],
                ),
              ),
              child: Row(children: [
                _iconTile(Icons.menu_book_rounded, size: 40, solid: true),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Decoder Manual', style: TextStyle(color: Ui.text, fontSize: 14, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 1),
                    Text('Setup guide for TVs, Kodi and receiver',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Ui.muted, fontSize: 11)),
                  ]),
                ),
                Icon(Icons.chevron_right_rounded, size: 20, color: Ui.redSoft),
              ]),
            ),
          ),
        ),
      );

  void _copyNumber() {
    final n = _number;
    if (n == null) return;
    Clipboard.setData(ClipboardData(text: n));
    HapticFeedback.selectionClick();
    decoderToast(context, 'Decoder number copied.');
  }

  void _explainNumber() => showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: Ui.card,
          title: Text('Your Decoder number', style: TextStyle(color: Ui.text, fontWeight: FontWeight.w900)),
          content: Text(
            'This is your Premium access code for the Deeprowss Windows app and receiver page. '
            'Enter it on their home screen to unlock Premium movies and live TV. '
            'The code expires with your subscription; resubscribe to receive a new one.',
            style: TextStyle(color: Ui.muted, height: 1.4),
          ),
          actions: [
            TextButton(onPressed: _copyNumber, child: const Text('Copy')),
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK')),
          ],
        ),
      );

  /// Decoder number card at the top of the page (tap to copy).
  Widget _numberPill() {
    final n = _number;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Ui.red.withValues(alpha: Ui.isLight ? .10 : .16), blurRadius: 16, offset: const Offset(0, 5))],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _copyNumber,
          child: Ink(
            padding: const EdgeInsets.fromLTRB(10, 6, 2, 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Ui.red.withValues(alpha: .55), width: 1.2),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(Ui.red.withValues(alpha: .22), Ui.card), Ui.card],
              ),
            ),
            child: Row(children: [
              _iconTile(Icons.key_rounded, size: 32, solid: true),
              const SizedBox(width: 10),
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text('DECODER NUMBER',
                        style: TextStyle(color: Ui.muted, fontSize: 9, letterSpacing: 1.2, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 8),
                    Text('· Tap to copy', style: TextStyle(color: Ui.redSoft, fontSize: 9.5, fontWeight: FontWeight.w700)),
                  ]),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(n == null ? '···' : DecoderNumber.format(n),
                        style: TextStyle(color: Ui.text, fontSize: 18, letterSpacing: 1.8, fontWeight: FontWeight.w900)),
                  ),
                  if (_deviceId.isNotEmpty)
                    InkWell(
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: _deviceId));
                        if (mounted) decoderToast(context, 'Your ID copied.');
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3, bottom: 2),
                        child: Text(
                          'YOUR ID: ${_deviceId.length > 8 ? _deviceId.substring(0, 8) : _deviceId}… · Tap to copy',
                          style: TextStyle(color: Ui.muted, fontSize: 10, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                ]),
              ),
              IconButton(
                tooltip: 'What is this?',
                onPressed: _explainNumber,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(Icons.info_outline_rounded, color: Ui.muted, size: 19),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.target;
    return Scaffold(
      backgroundColor: Ui.bg,
      appBar: AppBar(
        backgroundColor: Ui.bg,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text('Deeprowss Decoder', maxLines: 1,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Ui.text)),
          ),
          Text('Watch on a bigger screen', maxLines: 1,
              style: TextStyle(fontSize: 10, color: Ui.muted)),
        ]),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
            icon: const Icon(Icons.home_rounded),
            label: const Text('Home'),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: true,
        child: ListenableBuilder(
        listenable: Listenable.merge([svc, mirror]),
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: SizedBox(
              width: constraints.maxWidth,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
          _numberPill(),
          if (svc.casting)
            decoderPanel(Row(children: [
              Icon(Icons.cast_connected, color: Ui.red),
              const SizedBox(width: 10),
              Expanded(
                child: Text('Playing on ${svc.device?.name ?? 'TV'} · ${svc.castTitle}',
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w700)),
              ),
              TextButton(
                onPressed: () => _open(const DecoderControlPage(preferCast: true), 'control'),
                child: const Text('Remote'),
              ),
              TextButton(onPressed: svc.stop, child: const Text('Stop')),
            ]))
          else if (mirror.running)
            decoderPanel(Row(children: [
              Icon(Icons.screen_share_rounded, color: Ui.red),
              const SizedBox(width: 10),
              Expanded(
                child: Text(mirror.status, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w700)),
              ),
              TextButton(onPressed: mirror.stop, child: const Text('Stop')),
            ])),
          if (t != null && t.canCast)
            decoderPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Ready to watch', style: TextStyle(color: Ui.muted, fontSize: 12)),
              const SizedBox(height: 2),
              Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w900, fontSize: 17)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () async {
                      await castToTv(context, t);
                      if (svc.casting) widget.onCastStarted?.call();
                    },
                    icon: const Icon(Icons.cast_rounded),
                    label: const Text('TV / Kodi'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => sendToReceiver(context, t),
                    icon: const Icon(Icons.web_rounded),
                    label: const Text('Receiver'),
                  ),
                ),
              ]),
            ])),
          decoderSectionHeader(
            icon: Icons.live_tv_rounded,
            kicker: '01 · Entertainment',
            title: 'Watch on your screen',
            subtitle: 'Live events, movies and TV channels.',
            padding: const EdgeInsets.only(top: 0, bottom: 5),
          ),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _gridCard(
                Icons.sports_soccer_rounded, 'Live Events',
                'Live matches and football action.',
                () async {
                  if (!await PremiumGate.allowLiveEvents(context) || !mounted) return;
                  await _open(const DecoderFixturesPage(), 'fixtures');
                },
              )),
              const SizedBox(width: 8),
              Expanded(child: _gridCard(
                Icons.video_library_rounded, 'Highlights',
                'Goals and match replays.',
                () => _open(
                  ContentShortcutScreen(
                    title: 'Football Highlights',
                    child: const HighlightsScreen(),
                  ),
                  'highlights',
                ),
              )),
            ]),
          ),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _gridCard(
                Icons.movie_filter_rounded, 'Moviebox',
                'Search and cast a title',
                () => _open(const DecoderMoviesPage(), 'movies'),
              )),
              const SizedBox(width: 8),
              Expanded(child: _gridCard(
                Icons.live_tv_rounded, 'TV Channels',
                'Browse compatible channels',
                _openTvChannels,
              )),
            ]),
          ),
          decoderSectionHeader(
            icon: Icons.tune_rounded,
            kicker: '02 · Control room',
            title: 'Decoder tools',
            subtitle: 'Connect and control your display.',
            padding: const EdgeInsets.only(top: 8, bottom: 5),
          ),
          _groupCard([
            _toolRow(Icons.settings_remote_rounded, 'Smart remote', 'Search for a TV, Kodi or receiver and control it',
                () => _open(const DecoderControlPage(), 'control')),
            _toolRow(Icons.cast_rounded, 'Cast to TV / Kodi', 'Find compatible screens on your Wi-Fi',
                () => _open(const DecoderCastPage(), 'cast')),
            _toolRow(Icons.screen_share_rounded, 'Screen mirroring', 'Mirror your phone screen',
                () => _open(const DecoderMirrorPage(), 'mirror')),
            _toolRow(Icons.web_rounded, 'Send to receiver page', 'Use a browser screen as your receiver', _openReceiver),
            _toolRow(Icons.gamepad_rounded, 'TV remote', 'Roku, LG, Samsung and playback controls',
                () => _open(const DecoderRemotePage(), 'remote')),
          ]),
          _manualCard(),
                ]),
                ),
              ]),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
