import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:screen_share_plugin/screen_share_plugin.dart' show ScreenSharePlugin, ScreenShareOptions;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'background_playback.dart';
import '../models/cast_target.dart';
import 'stream_resolver.dart' show StreamKind, StreamResolver;

/// Streams the Android display to a browser / Deeprowss TV Receiver over a
/// local-network WebRTC connection. Signalling stays on the phone; the video
/// itself is peer-to-peer and is not uploaded to a Deeprowss server.
class DeeprowssMirrorService extends ChangeNotifier {
  DeeprowssMirrorService._();
  static final DeeprowssMirrorService instance = DeeprowssMirrorService._();

  HttpServer? _server;
  WebSocket? _socket;
  Completer<void>? _stopAck;
  RTCPeerConnection? _peerConnection;
  final List<RTCIceCandidate> _pendingRemoteCandidates = [];
  bool _creatingPeer = false;
  String? _relayRoom;
  String? _relayToken;
  int _relayCursor = 0;
  bool _relayPolling = false;
  Timer? _relayTimer;
  static const String _relayBase = 'https://deeprowss-feed.deeprows.workers.dev';
  bool get usingQrPairing => _relayRoom != null && _relayToken != null;
  bool _stopping = false;
  int _failedPairAttempts = 0;
  MediaStream? _screenStream;
  String? _pin;
  String? _url;
  bool _starting = false;
  bool running = false;
  bool connected = false;
  bool audioShared = false;

  /// Why phone sound is not being sent (null when it is, or not yet known).
  String? audioNote;

  /// True when the session only sends a channel link to the receiver page
  /// (no screen capture). The receiver plays the stream itself, so the phone
  /// can be minimised or locked.
  bool urlMode = false;

  /// While mirroring with sound, silence the phone's own speaker so the audio
  /// only plays on the TV / laptop. The previous volume is restored on stop.
  bool mutePhone = true;
  double? _savedVolume;

  /// Experimental: capture through flutter_webrtc itself, which can include
  /// the phone's sound on some phones where the screen-share plugin cannot.
  bool alternateCapture = false;

  void setAlternateCapture(bool value) {
    alternateCapture = value;
    notifyListeners();
  }

  Future<void> setMutePhone(bool value) async {
    mutePhone = value;
    if (running && audioShared) {
      if (value) { await _applyPhoneMute(); } else { await _restorePhoneVolume(); }
    }
    notifyListeners();
  }

  Future<void> _applyPhoneMute() async {
    if (_savedVolume != null) return;
    try {
      _savedVolume = await BackgroundPlayback.getVolume();
      await BackgroundPlayback.setVolume(0);
    } catch (_) {
      _savedVolume = null;
    }
  }

  Future<void> _restorePhoneVolume() async {
    final v = _savedVolume;
    _savedVolume = null;
    if (v == null) return;
    try { await BackgroundPlayback.setVolume(v); } catch (_) {}
  }
  Map<String, dynamic>? _pendingPlay;
  String nowPlayingTitle = '';
  String nowPlayingKind = '';
  int receiverVolume = 100;
  // Live state reported by the receiver page / Android TV app.
  bool receiverPlaying = true;

  /// True while the receiver holds an unused backup stream for this event.
  bool receiverHasBackup = false;
  bool receiverMuted = false;
  bool receiverPlayerOpen = false;
  bool receiverFullscreen = false;
  bool receiverOverlay = false; // a dialog / sheet is open on the receiver
  String receiverMode = 'idle'; // idle | media | iframe | mirror
  String receiverView = 'landing'; // landing | movies | connect
  String receiverPlatform = 'web'; // web | windows (the Deeprowss Cinema exe) | tv
  bool get receiverIsDesktop => receiverPlatform == 'windows';
  bool get receiverIsTv => receiverPlatform == 'tv'; // Android TV / Tizen / webOS: player is always full screen
  DateTime _volumeSetAt = DateTime.fromMillisecondsSinceEpoch(0);
  String status = 'Not running';
  String? error;

  String? get url => _url;
  String? get pin => _pin;
  // Serve the receiver page from this same local HTTP origin. A GitHub Pages
  // HTTPS page cannot open an insecure ws:// connection to the phone on modern
  // browsers (mixed-content blocking), so the TV opens this LAN URL directly.
  String? get pairingUrl => _url == null || _pin == null
      ? null
      : Uri.parse('https://deeprows.github.io/myflutter-app/assets/receiver/').replace(queryParameters: {'host': Uri.parse(_url!).host + ':' + Uri.parse(_url!).port.toString(), 'pin': _pin!}).toString();

  Future<void> start({bool captureScreen = true, String? relayRoom, String? relayToken}) async {
    if (running || _starting) return;
    _starting = true;
    error = null;
    urlMode = !captureScreen;
    _relayRoom = relayRoom;
    _relayToken = relayToken;
    _relayCursor = 0;
    status = usingQrPairing ? 'Connecting to the TV…' : 'Preparing local mirroring session…';
    notifyListeners();
    try {
      _pin = (Random.secure().nextInt(900000) + 100000).toString();
      _failedPairAttempts = 0;
      if (usingQrPairing) {
        _url = null;
        _pin = null;
      } else {
        final localNetworkAllowed = await BackgroundPlayback.requestLocalNetwork();
        if (!localNetworkAllowed) throw StateError('Allow Deeprowss to access devices on your local network, then try again.');
        final ip = await _findLanAddress();
        if (ip == null) throw StateError('Could not find your Wi-Fi IP address. Connect to the same Wi-Fi as your TV.');
        _server = await HttpServer.bind(InternetAddress(ip), 37027, shared: true);
        unawaited(_serve(_server!));
        _url = 'http://' + ip + ':' + _server!.port.toString();
      }

      if (captureScreen) {
        // Phone audio (games, videos, music) is captured with Android's
        // AudioPlaybackCapture (Android 10+), which needs the microphone
        // (RECORD_AUDIO) permission. If it is refused or unsupported we still
        // mirror the video, just without sound.
        audioNote = null;
        var wantAudio = false;
        try {
          wantAudio = (await Permission.microphone.request()).isGranted;
        } catch (_) {}
        if (!wantAudio) audioNote = 'Audio permission was not granted, so no phone sound is sent.';
        Future<MediaStream?> capture(bool audio) => ScreenSharePlugin.startScreenShare(
              options: ScreenShareOptions(
                audio: audio,
                frameRate: 20,
                androidNotificationTitle: 'Deeprowss screen mirroring',
                androidNotificationText: 'Your screen is being shared with a TV',
                androidFullScreenOnly: true,
              ),
              onStopped: () => unawaited(stop()),
            );
        if (alternateCapture) {
          try {
            final s = await navigator.mediaDevices.getDisplayMedia({
              'video': {'frameRate': 20},
              'audio': true,
            });
            if (s.getVideoTracks().isNotEmpty) {
              _screenStream = s;
              for (final track in s.getVideoTracks()) {
                track.onEnded = () => unawaited(stop());
              }
            }
          } catch (e) {
            _screenStream = null;
            audioNote = 'Alternate capture is not available on this phone, using the standard capture.';
          }
        }
        try {
          _screenStream ??= await capture(wantAudio);
        } catch (e) {
          final m = e.toString().toLowerCase();
          final refused = m.contains('permission') || m.contains('denied') || m.contains('cancel');
          if (!wantAudio || refused) rethrow;
          wantAudio = false;
          audioNote = 'Phone audio capture failed: $e';
          _screenStream = await capture(false);
        }
        audioShared = wantAudio && (_screenStream?.getAudioTracks().isNotEmpty ?? false);
        if (wantAudio && !audioShared) {
          audioNote = 'The screen-share plugin sent no audio track, so phone sound cannot be mirrored with it. The phone stays unmuted.';
        }
        // Keep the phone awake: Android ends a full-screen capture when the
        // phone is locked, so the screen must not time out while mirroring.
        try { await WakelockPlus.enable(); } catch (_) {}
        if (audioShared && mutePhone) await _applyPhoneMute();
      }
      running = true;
      status = usingQrPairing ? 'Paired with TV · preparing video…' : (captureScreen ? 'Waiting for your TV to connect…' : 'Open the receiver page and connect to start the channel');
      notifyListeners();
      if (usingQrPairing) {
        _relayTimer?.cancel();
        _relayTimer = Timer.periodic(const Duration(milliseconds: 650), (_) => unawaited(_pollRelay()));
        unawaited(_relaySend({'type': 'hello'}));
        if (_screenStream != null) await _createPeerConnection();
      } else if (_socket != null) await _createPeerConnection();
    } catch (e) {
      error = _friendlyError(e);
      status = 'Could not start mirroring';
      urlMode = false;
      _pendingPlay = null;
      _stopping = true;
      try { await WakelockPlus.disable(); } catch (_) {}
      await _restorePhoneVolume();
      await _releaseResources(stopCapture: true);
      _stopping = false;
      notifyListeners();
      rethrow;
    } finally {
      _starting = false;
    }
  }

  Future<void> _serve(HttpServer server) async {
    try {
      await for (final request in server) {
        if (request.uri.path == '/ws') {
          if (_failedPairAttempts >= 10) {
            request.response
              ..statusCode = HttpStatus.tooManyRequests
              ..write('Too many pairing attempts. Restart mirroring in Deeprowss.');
            await request.response.close();
            continue;
          }
          if (request.uri.queryParameters['pin'] != _pin || _pin == null) {
            _failedPairAttempts++;
            request.response
              ..statusCode = HttpStatus.forbidden
              ..write('Invalid Deeprowss pairing code');
            await request.response.close();
            continue;
          }
          if (!WebSocketTransformer.isUpgradeRequest(request)) {
            request.response
              ..statusCode = HttpStatus.badRequest
              ..write('WebSocket upgrade required');
            await request.response.close();
            continue;
          }
          final incoming = await WebSocketTransformer.upgrade(request);
          if (_socket != null) {
            await incoming.close(WebSocketStatus.policyViolation, 'A receiver is already connected');
            continue;
          }
          _socket = incoming;
          connected = true;
          incoming.listen(_onSignal,
            onError: (_) => _receiverDisconnected(),
            onDone: _receiverDisconnected,
            cancelOnError: true,
          );
          status = 'TV connected · establishing video…';
          notifyListeners();
          _flushPending();
          if (_screenStream != null) await _createPeerConnection();
          continue;
        }

        if (request.method == 'GET' && (request.uri.path == '/' || request.uri.path == '/index.html')) {
          try {
            final html = await rootBundle.loadString('assets/receiver/index.html');
            request.response
              ..statusCode = HttpStatus.ok
              ..headers.contentType = ContentType.html
              ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
              ..headers.set('x-content-type-options', 'nosniff')
              ..write(html);
          } catch (e) {
            request.response
              ..statusCode = HttpStatus.internalServerError
              ..write('Deeprowss receiver page could not be loaded: $e');
          }
          await request.response.close();
          continue;
        }

        request.response
          ..statusCode = HttpStatus.notFound
          ..write('Not found');
        await request.response.close();
      }
    } catch (e) {
      if (running) {
        error = 'Receiver server stopped: $e';
        status = 'Receiver connection ended';
        notifyListeners();
      }
    }
  }

  Future<void> _onSignal(dynamic raw) async {
    try {
      final message = jsonDecode(raw as String) as Map<String, dynamic>;
      switch (message['type']) {
        case 'ready':
          requestReceiverState();
          _flushPending();
          if (_screenStream != null) await _createPeerConnection();
          break;
        case 'answer':
          final pc = _peerConnection;
          if (pc == null) return;
          await pc.setRemoteDescription(
            RTCSessionDescription(message['sdp'] as String?, message['sdpType'] as String? ?? 'answer'),
          );
          for (final candidate in List<RTCIceCandidate>.from(_pendingRemoteCandidates)) {
            await pc.addCandidate(candidate);
          }
          _pendingRemoteCandidates.clear();
          break;
        case 'candidate':
          final pc = _peerConnection;
          if (pc == null) return;
          final candidate = message['candidate'] as Map<String, dynamic>?;
          if (candidate != null) {
            final parsed = RTCIceCandidate(
              candidate['candidate'] as String?,
              candidate['sdpMid'] as String?,
              (candidate['sdpMLineIndex'] as num?)?.toInt(),
            );
            if (await pc.getRemoteDescription() == null) {
              _pendingRemoteCandidates.add(parsed);
            } else {
              await pc.addCandidate(parsed);
            }
          }
          break;
        case 'receiver-status':
          final detail = message['message'];
          if (detail is String && detail.isNotEmpty) status = detail;
          notifyListeners();
          break;
        case 'receiver-state':
          connected = true;
          receiverMode = (message['mode'] as String?) ?? 'idle';
          receiverView = (message['view'] as String?) ?? receiverView;
          receiverPlatform = (message['platform'] as String?) ?? receiverPlatform;
          receiverPlayerOpen = message['playerOpen'] == true;
          receiverPlaying = message['playing'] != false;
          receiverHasBackup = message['hasBackup'] == true;
          receiverMuted = message['muted'] == true;
          receiverFullscreen = message['fullscreen'] == true;
          receiverOverlay = message['overlay'] == true;
          final vol = (message['volume'] as num?)?.round();
          // Do not fight the slider while the user is dragging it.
          if (vol != null && DateTime.now().difference(_volumeSetAt).inMilliseconds > 1500) {
            receiverVolume = vol.clamp(0, 100).toInt();
          }
          final title = message['title'];
          if (title is String && title.isNotEmpty && receiverPlayerOpen) nowPlayingTitle = title;
          if (running && status.startsWith('Paired')) status = 'Receiver connected';
          notifyListeners();
          break;
        case 'stop-complete':
          if (!(_stopAck?.isCompleted ?? true)) _stopAck!.complete();
          break;
        case 'stop':
          await stop();
          break;
      }
    } catch (e) {
      error = 'The TV receiver sent an invalid connection message.';
      notifyListeners();
    }
  }

  Future<void> _createPeerConnection() async {
    if (_peerConnection != null || _creatingPeer || (_socket == null && !usingQrPairing) || _screenStream == null) return;
    _creatingPeer = true;
    try {
      final pc = await createPeerConnection({
        'sdpSemantics': 'unified-plan',
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
          {'urls': 'stun:stun1.l.google.com:19302'},
        ],
      });
      _peerConnection = pc;
      pc.onIceCandidate = (candidate) {
        if (candidate.candidate == null || _socket == null) return;
        _send({
          'type': 'candidate',
          'candidate': {
            'candidate': candidate.candidate,
            'sdpMid': candidate.sdpMid,
            'sdpMLineIndex': candidate.sdpMLineIndex,
          },
        });
      };
      pc.onConnectionState = (state) {
        final value = state.toString().toLowerCase();
        if (value.contains('connected')) {
          connected = true;
          status = audioShared ? 'Mirroring to your TV (with sound)' : 'Mirroring to your TV (no sound)';
        } else if (value.contains('failed')) {
          connected = false;
          status = 'Connection failed · keep both devices on the same Wi-Fi';
        } else if (value.contains('disconnected')) {
          connected = false;
          status = 'TV disconnected';
        } else if (value.contains('connecting')) {
          status = 'Connecting to TV…';
        }
        notifyListeners();
      };
      for (final track in _screenStream!.getTracks()) {
        await pc.addTrack(track, _screenStream!);
      }
      final offer = await pc.createOffer({
        'offerToReceiveAudio': false,
        'offerToReceiveVideo': false,
      });
      await pc.setLocalDescription(offer);
      _send({'type': 'offer', 'sdp': offer.sdp, 'sdpType': offer.type});
      status = 'Connecting to Deeprowss TV Receiver…';
      notifyListeners();
    } catch (e) {
      error = 'Could not create the video connection: $e';
      status = 'Connection failed';
      notifyListeners();
      await _closePeer();
    } finally {
      _creatingPeer = false;
    }
  }

  /// Sends a channel/video link to the receiver page, which plays it itself.
  /// Starts a receiver session (no screen capture) when none is running.
  Future<bool> sendChannel({
    required String url,
    required String title,
    StreamKind? kind,
    String? referer,
    String? userAgent,
    String? backupUrl,
    StreamKind? backupKind,
    List<CastTarget> streams = const [],
  }) async {
    if (url.trim().isEmpty || kind == StreamKind.invalid) return false;
    // A link with no stated type used to be sent as a video file, so web pages
    // (live match embeds) landed in the <video> tag and showed "paused".
    kind ??= StreamResolver.kindOfUrl(url);
    final backup = (backupUrl ?? '').trim();
    final bKind = backup.isEmpty ? null : (backupKind ?? StreamResolver.kindOfUrl(backup));
    if (!running) {
      try { await start(captureScreen: false); } catch (_) { return false; }
    }
    _pendingPlay = {
      'type': 'play',
      'url': url,
      'title': title,
      'kind': kind.name,
      if (backup.isNotEmpty) ...{
        'backupUrl': backup,
        'backupKind': bKind!.name,
        'backupMode': bKind == StreamKind.embed ? 'iframe' : 'media',
      },
      if (streams.isNotEmpty)
        'channels': streams
            .where((s) => (s.url ?? '').trim().isNotEmpty)
            .map((s) => <String, dynamic>{
                  'title': s.title,
                  'url': s.url,
                  'kind': (s.kind ?? StreamResolver.kindOfUrl(s.url!)).name,
                  if ((s.referer ?? '').trim().isNotEmpty) 'referer': s.referer,
                  if ((s.userAgent ?? '').trim().isNotEmpty) 'userAgent': s.userAgent,
                })
            .toList(),
      if ((referer ?? '').trim().isNotEmpty) 'referer': referer!.trim(),
      if ((userAgent ?? '').trim().isNotEmpty) 'userAgent': userAgent!.trim(),
      'mode': kind == StreamKind.embed ? 'iframe' : 'media',
    };
    nowPlayingTitle = title;
    nowPlayingKind = kind.name;
    // Keep a foreground media notification alive while the remote receiver
    // plays. Notification actions are forwarded over the same receiver socket.
    BackgroundPlayback.castActive = true;
    BackgroundPlayback.castHook = (action) {
      switch (action) {
        case 'play': case 'pause': case 'rewind': case 'forward':
          sendRemoteCommand(action);
          return true;
        case 'stop':
          sendRemoteCommand('stop');
          BackgroundPlayback.castActive = false;
          BackgroundPlayback.castHook = null;
          unawaited(BackgroundPlayback.stopCasting());
          return true;
        default:
          return false;
      }
    };
    unawaited(BackgroundPlayback.startCasting(title, 'Playing on Deeprowss receiver'));
    if (_socket != null || usingQrPairing) {
      _flushPending();
    } else {
      status = 'Open the receiver page and connect to start the channel';
      notifyListeners();
    }
    return true;
  }

  /// Stops the media on the receiver without ending the pairing session.
  /// Wait briefly for the browser to clear its video/iframe before changing
  /// the connection state or closing the socket.
  Future<void> stopPlayback() async {
    final socket = _socket;
    if ((socket == null || socket.readyState != WebSocket.open) && usingQrPairing && running) {
      _send({'type': 'remote', 'command': 'stop'});
      nowPlayingTitle = '';
      nowPlayingKind = '';
      receiverPlayerOpen = false;
      BackgroundPlayback.castHook = null;
      BackgroundPlayback.castActive = false;
      unawaited(BackgroundPlayback.stopCasting());
      status = 'Playback stopped on receiver';
      notifyListeners();
      return;
    }
    if (socket == null || socket.readyState != WebSocket.open) {
      nowPlayingTitle = '';
      nowPlayingKind = '';
      notifyListeners();
      return;
    }
    final ack = Completer<void>();
    _stopAck = ack;
    _send({'type': 'remote', 'command': 'stop'});
    try {
      await ack.future.timeout(const Duration(milliseconds: 650));
    } catch (_) {
      // The stop command has already been sent; do not keep the UI blocked.
    } finally {
      if (identical(_stopAck, ack)) _stopAck = null;
    }
    nowPlayingTitle = '';
    nowPlayingKind = '';
    BackgroundPlayback.castHook = null;
    BackgroundPlayback.castActive = false;
    unawaited(BackgroundPlayback.stopCasting());
    status = 'Playback stopped on receiver';
    notifyListeners();
  }

  /// Sends a remote command to the connected browser receiver. Embed providers
  /// may expose different control APIs; the receiver reports unsupported commands.
  void setReceiverVolume(double value) {
    receiverVolume = value.round().clamp(0, 100).toInt();
    _volumeSetAt = DateTime.now();
    if (receiverVolume > 0) receiverMuted = false;
    sendRemoteCommand('volume', value: receiverVolume.toDouble());
    notifyListeners();
  }

  /// Toggles mute on the receiver and updates the button immediately; the
  /// receiver then confirms the real state.
  bool toggleReceiverMute() {
    final ok = sendRemoteCommand(receiverMuted ? 'unmute' : 'mute');
    if (ok) {
      receiverMuted = !receiverMuted;
      notifyListeners();
    }
    return ok;
  }

  /// Asks the receiver to switch to the event's backup stream.
  bool switchToBackup() => sendRemoteCommand('backupstream');

  /// Toggles play / pause on the receiver.
  bool toggleReceiverPlay() {
    final ok = sendRemoteCommand(receiverPlaying ? 'pause' : 'play');
    if (ok) {
      receiverPlaying = !receiverPlaying;
      notifyListeners();
    }
    return ok;
  }

  /// Volume step in percent (positive or negative).
  void nudgeReceiverVolume(int delta) => setReceiverVolume((receiverVolume + delta).toDouble());

  /// TV-style navigation: up, down, left, right, enter, back, home, menu,
  /// chup / chdown (page up / down), backspace.
  bool sendRemoteKey(String key) => sendRemoteCommand(key);

  /// Asks the receiver to report its current state (used right after pairing).
  void requestReceiverState() => sendRemoteCommand('hello');

  /// Types text into the field that is focused on the receiver (search box,
  /// playlist URL...). With [submit] the receiver also presses Enter.
  bool sendRemoteText(String text, {bool submit = false}) =>
      sendRemoteCommand('text', value: submit ? 1.0 : 0.0, text: text);

  bool sendRemoteCommand(String command, {double? value, String? text}) {
    final direct = _socket != null && _socket!.readyState == WebSocket.open;
    // QR pairing has no direct socket: commands travel through the pairing relay.
    if (!direct && !(usingQrPairing && running)) return false;
    _send({'type': 'remote', 'command': command, if (value != null) 'value': value, if (text != null) 'text': text});
    return true;
  }

  void _flushPending() {
    final play = _pendingPlay;
    if (play == null || (_socket == null && !usingQrPairing)) return;
    _send(play);
    connected = true;
    status = 'Playing "${play['title']}" on the receiver page';
    notifyListeners();
  }

  void _send(Map<String, dynamic> value) {
    final socket = _socket;
    if (socket != null && socket.readyState == WebSocket.open) {
      socket.add(jsonEncode(value));
      return;
    }
    if (usingQrPairing) unawaited(_relaySend(value));
  }

  Future<void> _relaySend(Map<String, dynamic> value) async {
    final room = _relayRoom, token = _relayToken;
    if (room == null || token == null) return;
    try {
      final uri = Uri.parse(_relayBase + '/cast/send').replace(queryParameters: {'room':room,'token':token});
      final response = await http.post(uri, headers: {'content-type':'application/json'},
        body: jsonEncode({'sender':'phone','payload':value})).timeout(const Duration(seconds:8));
      if (response.statusCode != 200) {
        error = 'TV pairing relay rejected the message. Scan a fresh QR code.';
        notifyListeners();
      }
    } catch (_) {
      error = 'Could not reach the TV pairing service. Check your internet connection.';
      notifyListeners();
    }
  }

  Future<void> _pollRelay() async {
    if (!usingQrPairing || _relayPolling || !running) return;
    _relayPolling = true;
    try {
      final uri = Uri.parse(_relayBase + '/cast/poll').replace(queryParameters: {
        'room':_relayRoom!, 'token':_relayToken!, 'role':'phone', 'after':_relayCursor.toString()
      });
      final response = await http.get(uri).timeout(const Duration(seconds:8));
      final data = jsonDecode(response.body) as Map<String,dynamic>;
      if (response.statusCode != 200 || data['ok'] != true) {
        throw StateError(data['error']?.toString() ?? 'Pairing expired');
      }
      final messages = data['messages'] as List? ?? const [];
      for (final item in messages) {
        if (item is! Map) continue;
        final id = (item['id'] as num?)?.toInt() ?? 0;
        if (id > _relayCursor) _relayCursor = id;
        final payload = item['payload'];
        if (payload is Map) await _onSignal(jsonEncode(payload));
      }
    } catch (e) {
      if (e.toString().contains('expired')) {
        error = 'TV pairing expired. Scan the new QR code on your TV.';
        status = 'Pairing expired';
      } else {
        error = 'Connection to TV pairing service was interrupted.';
      }
      notifyListeners();
    } finally {
      _relayPolling = false;
    }
  }

  void _receiverDisconnected() {
    _socket = null;
    connected = false;
    unawaited(_closePeer());
    if (running) {
      status = urlMode
          ? 'Receiver disconnected · the channel keeps playing there'
          : 'TV disconnected · receiver can reconnect using the same code';
      notifyListeners();
    }
  }

  Future<void> _closePeer() async {
    final pc = _peerConnection;
    _peerConnection = null;
    if (pc != null) {
      try { await pc.close(); } catch (_) {}
      try { await pc.dispose(); } catch (_) {}
    }
  }

  Future<void> stop() async {
    if (_stopping || (!running && _server == null && _screenStream == null)) return;
    _stopping = true;
    status = 'Stopping mirroring…';
    await stopPlayback();
    notifyListeners();
    running = false;
    try { await WakelockPlus.disable(); } catch (_) {}
    await _restorePhoneVolume();
    await _releaseResources(stopCapture: true);
    connected = false;
    audioShared = false;
    audioNote = null;
    urlMode = false;
    _pendingPlay = null;
    BackgroundPlayback.castHook = null;
    BackgroundPlayback.castActive = false;
    unawaited(BackgroundPlayback.stopCasting());
    nowPlayingTitle = '';
    nowPlayingKind = '';
    receiverPlaying = true;
    receiverHasBackup = false;
    receiverMuted = false;
    receiverPlayerOpen = false;
    receiverOverlay = false;
    receiverMode = 'idle';
    receiverView = 'landing';
    receiverPlatform = 'web';
    status = 'Mirroring stopped';
    _stopping = false;
    notifyListeners();
  }

  Future<void> _releaseResources({required bool stopCapture}) async {
    _relayTimer?.cancel();
    _relayTimer = null;
    _relayRoom = null;
    _relayToken = null;
    _relayCursor = 0;
    final socket = _socket;
    _socket = null;
    try { await socket?.close(WebSocketStatus.normalClosure, 'Deeprowss stopped'); } catch (_) {}
    await _closePeer();
    if (stopCapture) {
      try { await ScreenSharePlugin.stopScreenShare(); } catch (_) {}
    }
    final stream = _screenStream;
    _screenStream = null;
    try { await stream?.dispose(); } catch (_) {}
    final server = _server;
    _server = null;
    try { await server?.close(force: true); } catch (_) {}
    _pin = null;
    _url = null;
    _failedPairAttempts = 0;
    _pendingRemoteCandidates.clear();
  }

  Future<String?> _findLanAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final addresses = interfaces.expand((i) => i.addresses).where((a) => !a.isLoopback).toList();
    for (final address in addresses) {
      final value = address.address;
      if (value.startsWith('192.168.') || value.startsWith('10.') || RegExp(r'^172\.(1[6-9]|2[0-9]|3[01])\.').hasMatch(value)) return value;
    }
    return addresses.isEmpty ? null : addresses.first.address;
  }

  String _friendlyError(Object e) {
    final value = e.toString().toLowerCase();
    if (value.contains('permission') || value.contains('denied')) {
      return 'Screen-capture permission was not granted. Allow screen sharing and try again.';
    }
    return e.toString().replaceFirst('Exception: ', '');
  }

  @override
  void dispose() {
    unawaited(stop());
    super.dispose();
  }
}
