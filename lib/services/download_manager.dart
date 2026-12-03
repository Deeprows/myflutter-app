import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, IOSink;
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:flutter_downloader/flutter_downloader.dart' as fd;
import 'package:open_filex/open_filex.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/download_task.dart';
import '../screens/decoder/stream_finder_page.dart'
    show FoundStream, HiddenStreamFinder, StreamFinderPage;
import 'download_options.dart' show DownloadOption;
import 'stream_resolver.dart';

// ------------------------------------------------------------- name helpers

String sanitizeFileName(String name) {
  var n = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  n = n.replaceAll(RegExp(r'^\.+'), '');
  if (n.length > 120) {
    final dot = n.lastIndexOf('.');
    final ext = (dot > 0 && n.length - dot <= 8) ? n.substring(dot) : '';
    n = n.substring(0, 120 - ext.length) + ext;
  }
  return n.isEmpty ? 'download' : n;
}

String fileNameFromUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return 'download';
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.isEmpty) return 'download';
  var last = segs.last;
  try {
    last = Uri.decodeComponent(last);
  } catch (_) {}
  return sanitizeFileName(last);
}

String? fileNameFromDisposition(String? header) {
  if (header == null || header.isEmpty) return null;
  final star = RegExp(r"filename\*\s*=\s*[^']*'[^']*'([^;]+)", caseSensitive: false)
      .firstMatch(header);
  if (star != null) {
    try {
      return sanitizeFileName(Uri.decodeComponent(star.group(1)!.trim()));
    } catch (_) {}
  }
  final plain = RegExp(r'filename\s*=\s*"?([^";]+)"?', caseSensitive: false)
      .firstMatch(header);
  if (plain != null) return sanitizeFileName(plain.group(1)!.trim());
  return null;
}

// ---------------------------------------------------- native callback bridge

const _portName = 'footbolive_downloader_port';

/// Runs in a background isolate: forwards progress to the UI isolate.
@pragma('vm:entry-point')
void downloadCallback(String id, int status, int progress) {
  final send = IsolateNameServer.lookupPortByName(_portName);
  send?.send([id, status, progress]);
}

// Native status codes (flutter_downloader): 1 enqueued, 2 running,
// 3 complete, 4 failed, 5 canceled, 6 paused.
DownloadStatus? _mapStatus(int s) {
  switch (s) {
    case 1:
    case 2:
      return DownloadStatus.downloading;
    case 3:
      return DownloadStatus.completed;
    case 4:
      return DownloadStatus.failed;
    case 6:
      return DownloadStatus.paused;
  }
  return null;
}

class _Probe {
  final String? error;
  final String? fileName;
  final int? total;
  const _Probe({this.error, this.fileName, this.total});
}

// ------------------------------------------------------------------ manager

/// Background downloader built on the native Android download service
/// (WorkManager + foreground notification via `flutter_downloader`).
///
/// Downloads keep running when the app is minimised or swiped away, show a
/// notification with progress, and are saved to the phone's Downloads folder.
class DownloadManager extends ChangeNotifier {
  DownloadManager._();
  static final DownloadManager instance = DownloadManager._();

  static const _prefsKey = 'downloads_v2';

  final List<DownloadTask> _tasks = [];
  final Set<String> _starting = {};
  bool _ready = false;
  bool _available = false;
  Timer? _notifyTimer;

  List<DownloadTask> get tasks => List.unmodifiable(_tasks);
  int get activeCount => _tasks.where((t) => t.active).length;
  bool get available => _available;

  Future<void> init() async {
    if (_ready) return;
    _ready = true;

    try {
      await fd.FlutterDownloader.initialize(debug: false, ignoreSsl: false);
      fd.FlutterDownloader.registerCallback(downloadCallback);
      _available = true;
    } catch (e) {
      debugPrint('FlutterDownloader init failed: $e');
    }

    // Progress updates from the background isolate.
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    port.listen(_onPort);

    // Our list (names, sizes) ...
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          _tasks
            ..clear()
            ..addAll(list.map(DownloadTask.tryParse).whereType<DownloadTask>());
        }
      }
    } catch (_) {}

    // ... reconciled with what the native side says happened meanwhile.
    if (_available) {
      try {
        final native = await fd.FlutterDownloader.loadTasks() ?? [];
        for (final t in List.of(_tasks)) {
          fd.DownloadTask? n;
          for (final x in native) {
            if (x.taskId == t.id) {
              n = x;
              break;
            }
          }
          if (n == null) {
            if (t.status != DownloadStatus.completed) {
              t.status = DownloadStatus.failed;
              t.error = 'This download was interrupted. Start it again.';
            }
            continue;
          }
          t.percent = n.progress;
          final s = n.status;
          if (s == fd.DownloadTaskStatus.complete) {
            t.status = DownloadStatus.completed;
            t.percent = 100;
          } else if (s == fd.DownloadTaskStatus.failed) {
            t.status = DownloadStatus.failed;
            t.error ??= 'Download failed. Tap retry.';
          } else if (s == fd.DownloadTaskStatus.paused) {
            t.status = DownloadStatus.paused;
          } else if (s == fd.DownloadTaskStatus.running ||
              s == fd.DownloadTaskStatus.enqueued) {
            t.status = DownloadStatus.downloading;
          } else if (s == fd.DownloadTaskStatus.canceled) {
            _tasks.remove(t);
          }
        }
      } catch (_) {}
    }
    _changed();
  }

  // ------------------------------------------------------------ bookkeeping

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _prefsKey, jsonEncode(_tasks.map((t) => t.toJson()).toList()));
    } catch (_) {}
  }

  void _tick() {
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(const Duration(milliseconds: 300), notifyListeners);
  }

  void _changed() {
    _notifyTimer?.cancel();
    notifyListeners();
    _save();
  }

  DownloadTask? _find(String id) {
    for (final t in _tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  void _onPort(dynamic data) {
    if (data is! List || data.length < 3) return;
    final id = data[0] as String;
    final status = data[1] as int;
    final progress = data[2] as int;
    final t = _find(id);
    if (t == null) return;

    final mapped = _mapStatus(status);
    if (progress >= 0) t.percent = progress;
    if (mapped == null) {
      // canceled / undefined
      if (status == 5) {
        _tasks.remove(t);
        _changed();
      }
      return;
    }
    final changed = mapped != t.status;
    t.status = mapped;
    if (mapped == DownloadStatus.completed) t.percent = 100;
    if (mapped == DownloadStatus.failed) {
      t.error = 'Download failed. Check your connection and tap retry.';
    } else {
      t.error = null;
    }
    changed ? _changed() : _tick();
  }

  // -------------------------------------------------------------------- API

  /// Starts a background download. Returns null on success, otherwise a
  /// message that can be shown to the user.
  Future<String?> enqueue(
    String url, {
    String referer = '',
    String cookie = '',
    String? name,
  }) async {
    if (!_available) {
      return 'Background downloads aren\'t available on this device.';
    }

    // Same link already in the list -> resume it instead of duplicating.
    for (final t in _tasks) {
      if (t.url == url && t.status != DownloadStatus.completed) {
        if (t.status == DownloadStatus.paused ||
            t.status == DownloadStatus.failed) {
          await resume(t.id);
        }
        return null;
      }
    }

    // A second tap while the first is still being checked does nothing.
    if (!_starting.add(url)) return null;
    try {
      return await _enqueue(url, referer, cookie, name);
    } finally {
      _starting.remove(url);
    }
  }

  Future<String?> _enqueue(
      String url, String referer, String cookie, String? name) async {
    final probe = await _probe(url, referer, cookie);
    if (probe.error != null) return probe.error;

    unawaited(_askNotificationPermission());

    final dir = await _saveDir();
    final fileName =
        sanitizeFileName(name ?? probe.fileName ?? fileNameFromUrl(url));
    final headers = <String, String>{
      'User-Agent': AppConfig.userAgent,
      if (referer.isNotEmpty) 'Referer': referer,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };

    String? id;
    try {
      id = await fd.FlutterDownloader.enqueue(
        url: url,
        savedDir: dir,
        fileName: fileName,
        headers: headers,
        showNotification: true,
        openFileFromNotification: true,
        saveInPublicStorage: true,
      );
    } catch (_) {}
    if (id == null) return 'Couldn\'t start the download.';

    _tasks.insert(
      0,
      DownloadTask(
        id: id,
        url: url,
        referer: referer,
        name: fileName,
        total: probe.total,
      ),
    );
    _changed();
    return null;
  }

  Future<void> pause(String id) async {
    final t = _find(id);
    if (t == null || !t.active) return;
    if (_isHls(t)) {
      t.status = DownloadStatus.paused;
      _changed();
      return;
    }
    try {
      await fd.FlutterDownloader.pause(taskId: id);
      t.status = DownloadStatus.paused;
      _changed();
    } catch (_) {}
  }

  Future<void> resume(String id) async {
    final t = _find(id);
    if (t == null || t.status == DownloadStatus.completed || t.active) return;
    if (_isHls(t)) {
      final wasFailed = t.status == DownloadStatus.failed;
      t.status = DownloadStatus.downloading;
      t.error = null;
      if (wasFailed) {
        t.percent = 0;
        unawaited(_runHls(t, t.referer, null));
      }
      _changed();
      return;
    }
    try {
      final newId = t.status == DownloadStatus.failed
          ? await fd.FlutterDownloader.retry(taskId: id)
          : await fd.FlutterDownloader.resume(taskId: id);
      if (newId != null) {
        t.id = newId;
        t.status = DownloadStatus.downloading;
        t.error = null;
        _changed();
      } else {
        t.status = DownloadStatus.failed;
        t.error = 'Couldn\'t resume. The server may not allow it.';
        _changed();
      }
    } catch (_) {
      t.status = DownloadStatus.failed;
      t.error = 'Couldn\'t resume. Open the link again.';
      _changed();
    }
  }

  /// Stops the task and removes it, deleting the file.
  Future<void> cancel(String id) async {
    final t = _find(id);
    if (t == null) return;
    if (t.active && !_isHls(t)) {
      try {
        await fd.FlutterDownloader.cancel(taskId: id);
      } catch (_) {}
    }
    await remove(id, deleteFile: true);
  }

  Future<void> remove(String id, {bool deleteFile = false}) async {
    final t = _find(id);
    if (t == null) return;
    _tasks.remove(t);
    _changed();
    if (_isHls(t)) {
      if (deleteFile) await _deleteQuietly(t.path);
      return;
    }
    try {
      await fd.FlutterDownloader.remove(
          taskId: id, shouldDeleteContent: deleteFile);
    } catch (_) {}
  }

  Future<void> clearFinished() async {
    final done =
        _tasks.where((t) => t.status == DownloadStatus.completed).toList();
    _tasks.removeWhere((t) => t.status == DownloadStatus.completed);
    _changed();
    for (final t in done) {
      if (_isHls(t)) continue;
      try {
        await fd.FlutterDownloader.remove(
            taskId: t.id, shouldDeleteContent: false);
      } catch (_) {}
    }
  }

  /// Opens a finished download with an installed app. False if it couldn't.
  Future<bool> open(String id) async {
    final t = _find(id);
    if (t != null && _isHls(t)) {
      final path = t.path;
      if (path == null) return false;
      try {
        final r = await OpenFilex.open(path);
        return r.type == ResultType.done;
      } catch (_) {
        return false;
      }
    }
    try {
      return await fd.FlutterDownloader.open(taskId: id);
    } catch (_) {
      return false;
    }
  }


  // ------------------------------------------- downloads from a video page

  final Set<String> _resolving = {};

  bool _isHls(DownloadTask t) => t.id.startsWith('hls_');

  Future<void> _deleteQuietly(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Saves the video behind a replay / highlight page. The page is opened
  /// invisibly to find the real video address (the same finder the TV
  /// casting uses), then:
  ///  * a plain file (mp4, webm, ...) goes to the background downloader,
  ///  * an HLS stream (m3u8) is fetched segment by segment and joined into
  ///    one file, shown in the Downloads list with progress.
  /// Returns null once the download has started, otherwise a message.
  Future<String?> enqueueFromPage(
    String pageUrl, {
    required String title,
    String referer = '',
  }) async {
    if (!_resolving.add(pageUrl)) return null; // second tap while looking
    try {
      var found = StreamFinderPage.cache[pageUrl];
      if (found == null) {
        final direct = StreamResolver.resolve(pageUrl);
        if (direct.kind == StreamKind.video ||
            direct.kind == StreamKind.hls ||
            direct.kind == StreamKind.dash) {
          found = FoundStream(
              url: direct.url, kind: direct.kind, referer: referer);
        } else {
          found = await HiddenStreamFinder.find(pageUrl, referer: referer);
        }
      }
      if (found == null) {
        return 'Couldn\'t find a downloadable video for this one.';
      }
      final base = sanitizeFileName(title);
      switch (found.kind) {
        case StreamKind.video:
          final ext = RegExp(r'\.(mp4|webm|mkv|m4v)(\?|#|$)',
                      caseSensitive: false)
                  .firstMatch(found.url)
                  ?.group(1)
                  ?.toLowerCase() ??
              'mp4';
          return enqueue(
            found.url,
            referer: found.referer ?? pageUrl,
            name: '$base.$ext',
          );
        case StreamKind.hls:
          return _enqueueHls(found, pageUrl, base);
        default:
          return 'This video type can\'t be saved to the phone.';
      }
    } finally {
      _resolving.remove(pageUrl);
    }
  }

  /// Saves the quality / file the person picked in the download sheet.
  /// [title] is the file name without extension; the quality is appended so
  /// two qualities of the same match don't clash. Returns null once started,
  /// otherwise a message.
  Future<String?> enqueueOption(
    DownloadOption option, {
    required String title,
    required String pageUrl,
  }) async {
    final base = sanitizeFileName(
      option.kind == StreamKind.hls || option.height > 0
          ? '$title - ${option.label}'
          : title,
    );
    switch (option.kind) {
      case StreamKind.video:
        final ext = RegExp(r'\.(mp4|webm|mkv|m4v)(\?|#|$)',
                    caseSensitive: false)
                .firstMatch(option.url)
                ?.group(1)
                ?.toLowerCase() ??
            'mp4';
        return enqueue(
          option.url,
          referer: option.referer.isEmpty ? pageUrl : option.referer,
          name: '$base.$ext',
        );
      case StreamKind.hls:
        return _enqueueHls(option.toStream(), pageUrl, base);
      default:
        return 'This video type can\'t be saved to the phone.';
    }
  }

  Future<String?> _enqueueHls(
      FoundStream found, String pageUrl, String baseName) async {
    for (final t in _tasks) {
      if (t.url == found.url && t.status != DownloadStatus.completed) {
        if (t.status == DownloadStatus.paused ||
            t.status == DownloadStatus.failed) {
          await resume(t.id);
        }
        return null;
      }
    }
    final task = DownloadTask(
      id: 'hls_${DateTime.now().microsecondsSinceEpoch}',
      url: found.url,
      referer: found.referer ?? pageUrl,
      name: '$baseName.ts',
    );
    _tasks.insert(0, task);
    _changed();
    unawaited(_runHls(task, task.referer, found.userAgent));
    return null;
  }

  Future<String> _getText(
      http.Client c, Uri uri, Map<String, String> headers) async {
    final res =
        await c.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    if (res.statusCode >= 400) throw 'The server replied ${res.statusCode}.';
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  Future<List<int>> _getSegment(
      http.Client c, Uri uri, Map<String, String> headers) async {
    Object? last;
    for (var i = 0; i < 3; i++) {
      try {
        final res = await c
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 30));
        if (res.statusCode < 400) return res.bodyBytes;
        last = 'HTTP ${res.statusCode}';
      } catch (e) {
        last = e;
      }
      await Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)));
    }
    throw 'A video part failed to download ($last).';
  }

  void _failHls(DownloadTask t, String message) {
    t.status = DownloadStatus.failed;
    t.error = message;
    _changed();
  }

  /// Downloads every segment of an HLS playlist and writes them, in order,
  /// into one file. Handles master playlists (best quality is chosen) and
  /// fMP4 streams; encrypted or live streams are reported as not possible.
  Future<void> _runHls(DownloadTask t, String referer, String? ua) async {
    final client = http.Client();
    final headers = <String, String>{
      'User-Agent': (ua != null && ua.isNotEmpty) ? ua : AppConfig.userAgent,
      'Accept': '*/*',
      if (referer.isNotEmpty) 'Referer': referer,
    };
    IOSink? sink;
    try {
      var playlist = Uri.parse(t.url);
      var text = await _getText(client, playlist, headers);

      if (text.contains('#EXT-X-STREAM-INF')) {
        final lines = const LineSplitter().convert(text);
        var best = -1;
        String? bestUri;
        for (var i = 0; i < lines.length; i++) {
          if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
          final bw = int.tryParse(
                  RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i])?.group(1) ??
                      '') ??
              0;
          for (var j = i + 1; j < lines.length; j++) {
            final l = lines[j].trim();
            if (l.isEmpty || l.startsWith('#')) continue;
            if (bw > best) {
              best = bw;
              bestUri = l;
            }
            break;
          }
        }
        if (bestUri == null) throw 'No video found in this stream.';
        playlist = playlist.resolve(bestUri);
        text = await _getText(client, playlist, headers);
      }

      final keyLine = RegExp(r'#EXT-X-KEY:([^\r\n]*)').allMatches(text);
      for (final m in keyLine) {
        if (!(m.group(1) ?? '').contains('METHOD=NONE')) {
          throw 'This stream is protected and can\'t be saved.';
        }
      }
      if (text.contains('#EXT-X-BYTERANGE')) {
        throw 'This stream type can\'t be saved.';
      }
      if (!text.contains('#EXT-X-ENDLIST')) {
        throw 'This is a live stream. Only finished videos can be saved.';
      }

      Uri? init;
      final map = RegExp(r'#EXT-X-MAP:[^\r\n]*URI="([^"]+)"').firstMatch(text);
      if (map != null) init = playlist.resolve(map.group(1)!);

      final segments = <Uri>[
        for (final raw in const LineSplitter().convert(text))
          if (raw.trim().isNotEmpty && !raw.trim().startsWith('#'))
            playlist.resolve(raw.trim()),
      ];
      if (segments.isEmpty) throw 'No video found in this stream.';

      // File name: .ts for MPEG-TS, .mp4 for fMP4 streams; never overwrite.
      final dir = await _saveDir();
      final ext = init != null ? 'mp4' : 'ts';
      var stem = t.name.replaceFirst(RegExp(r'\.[A-Za-z0-9]{2,4}$'), '');
      var file = File('$dir/$stem.$ext');
      var n = 1;
      while (await file.exists()) {
        file = File('$dir/$stem (${n++}).$ext');
      }
      t.name = file.uri.pathSegments.last;
      t.path = file.path;
      _changed();

      final out = file.openWrite();
      sink = out;
      if (init != null) out.add(await _getSegment(client, init, headers));

      const batch = 4;
      for (var i = 0; i < segments.length; i += batch) {
        // Paused: wait. Removed from the list: stop and clean up.
        while (t.status == DownloadStatus.paused && _tasks.contains(t)) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (!_tasks.contains(t)) {
          await out.close();
          sink = null;
          await _deleteQuietly(file.path);
          return;
        }
        final end = i + batch > segments.length ? segments.length : i + batch;
        final parts = await Future.wait([
          for (var k = i; k < end; k++) _getSegment(client, segments[k], headers),
        ]);
        for (final p in parts) {
          out.add(p);
        }
        t.percent = (end * 100 ~/ segments.length).clamp(0, 99).toInt();
        _tick();
      }
      await out.flush();
      await out.close();
      sink = null;
      t.total = await file.length();
      t.percent = 100;
      t.status = DownloadStatus.completed;
      t.error = null;
      _changed();
    } on TimeoutException {
      _failHls(t, 'The server took too long to respond. Tap retry.');
    } catch (e) {
      final msg = e is String ? e : 'Download failed. Check your connection and tap retry.';
      _failHls(t, msg);
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close();
    }
  }

  // ---------------------------------------------------------------- helpers

  Future<String> _saveDir() async {
    Directory? base;
    try {
      base = await getExternalStorageDirectory();
    } catch (_) {}
    base ??= await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/Downloads');
    if (!await d.exists()) await d.create(recursive: true);
    return d.path;
  }

  Future<void> _askNotificationPermission() async {
    try {
      final s = await Permission.notification.status;
      if (!s.isGranted) await Permission.notification.request();
    } catch (_) {}
  }

  /// Asks the server for the first byte only: tells us the real file name and
  /// size, and catches links that return a web page instead of a file.
  Future<_Probe> _probe(String url, String referer, String cookie) async {
    final client = http.Client();
    Future<http.StreamedResponse> send(bool range) {
      final req = http.Request('GET', Uri.parse(url))
        ..followRedirects = true
        ..maxRedirects = 8;
      req.headers['User-Agent'] = AppConfig.userAgent;
      req.headers['Accept'] = '*/*';
      if (referer.isNotEmpty) req.headers['Referer'] = referer;
      if (cookie.isNotEmpty) req.headers['Cookie'] = cookie;
      if (range) req.headers['Range'] = 'bytes=0-0';
      return client.send(req).timeout(const Duration(seconds: 12));
    }

    try {
      var res = await send(true);
      if (res.statusCode >= 400) res = await send(false);
      if (res.statusCode >= 400) {
        return _Probe(error: 'The server replied ${res.statusCode}.');
      }

      final type = (res.headers['content-type'] ?? '').toLowerCase();
      final disp = fileNameFromDisposition(res.headers['content-disposition']);
      if (type.startsWith('text/html') && disp == null) {
        return const _Probe(
            error: 'This link opens a web page, not a file. Use the page\'s '
                'own download button.');
      }

      int? total;
      final range = res.headers['content-range'];
      if (res.statusCode == 206 && range != null) {
        final m = RegExp(r'/(\d+)\s*$').firstMatch(range);
        if (m != null) total = int.tryParse(m.group(1)!);
      } else if (res.statusCode == 200 &&
          res.contentLength != null &&
          res.contentLength! > 0) {
        total = res.contentLength;
      }
      return _Probe(fileName: disp, total: total);
    } on TimeoutException {
      return const _Probe(error: 'The server took too long to respond.');
    } catch (_) {
      return const _Probe(error: 'Couldn\'t reach the server.');
    } finally {
      client.close();
    }
  }
}
