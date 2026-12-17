import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/cast_target.dart';
import '../../services/cast_service.dart';
import '../../services/webrtc_mirror_service.dart';
import '../../services/stream_resolver.dart' show StreamKind;
import '../../theme/app_theme.dart';
import '../../utils/premium_gate.dart';
import 'decoder_common.dart';
import 'decoder_qr_scan_page.dart';

// ═══════════════════════════ connecting a receiver ═══════════════════════════

/// Scans the receiver's QR code and pairs with it. When [target] is given it
/// is sent to the receiver straight away.
Future<void> _connectReceiverByQr(BuildContext context, {CastTarget? target}) async {
  final m = DeeprowssMirrorService.instance;
  final pair = await Navigator.of(context).push<Map<String, String>>(
    MaterialPageRoute(builder: (_) => const DecoderQrScanPage()),
  );
  if (!context.mounted || pair == null) return;
  try {
    await m.start(captureScreen: false, relayRoom: pair['room'], relayToken: pair['token']);
    if (target != null && (target.url ?? '').trim().isNotEmpty) {
      final sent = await m.sendChannel(url: target.url!, title: target.title,
        kind: target.kind == StreamKind.invalid ? StreamKind.embed : target.kind,
        referer: target.referer, userAgent: target.userAgent,
        backupUrl: target.backup?.url, backupKind: target.backup?.kind,
        streams: target.streams);
      if (!sent) {
        await m.stop();
        if (context.mounted) decoderToast(context, m.error ?? 'Could not send this video.');
        return;
      }
      if (!await PremiumGate.consumeCast(context)) {
        await m.stop();
        return;
      }
    }
    if (context.mounted) decoderToast(context, target == null ? 'Paired with receiver. Choose a video or channel to send.' : 'Sending ' + target.title + ' to your receiver.');
  } catch (_) {
    if (context.mounted) decoderToast(context, m.error ?? 'Could not connect to receiver.');
  }
}

Future<void> _connectReceiverLegacy(BuildContext context) async {
  final m = DeeprowssMirrorService.instance;
  try {
    await m.start(captureScreen: false);
    if (context.mounted) decoderToast(context, 'Manual receiver session started.');
  } catch (_) {
    if (context.mounted) decoderToast(context, m.error ?? 'Could not start receiver.');
  }
}

// ═══════════════════════════ send to receiver page ═══════════════════════════

class DecoderReceiverPage extends StatefulWidget {
  final CastTarget? target;
  const DecoderReceiverPage({super.key, this.target});
  @override
  State<DecoderReceiverPage> createState() => _DecoderReceiverPageState();
}

class _DecoderReceiverPageState extends State<DecoderReceiverPage> {
  final m = DeeprowssMirrorService.instance;
  bool _busy = false;

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _connectionCard() => decoderPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Row(children: [
      Icon(Icons.connected_tv_rounded, size: 29, color: Ui.red),
      const SizedBox(width: 11),
      Expanded(child: Text(m.running ? m.status : 'No receiver connected',
        style: TextStyle(color: Ui.text, fontWeight: FontWeight.w900))),
      Icon(Icons.circle, size: 10, color: m.connected ? Colors.green : Ui.muted),
    ]),
    if (!m.running) ...[
      const SizedBox(height: 10),
      Text('On your TV or laptop, open the Deeprowss web receiver page and select Connect app. Then scan its QR code with this phone.',
        style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.5)),
    ],
    const SizedBox(height: 14),
    if (!m.running) ...[
      SizedBox(width: double.infinity, child: FilledButton.icon(
        onPressed: _busy ? null : () => _run(() => _connectReceiverByQr(context, target: widget.target)),
        icon: _busy ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.qr_code_scanner_rounded),
        label: Text(_busy ? 'Connecting…' : 'Scan TV QR code'))),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, child: OutlinedButton.icon(
        onPressed: _busy ? null : () => _run(() => _connectReceiverLegacy(context)),
        icon: const Icon(Icons.pin_outlined), label: const Text('Use legacy PIN connection'))),
    ] else
      SizedBox(width: double.infinity, child: OutlinedButton.icon(
        onPressed: () async { await m.stop(); },
        icon: const Icon(Icons.stop_circle_outlined), label: const Text('Disconnect receiver'))),
    if (m.error != null) Padding(padding: const EdgeInsets.only(top: 10),
      child: Text(m.error!, style: TextStyle(color: Ui.red, fontSize: 12))),
  ]));

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: m, builder: (context, _) => Scaffold(
    backgroundColor: Ui.bg,
    // The header only shows before a receiver is connected; the system back
    // button still leaves the page.
    appBar: m.running ? null : AppBar(backgroundColor: Ui.panel,
      title: const Text('Connect to receiver', style: TextStyle(fontWeight: FontWeight.w900))),
    body: m.running
      ? SafeArea(child: _RemoteView(driver: _ReceiverDriver(m)))
      : ListView(
          padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewPadding.bottom + 28),
          children: [
            _connectionCard(),
            const _ReceiverGuideCard(),
          ],
        ),
  ));
}

class _ReceiverGuideCard extends StatelessWidget {
  const _ReceiverGuideCard();

  @override
  Widget build(BuildContext context) {
    const receiverUrl = 'https://deeprowss.pages.dev';
    const instruction = 'Copy the Deeprowss web receiver page URL https://deeprowss.pages.dev, open it on your TV or laptop, click Connect with app, then use this app to scan the QR code.';
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Ui.card,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Ui.line),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(child: SelectableText(
          instruction,
          style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.45),
        )),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Copy receiver URL',
          visualDensity: VisualDensity.compact,
          onPressed: () {
            Clipboard.setData(const ClipboardData(text: receiverUrl));
            HapticFeedback.selectionClick();
            decoderToast(context, 'Receiver URL copied.');
          },
          icon: Icon(Icons.copy_rounded, color: Ui.red, size: 20),
        ),
      ]),
    );
  }
}

// ═══════════════════════════ smart remote page ═══════════════════════════

/// The Deeprowss remote as a page of its own. Switched off it offers to search
/// for a TV / Kodi on the Wi-Fi or to pair a receiver; as soon as either is
/// connected the remote takes over. Casting to a TV / Kodi also ends up here.
class DecoderControlPage extends StatefulWidget {
  /// Which remote shows first when a receiver AND a TV / Kodi are connected.
  final bool preferCast;
  const DecoderControlPage({super.key, this.preferCast = false});
  @override
  State<DecoderControlPage> createState() => _DecoderControlPageState();
}

class _DecoderControlPageState extends State<DecoderControlPage> {
  final m = DeeprowssMirrorService.instance;
  final svc = CastService.instance;
  bool _busy = false;
  late bool _preferCast = widget.preferCast; // which remote shows when both are connected

  @override
  void initState() {
    super.initState();
    svc.loadDeviceMemory();
    if (svc.devices.isEmpty && !svc.scanning && !svc.casting && !m.running) svc.scan();
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await job();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _manualAdd() async {
    final c = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ui.panel,
        title: const Text('Add TV or Kodi by IP address'),
        content: TextField(
          controller: c,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: '192.168.1.100', labelText: 'TV or laptop IP'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Find')),
        ],
      ),
    );
    c.dispose();
    if (value == null || value.trim().isEmpty) return;
    final d = await svc.addDeviceByIp(value);
    if (!mounted) return;
    if (d == null) {
      decoderToast(context, svc.error ?? 'Could not add this device.');
      return;
    }
    await svc.saveDevice(d);
    if (mounted) decoderToast(context, '${d.name} added');
  }

  Future<void> _connectDevice(CastDevice d) async {
    var retry = false;
    await _run(() async {
      if (!d.isKodi) {
        await svc.saveDevice(d);
        if (mounted) {
          decoderToast(context, '${d.name} saved. Cast a movie or channel to it and this remote opens by itself. Only Kodi can also be navigated from here.');
        }
        return;
      }
      final ok = await svc.connectRemote(d);
      if (!mounted) return;
      if (ok) {
        setState(() => _preferCast = true);
        await svc.saveDevice(d);
        return;
      }
      decoderToast(context, svc.error ?? svc.kodiHint ?? 'Could not connect to ${d.name}.');
      if (svc.kodiNeedsLogin && await decoderKodiLogin(context) && mounted) retry = true;
    });
    if (retry && mounted) await _connectDevice(d);
  }

  Widget _deviceTile(CastDevice d, bool saved) => decoderPanel(Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: Ui.panel, borderRadius: BorderRadius.circular(12)),
          child: Icon(d.isKodi ? Icons.laptop_mac_rounded : Icons.tv, color: Colors.white70),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.name, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800)),
            Text(d.isKodi ? '${d.host} · Kodi' : d.host, style: TextStyle(color: Ui.muted, fontSize: 11)),
          ]),
        ),
        FilledButton(
          onPressed: _busy || svc.connecting ? null : () => _connectDevice(d),
          child: Text(d.isKodi ? 'Control' : 'Select'),
        ),
      ]));

  Widget _switchOn() {
    final saved = svc.savedDevices;
    final others = saved.where((d) => !svc.devices.any((x) => x.host == d.host));
    return ListView(
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewPadding.bottom + 28),
      children: [
        decoderPanel(Row(children: [
          Icon(Icons.settings_remote_rounded, color: Ui.red, size: 30),
          const SizedBox(width: 12),
          Expanded(child: Text('Switch on the remote: search for a TV / Kodi on your Wi-Fi, or pair a receiver page.',
              style: TextStyle(color: Ui.muted, fontSize: 12.5, height: 1.4))),
        ])),
        decoderHeading('TV / Kodi on your Wi-Fi', 'Kodi can be navigated from here. Other TVs get playback and volume while they play.'),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: svc.scanning ? null : () => svc.scan(),
              icon: svc.scanning
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.radar),
              label: Text(svc.scanning ? 'Searching…' : 'Search for TV / Kodi'),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(onPressed: _manualAdd, icon: const Icon(Icons.add), label: const Text('IP')),
        ]),
        const SizedBox(height: 12),
        if (svc.kodiHint != null)
          decoderPanel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Kodi setup', style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(svc.kodiHint!, style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.4)),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => decoderKodiLogin(context), child: const Text('Kodi login')),
            ),
          ])),
        if (svc.devices.isEmpty && !svc.scanning && others.isEmpty)
          decoderPanel(Text(
            'No TVs found yet. Keep your phone and TV on the same Wi-Fi. For Kodi, turn on Settings → Services → Control → "Allow remote control via HTTP" and "via UPnP".',
            style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.4),
          )),
        ...svc.devices.map((d) => _deviceTile(d, saved.any((x) => x.host == d.host))),
        if (others.isNotEmpty) ...[
          decoderHeading('Saved TVs', 'Reconnect to devices you use often.'),
          ...others.map((d) => _deviceTile(d, true)),
        ],
        decoderHeading('Receiver page', 'Browser, PC or TV app running the Deeprowss receiver.'),
        SizedBox(width: double.infinity, child: FilledButton.icon(
          onPressed: _busy ? null : () => _run(() => _connectReceiverByQr(context)),
          icon: const Icon(Icons.qr_code_scanner_rounded),
          label: const Text('Scan receiver QR code'),
        )),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          onPressed: _busy ? null : () => _run(() => _connectReceiverLegacy(context)),
          icon: const Icon(Icons.pin_outlined),
          label: const Text('Use legacy PIN connection'),
        )),
        const _ReceiverGuideCard(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([m, svc]),
        builder: (context, _) {
          final recv = m.running;
          final cast = svc.remoteReady;
          if (!recv && !cast) {
            return Scaffold(
              backgroundColor: Ui.bg,
              appBar: AppBar(
                backgroundColor: Ui.panel,
                title: const Text('Smart remote', style: TextStyle(fontWeight: FontWeight.w900)),
                actions: [
                  IconButton(
                    tooltip: 'Search again',
                    onPressed: svc.scanning ? null : () => svc.scan(),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              body: _switchOn(),
            );
          }
          final showCast = cast && (!recv || _preferCast);
          return Scaffold(
            backgroundColor: Ui.bg,
            body: SafeArea(
              child: _RemoteView(
                key: ValueKey(showCast),
                driver: showCast ? _CastDriver(svc) : _ReceiverDriver(m),
                // Both connected: let the person flip between them.
                switchLabel: recv && cast ? (showCast ? 'Receiver' : 'TV / Kodi') : null,
                onSwitch: () => setState(() => _preferCast = !showCast),
              ),
            ),
          );
        },
      );
}

// ═══════════════════════════ what the remote drives ═══════════════════════════

class _Quick {
  final IconData icon;
  final String label;
  final Color color;
  final String command;
  const _Quick(this.icon, this.label, this.color, this.command);
}

/// The remote looks the same for every target; a driver says what the target
/// can do and carries the keys out.
abstract class _RemoteDriver {
  Listenable get listenable;
  String get title; // header line
  bool get live; // green dot
  String? get error;
  String get screenLabel; // status chip
  bool get playing; // chip icon
  bool get isPlaying; // play / pause button
  bool get canTransport; // play, rewind, forward
  bool get canStop;
  bool get canVolume;
  bool get canNav; // arrows, OK, Back, Home, menu
  bool get canPage;
  bool get canFull;
  bool get fullscreen;
  bool get canKeyboard;
  bool get hasCursor;
  bool get muted;
  String get volumeLabel;
  bool get hasBackup;
  List<_Quick> get quick;
  String get hint;
  String get notReadyMessage;
  String get powerTitle;
  String get powerBody;
  String get powerAction;
  bool key(String command);
  void cursor(double dx, double dy);
  void togglePlay();
  void stop();
  void nudgeVolume(int delta);
  void toggleMute();
  bool switchBackup();
  void text(String value, {bool submit = false});
  void clearText();
  Future<void> power();
  Future<void> disconnect();
  Widget? nowPlaying() => null;
}

class _ReceiverDriver extends _RemoteDriver {
  final DeeprowssMirrorService m;
  _ReceiverDriver(this.m);

  @override
  Listenable get listenable => m;
  @override
  String get title => m.status;
  @override
  bool get live => m.connected;
  @override
  String? get error => m.error;
  @override
  bool get playing => m.receiverPlayerOpen;
  bool get _mirror => m.receiverMode == 'mirror';
  @override
  bool get isPlaying => m.receiverPlaying;
  @override
  bool get canTransport => playing && !_mirror;
  @override
  bool get canStop => playing;
  @override
  bool get canVolume => playing;
  @override
  bool get canNav => true;
  @override
  bool get canPage => true;
  @override
  bool get canFull => (canTransport || _mirror || m.receiverIsDesktop) && !m.receiverIsTv;
  @override
  bool get fullscreen => m.receiverFullscreen;
  @override
  bool get canKeyboard => true;
  @override
  bool get hasCursor => true;
  @override
  bool get muted => m.receiverMuted;
  @override
  String get volumeLabel => playing ? (m.receiverMuted ? 'MUTE' : '${m.receiverVolume}%') : '';
  @override
  bool get hasBackup => m.receiverHasBackup;
  @override
  String get hint => 'Use OK button as mouse to navigate';
  @override
  String get notReadyMessage => 'Receiver is not connected yet.';
  @override
  String get powerTitle => 'Turn off receiver?';
  @override
  String get powerBody => 'This closes the Deeprowss app on the TV or PC.';
  @override
  String get powerAction => 'Turn off';

  @override
  String get screenLabel {
    if (m.receiverPlayerOpen) {
      return m.nowPlayingTitle.isEmpty ? 'Playing on receiver' : m.nowPlayingTitle;
    }
    if (m.receiverOverlay) return 'Dialog open on receiver';
    final pc = m.receiverIsDesktop;
    switch (m.receiverView) {
      case 'movies':
        return pc ? 'Browsing movies on the PC' : 'Browsing movies on the TV';
      case 'tv':
        return 'TV channels';
      case 'fixtures':
        return 'Live football';
      case 'downloads':
        return 'Download apps';
      case 'learn':
        return 'Learn';
      case 'connect':
        return 'Receiver is waiting for a video';
      default:
        return pc ? 'Windows app home screen' : 'TV home screen';
    }
  }

  @override
  List<_Quick> get quick => const [
        _Quick(Icons.movie_creation_outlined, 'Movies', Color(0xFFE5484D), 'movies'),
        _Quick(Icons.live_tv_rounded, 'TV channels', Color(0xFF3E8BFF), 'tv'),
        _Quick(Icons.sports_soccer_rounded, 'Live football', Color(0xFF2FB36B), 'football'),
        _Quick(Icons.download_rounded, 'Download apps', Color(0xFFF59E0B), 'downloads'),
        _Quick(Icons.qr_code_2_rounded, 'Connect app', Color(0xFF8B5CF6), 'connect'),
        _Quick(Icons.workspace_premium_rounded, 'Subscribe', Color(0xFFEC4899), 'subscribe'),
      ];

  @override
  bool key(String command) => m.sendRemoteKey(command);
  @override
  void cursor(double dx, double dy) =>
      m.sendRemoteCommand('cursor', text: '${dx.toStringAsFixed(1)},${dy.toStringAsFixed(1)}');
  @override
  void togglePlay() => m.toggleReceiverPlay();
  @override
  void stop() => m.stopPlayback();
  @override
  void nudgeVolume(int delta) => m.nudgeReceiverVolume(delta);
  @override
  void toggleMute() => m.toggleReceiverMute();
  @override
  bool switchBackup() => m.switchToBackup();
  @override
  void text(String value, {bool submit = false}) => m.sendRemoteText(value, submit: submit);
  @override
  void clearText() => m.sendRemoteCommand('clear');
  @override
  Future<void> power() async {
    m.sendRemoteKey('off');
  }
  @override
  Future<void> disconnect() => m.stop();
}

class _CastDriver extends _RemoteDriver {
  final CastService s;
  _CastDriver(this.s);

  bool get _kodi => s.kodiRemote;

  @override
  Listenable get listenable => s;
  @override
  String get title {
    final d = s.device;
    if (d == null) return 'TV not connected';
    return '${_kodi ? 'Kodi' : 'TV'} · ${d.name}';
  }

  @override
  bool get live => s.remoteReady;
  @override
  String? get error => s.error;
  @override
  bool get playing => s.casting;
  @override
  bool get isPlaying => s.tvPlaying;
  @override
  bool get canTransport => s.casting || _kodi;
  @override
  bool get canStop => s.casting || _kodi;
  @override
  bool get canVolume => s.tvVolumeSupported;
  @override
  bool get canNav => _kodi;
  @override
  bool get canPage => _kodi;
  @override
  bool get canFull => _kodi;
  @override
  bool get fullscreen => false;
  @override
  bool get canKeyboard => _kodi;
  @override
  bool get hasCursor => false;
  @override
  bool get muted => s.tvMuted;
  @override
  String get volumeLabel {
    if (!canVolume) return '';
    if (s.tvMuted) return 'MUTE';
    return s.tvVolume >= 0 ? '${s.tvVolume}%' : '';
  }

  @override
  bool get hasBackup => s.hasBackup;
  @override
  String get hint => _kodi
      ? 'Arrows, OK, Back and Home control Kodi directly'
      : 'Plain TVs get playback, volume and skip. Only Kodi can also be navigated from the phone.';
  @override
  String get notReadyMessage => _kodi
      ? 'Kodi did not accept that button.'
      : 'This TV only takes play, pause, stop, skip and volume. Arrows, OK and Home need Kodi.';
  @override
  String get powerTitle => 'Disconnect the remote?';
  @override
  String get powerBody => s.casting
      ? 'This stops the video on ${s.device?.name ?? 'the TV'} and disconnects the remote.'
      : 'This disconnects the remote from ${s.device?.name ?? 'Kodi'}.';
  @override
  String get powerAction => 'Disconnect';

  @override
  String get screenLabel {
    if (s.casting) {
      return s.castTitle.isEmpty ? 'Playing on ${s.device?.name ?? 'TV'}' : s.castTitle;
    }
    return 'Kodi is ready. Pick something to play';
  }

  @override
  List<_Quick> get quick => _kodi
      ? const [
          _Quick(Icons.video_library_rounded, 'Videos', Color(0xFFE5484D), 'win:videos'),
          _Quick(Icons.live_tv_rounded, 'Live TV', Color(0xFF3E8BFF), 'win:tvchannels'),
          _Quick(Icons.extension_rounded, 'Add-ons', Color(0xFF2FB36B), 'win:addonbrowser'),
          _Quick(Icons.music_note_rounded, 'Music', Color(0xFFF59E0B), 'win:music'),
          _Quick(Icons.photo_library_rounded, 'Pictures', Color(0xFF8B5CF6), 'win:pictures'),
          _Quick(Icons.settings_rounded, 'Settings', Color(0xFFEC4899), 'win:settings'),
        ]
      : const [];

  @override
  bool key(String command) {
    if (!s.remoteKeySupported(command)) return false;
    unawaited(s.remoteKey(command));
    return true;
  }

  @override
  void cursor(double dx, double dy) {}
  @override
  void togglePlay() => unawaited(s.togglePlay());
  @override
  void stop() => unawaited(s.stopPlayback());
  @override
  void nudgeVolume(int delta) => unawaited(s.nudgeTvVolume(delta));
  @override
  void toggleMute() => unawaited(s.toggleTvMute());
  @override
  bool switchBackup() => s.switchToBackupStream();
  @override
  void text(String value, {bool submit = false}) => unawaited(s.remoteText(value, submit: submit));
  @override
  void clearText() => unawaited(s.remoteText(''));
  @override
  Future<void> power() => s.disconnectRemote();
  @override
  Future<void> disconnect() => s.disconnectRemote();

  @override
  Widget? nowPlaying() => _CastNowPlaying(s);
}

/// Shown instead of the Quick access tiles for a TV that only plays: title,
/// LIVE chip or the seek bar.
class _CastNowPlaying extends StatelessWidget {
  final CastService s;
  const _CastNowPlaying(this.s);

  String _clock(Duration d) =>
      '${d.inMinutes.remainder(60).toString().padLeft(2, '0')}:${d.inSeconds.remainder(60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final live = s.duration <= Duration.zero;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      decoration: BoxDecoration(
        color: Ui.bg.withValues(alpha: .45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Ui.line),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.cast_connected_rounded, size: 16, color: Ui.red),
          const SizedBox(width: 6),
          Expanded(child: Text(s.castTitle.isEmpty ? 'Now playing' : s.castTitle, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, fontSize: 12))),
          if (live) Text('LIVE', style: TextStyle(color: Ui.red, fontWeight: FontWeight.w900, fontSize: 11)),
        ]),
        if (!live) ...[
          SliderTheme(
            data: SliderTheme.of(context).copyWith(trackHeight: 3, overlayShape: SliderComponentShape.noOverlay),
            child: Slider(
              value: s.position.inSeconds.clamp(0, s.duration.inSeconds).toDouble(),
              min: 0,
              max: s.duration.inSeconds.toDouble(),
              onChanged: (v) => s.seekTo(Duration(seconds: v.round())),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(_clock(s.position), style: TextStyle(color: Ui.muted, fontSize: 10)),
            Text(_clock(s.duration), style: TextStyle(color: Ui.muted, fontSize: 10)),
          ]),
        ] else
          const SizedBox(height: 6),
      ]),
    );
  }
}

// ═══════════════════════════ the remote ═══════════════════════════

class _RemoteView extends StatefulWidget {
  final _RemoteDriver driver;

  /// Set when two targets are connected: label of the one a tap switches to.
  final String? switchLabel;
  final VoidCallback? onSwitch;
  const _RemoteView({super.key, required this.driver, this.switchLabel, this.onSwitch});
  @override
  State<_RemoteView> createState() => _RemoteViewState();
}

class _RemoteViewState extends State<_RemoteView> {
  _RemoteDriver get d => widget.driver;

  /// Counts fingers that are on a remote button. While > 0 the page does not
  /// scroll, so pressing and holding a button can never scroll the page.
  final ValueNotifier<int> _touching = ValueNotifier<int>(0);
  DateTime _lastToast = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    // A TV answers slowly: keep position / volume fresh while the remote is open.
    final drv = widget.driver;
    if (drv is _CastDriver) {
      _poll = Timer.periodic(const Duration(seconds: 5), (_) {
        drv.s.refreshPosition();
        drv.s.refreshTvVolume();
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _touching.dispose();
    super.dispose();
  }

  // ───────────────────────── remote keys ─────────────────────────

  /// Sends one remote key. Returns false when the target can't take it (the
  /// toast is rate-limited so a held button does not spam the screen).
  bool _key(String command) {
    final ok = d.key(command);
    if (!ok && mounted) {
      final now = DateTime.now();
      if (now.difference(_lastToast).inMilliseconds > 2500) {
        _lastToast = now;
        decoderToast(context, d.notReadyMessage);
      }
    }
    return ok;
  }

  Future<void> _confirmPower() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Ui.panel,
        title: Text(d.powerTitle, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w900)),
        content: Text(d.powerBody, style: TextStyle(color: Ui.muted)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(d.powerAction)),
        ],
      ),
    );
    if (go == true) {
      HapticFeedback.mediumImpact();
      await d.power();
    }
  }

  Future<void> _openKeyboard() async {
    final ctrl = TextEditingController();
    Timer? debounce;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Ui.panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(18, 16, 18, MediaQuery.of(ctx).viewInsets.bottom + 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.keyboard_alt_outlined, color: Ui.red),
            const SizedBox(width: 10),
            Expanded(child: Text('Phone keyboard', style: TextStyle(color: Ui.text, fontWeight: FontWeight.w900, fontSize: 16))),
            IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close_rounded, color: Ui.muted)),
          ]),
          Text('Select a search box on the TV first, then type here. Text appears on the TV as you type.',
            style: TextStyle(color: Ui.muted, fontSize: 12, height: 1.4)),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            style: TextStyle(color: Ui.text),
            decoration: InputDecoration(
              hintText: 'Type to search…',
              hintStyle: TextStyle(color: Ui.muted),
              filled: true,
              fillColor: Ui.card,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: Ui.line)),
              suffixIcon: IconButton(
                icon: Icon(Icons.backspace_outlined, color: Ui.muted),
                onPressed: () {
                  ctrl.clear();
                  d.clearText();
                },
              ),
            ),
            onChanged: (v) {
              debounce?.cancel();
              debounce = Timer(const Duration(milliseconds: 350), () => d.text(v));
            },
            onSubmitted: (v) {
              debounce?.cancel();
              d.text(v, submit: true);
              Navigator.pop(ctx);
            },
          ),
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: () {
              debounce?.cancel();
              d.text(ctrl.text, submit: true);
              Navigator.pop(ctx);
            },
            icon: const Icon(Icons.search_rounded),
            label: const Text('Search on TV'),
          )),
        ]),
      ),
    );
    debounce?.cancel();
    ctrl.dispose();
  }

  // ───────────────────────── remote body ─────────────────────────

  Widget _remote() {
    final nav = d.canNav;
    final quick = d.quick;

    Widget tiles(List<_Quick> row) => SizedBox(height: 62, child: Row(children: [
      for (var i = 0; i < row.length; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(child: _AppTile(icon: row[i].icon, label: row[i].label, color: row[i].color,
          onPress: () => _key(row[i].command), lock: _touching)),
      ],
    ]));

    return Container(
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(30),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Ui.cardDeep, Ui.card],
        ),
        border: Border.all(color: Ui.line),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .28), blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Column(children: [
        // ── top row: power · screen status · menu ──
        SizedBox(
          height: _topRowHeight,
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            _Round(icon: Icons.power_settings_new_rounded, size: 38, tone: _Tone.danger, onPress: _confirmPower, lock: _touching, semantics: 'Power off'),
            const SizedBox(width: 8),
            Expanded(child: _statusChip(d.playing)),
            const SizedBox(width: 8),
            _Round(icon: Icons.settings_rounded, size: 38, onPress: nav ? () => _key('menu') : null, lock: _touching, semantics: 'Settings menu'),
          ]),
        ),
        const SizedBox(height: 8),

        // ── navigation wheel ──
        Expanded(child: _DPad(
          onKey: _key,
          onCursor: d.hasCursor ? d.cursor : null,
          lock: _touching,
        )),
        const SizedBox(height: 8),

        // ── back · home · full screen ──
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _LabeledRound(icon: Icons.arrow_back_rounded, label: 'Back', onPress: nav ? () => _key('back') : null, lock: _touching),
          _LabeledRound(icon: Icons.home_rounded, label: 'Home', onPress: nav ? () => _key('home') : null, lock: _touching, tone: _Tone.accent),
          _LabeledRound(
            icon: d.fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded,
            label: d.fullscreen ? 'Exit full' : 'Full screen',
            onPress: d.canFull ? () => _key('fullscreen') : null,
            lock: _touching,
          ),
        ]),
        const SizedBox(height: 8),

        // ── volume · mute / keyboard · page ──
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.center, children: [
          _Rocker(
            label: 'VOL',
            sub: d.volumeLabel,
            upIcon: Icons.add_rounded,
            downIcon: Icons.remove_rounded,
            enabled: d.canVolume,
            onUp: () => d.nudgeVolume(10),
            onDown: () => d.nudgeVolume(-10),
            lock: _touching,
          ),
          Column(mainAxisSize: MainAxisSize.min, children: [
            _LabeledRound(
              icon: d.muted ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              label: d.muted ? 'Unmute' : 'Mute',
              onPress: d.canVolume ? d.toggleMute : null,
              lock: _touching,
              size: 38,
            ),
            const SizedBox(height: 8),
            _LabeledRound(icon: Icons.keyboard_alt_outlined, label: 'Keyboard', onPress: d.canKeyboard ? _openKeyboard : null, lock: _touching, size: 38),
          ]),
          _Rocker(
            label: 'PAGE',
            sub: '',
            upIcon: Icons.keyboard_arrow_up_rounded,
            downIcon: Icons.keyboard_arrow_down_rounded,
            enabled: d.canPage,
            onUp: () => _key('chup'),
            onDown: () => _key('chdown'),
            lock: _touching,
          ),
        ]),
        const SizedBox(height: 8),

        // ── transport ──
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: Ui.bg.withValues(alpha: .45),
            borderRadius: BorderRadius.circular(32),
            border: Border.all(color: Ui.line),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            _Round(icon: Icons.replay_10_rounded, size: 38, onPress: d.canTransport ? () => _key('rewind') : null, lock: _touching, semantics: 'Back 10 seconds'),
            _Round(
              icon: d.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 52,
              tone: _Tone.accent,
              iconSize: 28,
              onPress: d.canTransport ? d.togglePlay : null,
              lock: _touching,
              semantics: d.isPlaying ? 'Pause' : 'Play',
            ),
            _Round(icon: Icons.forward_10_rounded, size: 38, onPress: d.canTransport ? () => _key('forward') : null, lock: _touching, semantics: 'Forward 10 seconds'),
            _Round(icon: Icons.stop_rounded, size: 38, onPress: d.canStop ? d.stop : null, lock: _touching, semantics: 'Stop'),
          ]),
        ),
        if (d.hasBackup) ...[
          const SizedBox(height: 8),
          _Pill(
            icon: Icons.swap_horiz_rounded,
            label: 'Switch to backup stream',
            lock: _touching,
            onPress: () {
              if (!d.switchBackup()) decoderToast(context, d.notReadyMessage);
            },
          ),
        ],
        const SizedBox(height: 8),

        // ── shortcuts (receiver apps / Kodi windows) or now playing ──
        if (quick.isNotEmpty) ...[
          Align(alignment: Alignment.centerLeft, child: Text('QUICK ACCESS',
            style: TextStyle(color: Ui.muted, fontSize: 9, letterSpacing: 1.3, fontWeight: FontWeight.w900))),
          const SizedBox(height: 6),
          tiles(quick.take(3).toList()),
          const SizedBox(height: 6),
          tiles(quick.skip(3).take(3).toList()),
        ] else
          d.nowPlaying() ?? const SizedBox.shrink(),
      ]),
    );
  }

  /// Fixed-height status chip. The title always stays on ONE line: it shrinks
  /// to fit the space it is given and is abbreviated with an ellipsis when it
  /// is extremely long, so it can never push the navigation wheel smaller.
  static const double _topRowHeight = 40;

  String _abbrev(String s, {int max = 40}) {
    final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.length <= max) return t;
    return '${t.substring(0, max - 1).trimRight()}…';
  }

  Widget _statusChip(bool playing) => Container(
    height: _topRowHeight,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    decoration: BoxDecoration(
      color: Ui.bg.withValues(alpha: .5),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Ui.line),
    ),
    child: Row(children: [
      Icon(playing ? Icons.play_circle_fill_rounded : Icons.settings_remote_rounded, size: 18, color: Ui.red),
      const SizedBox(width: 6),
      Expanded(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            _abbrev(d.screenLabel),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, fontSize: 12.5, height: 1.1),
          ),
        ),
      ),
    ]),
  );

  /// One-line connection card, so the whole remote fits on screen without
  /// scrolling.
  Widget _compactConnectionCard() => Container(
    padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
    decoration: BoxDecoration(
      color: Ui.card,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Ui.line),
    ),
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(Icons.connected_tv_rounded, size: 22, color: Ui.red),
        const SizedBox(width: 8),
        Expanded(child: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, fontSize: 13))),
        Icon(Icons.circle, size: 9, color: d.live ? Colors.green : Ui.muted),
        const SizedBox(width: 4),
        if (widget.switchLabel != null)
          TextButton(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: widget.onSwitch,
            child: Text('→ ${widget.switchLabel}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
          ),
        TextButton(
          style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
          onPressed: () async { await d.disconnect(); },
          child: const Text('Disconnect', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
        ),
      ]),
      if (d.error != null) Padding(padding: const EdgeInsets.only(bottom: 4),
        child: Text(d.error!, style: TextStyle(color: Ui.red, fontSize: 11))),
    ]),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: d.listenable,
    builder: (context, _) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Column(children: [
        _compactConnectionCard(),
        const SizedBox(height: 8),
        // The remote uses all the remaining width and height. On very short
        // screens it is scaled down uniformly instead of scrolling.
        Expanded(child: LayoutBuilder(builder: (context, box) {
          const minH = 520.0;
          return FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: box.maxWidth,
              height: math.max(box.maxHeight, minH),
              child: _remote(),
            ),
          );
        })),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(d.hasCursor ? Icons.mouse_rounded : Icons.info_outline_rounded, size: 15, color: Ui.muted),
            const SizedBox(width: 6),
            Flexible(child: Text(d.hint, textAlign: TextAlign.center,
              style: TextStyle(color: Ui.muted, fontSize: 11.5, fontWeight: FontWeight.w600))),
          ]),
        ),
      ]),
    ),
  );
}

// ═══════════════════════════ remote widgets ═══════════════════════════

enum _Tone { normal, accent, danger }

/// A button that reacts the moment a finger touches it (like a real remote),
/// shrinks while pressed, and optionally repeats while it is held down.
class _Press extends StatefulWidget {
  final VoidCallback? onPress;
  final ValueNotifier<int>? lock;
  final int repeatMs; // 0 = no repeat
  final Widget Function(bool pressed) builder;
  const _Press({required this.onPress, required this.builder, this.lock, this.repeatMs = 0});
  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> {
  bool _down = false;
  Timer? _hold;
  Timer? _rep;

  void _stopTimers() {
    _hold?.cancel();
    _rep?.cancel();
    _hold = null;
    _rep = null;
  }

  void _start() {
    final cb = widget.onPress;
    if (cb == null || _down) return;
    setState(() => _down = true);
    widget.lock?.value++;
    HapticFeedback.selectionClick();
    cb();
    if (widget.repeatMs > 0) {
      _hold = Timer(const Duration(milliseconds: 380), () {
        _rep = Timer.periodic(Duration(milliseconds: widget.repeatMs), (_) {
          final c = widget.onPress;
          if (c == null) {
            _stopTimers();
            return;
          }
          c();
        });
      });
    }
  }

  void _end() {
    if (!_down) return;
    _stopTimers();
    final l = widget.lock;
    if (l != null && l.value > 0) l.value--;
    if (mounted) setState(() => _down = false);
  }

  @override
  void dispose() {
    _stopTimers();
    if (_down) {
      final l = widget.lock;
      if (l != null && l.value > 0) l.value--;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPress != null;
    return Opacity(
      opacity: enabled ? 1 : .38,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _start(),
        onPointerUp: (_) => _end(),
        onPointerCancel: (_) => _end(),
        child: AnimatedScale(
          scale: _down ? .92 : 1,
          duration: const Duration(milliseconds: 70),
          child: widget.builder(_down),
        ),
      ),
    );
  }
}

Color _toneFill(_Tone t, bool pressed) {
  switch (t) {
    case _Tone.accent:
      return Ui.red.withValues(alpha: pressed ? .45 : .22);
    case _Tone.danger:
      return const Color(0xFFF0445E).withValues(alpha: pressed ? .4 : .18);
    case _Tone.normal:
      return pressed ? Ui.line : Ui.card;
  }
}

Color _toneBorder(_Tone t) {
  switch (t) {
    case _Tone.accent:
      return Ui.red;
    case _Tone.danger:
      return const Color(0x99F0445E);
    case _Tone.normal:
      return Ui.line;
  }
}

Color _toneIcon(_Tone t) {
  switch (t) {
    case _Tone.accent:
      return Ui.red;
    case _Tone.danger:
      return const Color(0xFFFF7185);
    case _Tone.normal:
      return Ui.text;
  }
}

class _Round extends StatelessWidget {
  final IconData icon;
  final double size;
  final double? iconSize;
  final _Tone tone;
  final VoidCallback? onPress;
  final ValueNotifier<int>? lock;
  final int repeatMs;
  final String? semantics;
  const _Round({
    required this.icon,
    required this.onPress,
    this.size = 56,
    this.iconSize,
    this.tone = _Tone.normal,
    this.lock,
    this.repeatMs = 0,
    this.semantics,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: semantics,
    child: _Press(
      onPress: onPress,
      lock: lock,
      repeatMs: repeatMs,
      builder: (pressed) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _toneFill(tone, pressed),
          border: Border.all(color: _toneBorder(tone), width: tone == _Tone.normal ? 1 : 1.6),
          boxShadow: pressed ? null : [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 8, offset: const Offset(0, 3))],
        ),
        child: Icon(icon, size: iconSize ?? size * .46, color: _toneIcon(tone)),
      ),
    ),
  );
}

class _LabeledRound extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPress;
  final ValueNotifier<int>? lock;
  final _Tone tone;
  final double size;
  const _LabeledRound({
    required this.icon,
    required this.label,
    required this.onPress,
    this.lock,
    this.tone = _Tone.normal,
    this.size = 46,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 66,
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      _Round(icon: icon, onPress: onPress, lock: lock, tone: tone, size: size, semantics: label),
      const SizedBox(height: 4),
      FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1,
        style: TextStyle(color: Ui.muted, fontSize: 10, fontWeight: FontWeight.w700))),
    ]),
  );
}

/// Vertical two-way pill (volume / page) like the rockers on a TV remote.
class _Rocker extends StatelessWidget {
  final String label;
  final String sub;
  final IconData upIcon;
  final IconData downIcon;
  final bool enabled;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final ValueNotifier<int> lock;
  const _Rocker({
    required this.label,
    required this.sub,
    required this.upIcon,
    required this.downIcon,
    required this.enabled,
    required this.onUp,
    required this.onDown,
    required this.lock,
  });

  Widget _half(IconData icon, VoidCallback cb, bool top) => _Press(
    onPress: enabled ? cb : null,
    lock: lock,
    repeatMs: 170,
    builder: (pressed) => Container(
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: pressed ? Ui.red.withValues(alpha: .28) : Colors.transparent,
        borderRadius: BorderRadius.vertical(
          top: top ? const Radius.circular(26) : Radius.zero,
          bottom: top ? Radius.zero : const Radius.circular(26),
        ),
      ),
      child: Icon(icon, size: 24, color: Ui.text),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    width: 58,
    decoration: BoxDecoration(
      color: Ui.card,
      borderRadius: BorderRadius.circular(28),
      border: Border.all(color: Ui.line),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .22), blurRadius: 8, offset: const Offset(0, 3))],
    ),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      _half(upIcon, onUp, true),
      Container(
        height: 30,
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(label, style: TextStyle(color: Ui.muted, fontSize: 10, fontWeight: FontWeight.w900, letterSpacing: .8)),
          if (sub.isNotEmpty) Text(sub, style: TextStyle(color: Ui.red, fontSize: 9, fontWeight: FontWeight.w800)),
        ]),
      ),
      _half(downIcon, onDown, false),
    ]),
  );
}

class _Pill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPress;
  final ValueNotifier<int> lock;
  const _Pill({required this.icon, required this.label, required this.onPress, required this.lock});

  @override
  Widget build(BuildContext context) => _Press(
    onPress: onPress,
    lock: lock,
    builder: (pressed) => Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        color: _toneFill(_Tone.accent, pressed),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Ui.red),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 18, color: Ui.red),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: Ui.text, fontWeight: FontWeight.w800, fontSize: 12)),
      ]),
    ),
  );
}

class _AppTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onPress;
  final ValueNotifier<int> lock;
  const _AppTile({required this.icon, required this.label, required this.color, required this.onPress, required this.lock});

  @override
  Widget build(BuildContext context) => _Press(
    onPress: onPress,
    lock: lock,
    builder: (pressed) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Color.alphaBlend(color.withValues(alpha: pressed ? .34 : .16), Ui.card),
        border: Border.all(color: color.withValues(alpha: .55)),
      ),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: Icon(icon, size: 15, color: Colors.white),
        ),
        const SizedBox(height: 4),
        FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1,
          style: TextStyle(color: Ui.text, fontSize: 10, fontWeight: FontWeight.w800))),
      ]),
    ),
  );
}

/// The navigation wheel: four arrow segments around a round OK button.
/// Touch reacts instantly, sliding the finger moves to the next segment and
/// holding an arrow repeats it, exactly like holding a TV remote key.
class _DPad extends StatefulWidget {
  final bool Function(String) onKey;
  /// Touchpad movement (logical px) while a finger drags on the OK button.
  final void Function(double dx, double dy)? onCursor;
  final ValueNotifier<int> lock;
  const _DPad({required this.onKey, required this.lock, this.onCursor});
  @override
  State<_DPad> createState() => _DPadState();
}

class _DPadState extends State<_DPad> {
  String? _zone;
  bool _touching = false;
  Timer? _hold;
  Timer? _rep;

  // OK button doubles as a touchpad: a tap clicks, a drag moves the cursor.
  bool _okActive = false;
  bool _dragging = false;
  Offset _okStart = Offset.zero;
  Offset _okLast = Offset.zero;
  double _pdx = 0, _pdy = 0;
  DateTime _lastSend = DateTime.fromMillisecondsSinceEpoch(0);

  static const okRatio = .40;
  static const _dragSlop = 9.0;

  String? _hit(Offset p, double size) {
    final r0 = size / 2;
    final d = p - Offset(r0, r0);
    final r = d.distance;
    if (r > r0) return null;
    if (r < r0 * okRatio) return 'enter';
    final a = math.atan2(d.dy, d.dx); // 0 = right, pi/2 = down
    if (a >= -math.pi / 4 && a < math.pi / 4) return 'right';
    if (a >= math.pi / 4 && a < 3 * math.pi / 4) return 'down';
    if (a >= -3 * math.pi / 4 && a < -math.pi / 4) return 'up';
    return 'left';
  }

  void _stopTimers() {
    _hold?.cancel();
    _rep?.cancel();
    _hold = null;
    _rep = null;
  }

  void _press(String zone) {
    _stopTimers();
    setState(() => _zone = zone);
    HapticFeedback.lightImpact();
    if (!widget.onKey(zone)) return;
    if (zone == 'enter') return;
    _hold = Timer(const Duration(milliseconds: 380), () {
      _rep = Timer.periodic(const Duration(milliseconds: 120), (_) {
        if (!widget.onKey(zone)) _stopTimers();
      });
    });
  }

  void _down(Offset p, double size) {
    if (!_touching) {
      _touching = true;
      widget.lock.value++;
    }
    final z = _hit(p, size);
    if (z == 'enter') {
      // Wait to see whether this becomes a drag (cursor) or a tap (click).
      _stopTimers();
      _okActive = true;
      _dragging = false;
      _okStart = p;
      _okLast = p;
      _pdx = 0;
      _pdy = 0;
      setState(() => _zone = 'enter');
      return;
    }
    if (z != null) _press(z);
  }

  void _flushCursor(bool force) {
    if (_pdx == 0 && _pdy == 0) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastSend).inMilliseconds < 28) return;
    _lastSend = now;
    widget.onCursor?.call(_pdx, _pdy);
    _pdx = 0;
    _pdy = 0;
  }

  void _move(Offset p, double size) {
    if (!_touching) return;
    if (_okActive) {
      final d = p - _okLast;
      _okLast = p;
      if (!_dragging) {
        final off = p - _okStart;
        if (off.distance < _dragSlop) return;
        _dragging = true;
        HapticFeedback.selectionClick();
        _pdx += off.dx;
        _pdy += off.dy;
        setState(() {});
      } else {
        _pdx += d.dx;
        _pdy += d.dy;
      }
      _flushCursor(false);
      return;
    }
    final z = _hit(p, size);
    if (z == _zone) return;
    if (z == null) {
      _stopTimers();
      setState(() => _zone = null);
    } else {
      _press(z);
    }
  }

  void _up({bool cancel = false}) {
    _stopTimers();
    if (_okActive) {
      if (_dragging) {
        _flushCursor(true);
      } else if (!cancel) {
        HapticFeedback.lightImpact();
        widget.onKey('enter'); // tap = click (two quick taps = double click on the receiver)
      }
      _okActive = false;
      _dragging = false;
    }
    if (_touching) {
      _touching = false;
      if (widget.lock.value > 0) widget.lock.value--;
    }
    if (mounted) setState(() => _zone = null);
  }

  @override
  void dispose() {
    _stopTimers();
    if (_touching && widget.lock.value > 0) widget.lock.value--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
    final size = math.min(c.maxWidth, c.hasBoundedHeight ? c.maxHeight : 260.0);
    return Center(
      child: Semantics(
        label: 'Navigation wheel. Up, down, left, right and OK',
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => _down(e.localPosition, size),
          onPointerMove: (e) => _move(e.localPosition, size),
          onPointerUp: (_) => _up(),
          onPointerCancel: (_) => _up(cancel: true),
          child: SizedBox(
            width: size,
            height: size,
            child: CustomPaint(
              painter: _PadPainter(
                zone: _zone,
                dragging: _dragging,
                accent: Ui.red,
                surface: Ui.card,
                deep: Ui.bg,
                line: Ui.line,
                text: Ui.text,
              ),
            ),
          ),
        ),
      ),
    );
  });
}

class _PadPainter extends CustomPainter {
  final String? zone;
  final bool dragging;
  final Color accent;
  final Color surface;
  final Color deep;
  final Color line;
  final Color text;
  const _PadPainter({
    required this.zone,
    this.dragging = false,
    required this.accent,
    required this.surface,
    required this.deep,
    required this.line,
    required this.text,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    final okR = r * _DPadState.okRatio;

    // soft shadow + ring body
    canvas.drawCircle(c + const Offset(0, 6), r - 2,
      Paint()..color = Colors.black.withValues(alpha: .30)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12));
    canvas.drawCircle(c, r - 1, Paint()
      ..shader = RadialGradient(colors: [surface, Color.alphaBlend(deep.withValues(alpha: .55), surface)])
          .createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.drawCircle(c, r - 1, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = line);

    // pressed segment
    if (zone != null && zone != 'enter') {
      double start;
      switch (zone) {
        case 'right':
          start = -math.pi / 4;
          break;
        case 'down':
          start = math.pi / 4;
          break;
        case 'left':
          start = 3 * math.pi / 4;
          break;
        default: // up
          start = -3 * math.pi / 4;
      }
      const sweep = math.pi / 2;
      final path = Path()
        ..arcTo(Rect.fromCircle(center: c, radius: r - 2), start, sweep, true)
        ..arcTo(Rect.fromCircle(center: c, radius: okR + 6), start + sweep, -sweep, false)
        ..close();
      canvas.drawPath(path, Paint()..color = accent.withValues(alpha: .34));
    }

    // diagonal dividers
    final div = Paint()..color = line.withValues(alpha: .8)..strokeWidth = 1.3..strokeCap = StrokeCap.round;
    for (final a in [math.pi / 4, 3 * math.pi / 4, 5 * math.pi / 4, 7 * math.pi / 4]) {
      final dir = Offset(math.cos(a), math.sin(a));
      canvas.drawLine(c + dir * (okR + 12), c + dir * (r - 12), div);
    }

    // arrows
    void chevron(String name, double angle) {
      final active = zone == name;
      final p = c + Offset(math.cos(angle), math.sin(angle)) * (r * .72);
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(angle + math.pi / 2);
      final s = r * .085;
      final path = Path()
        ..moveTo(-s * 1.2, s * .6)
        ..lineTo(0, -s * .7)
        ..lineTo(s * 1.2, s * .6);
      canvas.drawPath(path, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 5 : 4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = active ? accent : text.withValues(alpha: .9));
      canvas.restore();
    }
    chevron('up', -math.pi / 2);
    chevron('right', 0);
    chevron('down', math.pi / 2);
    chevron('left', math.pi);

    // OK button
    final okPressed = zone == 'enter' || dragging;
    canvas.drawCircle(c, okR + 3, Paint()..color = deep.withValues(alpha: .55));
    canvas.drawCircle(c, okR, Paint()..color = accent.withValues(alpha: okPressed ? .42 : .18));
    canvas.drawCircle(c, okR, Paint()..style = PaintingStyle.stroke..strokeWidth = 2.2..color = accent);
    final tp = TextPainter(
      text: TextSpan(text: 'OK', style: TextStyle(color: okPressed ? accent : text, fontSize: r * .15, fontWeight: FontWeight.w900, letterSpacing: 1.2)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _PadPainter old) =>
      old.zone != zone || old.dragging != dragging || old.accent != accent || old.surface != surface || old.line != line || old.text != text || old.deep != deep;
}
