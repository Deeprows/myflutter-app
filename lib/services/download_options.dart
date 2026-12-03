import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart';
import '../screens/decoder/stream_finder_page.dart'
    show FoundStream, HiddenStreamFinder, StreamFinderPage;
import 'stream_resolver.dart';

/// One way a replay / highlight can be saved (a quality, or the original file).
class DownloadOption {
  /// Short title shown in the picker: "1080p", "720p", "Original quality".
  final String label;

  /// Second line: "HD · MPEG-TS stream", "MP4 file"...
  final String detail;

  /// Address of the file (mp4...) or of the HLS playlist for this quality.
  final String url;
  final StreamKind kind;
  final String referer;
  final String? userAgent;

  /// Estimated (HLS) or real (file) size in bytes; null when unknown.
  final int? bytes;

  /// Vertical resolution, 0 when unknown.
  final int height;

  const DownloadOption({
    required this.label,
    required this.detail,
    required this.url,
    required this.kind,
    required this.referer,
    this.userAgent,
    this.bytes,
    this.height = 0,
  });

  FoundStream toStream() => FoundStream(
        url: url,
        kind: kind,
        referer: referer,
        userAgent: userAgent,
      );
}

class DownloadOptionsResult {
  final List<DownloadOption> options;
  final String? error;
  const DownloadOptionsResult(this.options, [this.error]);
  const DownloadOptionsResult.failed(String message) : this(const [], message);
}

/// Finds the real video behind a replay page and lists what can be downloaded:
/// every quality of an HLS stream, or the plain video file.
class DownloadOptionsService {
  static const _timeout = Duration(seconds: 20);

  static Map<String, String> _headers(String referer, String? ua) => {
        'User-Agent': (ua != null && ua.isNotEmpty) ? ua : AppConfig.userAgent,
        'Accept': '*/*',
        if (referer.isNotEmpty) 'Referer': referer,
      };

  static Future<DownloadOptionsResult> fetch(
    String pageUrl, {
    String referer = '',
  }) async {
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
        return const DownloadOptionsResult.failed(
            'Couldn\'t find a downloadable video for this one.');
      }
      final ref = (found.referer ?? '').isNotEmpty ? found.referer! : pageUrl;
      switch (found.kind) {
        case StreamKind.video:
          return await _fileOptions(found, ref);
        case StreamKind.hls:
          return await _hlsOptions(found, ref);
        default:
          return const DownloadOptionsResult.failed(
              'This video type can\'t be saved to the phone.');
      }
    } on TimeoutException {
      return const DownloadOptionsResult.failed(
          'The server took too long to respond.');
    } catch (e) {
      return DownloadOptionsResult.failed(
          e is String ? e : 'Couldn\'t get the download options.');
    }
  }

  // ------------------------------------------------------------ plain file

  static Future<DownloadOptionsResult> _fileOptions(
      FoundStream f, String referer) async {
    final ext = RegExp(r'\.(mp4|webm|mkv|m4v)(\?|#|$)', caseSensitive: false)
            .firstMatch(f.url)
            ?.group(1)
            ?.toUpperCase() ??
        'MP4';
    int? total;
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(f.url))
        ..headers.addAll(_headers(referer, f.userAgent))
        ..headers['Range'] = 'bytes=0-0';
      final res = await client.send(req).timeout(_timeout);
      final range = res.headers['content-range'];
      if (res.statusCode == 206 && range != null) {
        final m = RegExp(r'/(\d+)\s*$').firstMatch(range);
        if (m != null) total = int.tryParse(m.group(1)!);
      } else if (res.statusCode == 200 &&
          res.contentLength != null &&
          res.contentLength! > 0) {
        total = res.contentLength;
      }
      if (res.statusCode >= 400) {
        return DownloadOptionsResult.failed(
            'The server replied ${res.statusCode}.');
      }
      await res.stream.drain<void>();
    } catch (_) {
      // Size is a nice-to-have; the download itself is checked again later.
    } finally {
      client.close();
    }
    return DownloadOptionsResult([
      DownloadOption(
        label: 'Original quality',
        detail: '$ext video file',
        url: f.url,
        kind: StreamKind.video,
        referer: referer,
        userAgent: f.userAgent,
        bytes: total,
      ),
    ]);
  }

  // ------------------------------------------------------------------- HLS

  static Future<String> _text(
      http.Client c, Uri uri, Map<String, String> h) async {
    final res = await c.get(uri, headers: h).timeout(_timeout);
    if (res.statusCode >= 400) throw 'The server replied ${res.statusCode}.';
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  static double _duration(String playlist) {
    var sum = 0.0;
    for (final m in RegExp(r'#EXTINF:([\d.]+)').allMatches(playlist)) {
      sum += double.tryParse(m.group(1)!) ?? 0;
    }
    return sum;
  }

  /// Throws a readable message when the playlist can't be saved.
  static void _checkSavable(String media) {
    for (final m in RegExp(r'#EXT-X-KEY:([^\r\n]*)').allMatches(media)) {
      if (!(m.group(1) ?? '').contains('METHOD=NONE')) {
        throw 'This stream is protected and can\'t be saved.';
      }
    }
    if (media.contains('#EXT-X-BYTERANGE')) {
      throw 'This stream type can\'t be saved.';
    }
    if (!media.contains('#EXT-X-ENDLIST')) {
      throw 'This is a live stream. Only finished videos can be saved.';
    }
  }

  static String _fmtDuration(double sec) {
    final s = sec.round();
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    if (h > 0) return '${h}h ${m.toString().padLeft(2, '0')}m';
    return '${m < 1 ? 1 : m}m';
  }

  static Future<DownloadOptionsResult> _hlsOptions(
      FoundStream f, String referer) async {
    final client = http.Client();
    final headers = _headers(referer, f.userAgent);
    try {
      final master = Uri.parse(f.url);
      final text = await _text(client, master, headers);

      // Already a single-quality playlist.
      if (!text.contains('#EXT-X-STREAM-INF')) {
        _checkSavable(text);
        final d = _duration(text);
        return DownloadOptionsResult([
          DownloadOption(
            label: 'Original quality',
            detail: [
              if (d > 0) _fmtDuration(d),
              'Video stream',
            ].join(' · '),
            url: f.url,
            kind: StreamKind.hls,
            referer: referer,
            userAgent: f.userAgent,
          ),
        ]);
      }

      // Master playlist: one entry per quality.
      final lines = const LineSplitter().convert(text);
      final byHeight = <int, _Variant>{};
      final noHeight = <_Variant>[];
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (!l.startsWith('#EXT-X-STREAM-INF')) continue;
        String? uri;
        for (var j = i + 1; j < lines.length; j++) {
          final t = lines[j].trim();
          if (t.isEmpty || t.startsWith('#')) continue;
          uri = t;
          break;
        }
        if (uri == null) continue;
        final bw = int.tryParse(
                RegExp(r'(?:^|[:,])BANDWIDTH=(\d+)').firstMatch(l)?.group(1) ??
                    '') ??
            0;
        final avg = int.tryParse(
                RegExp(r'AVERAGE-BANDWIDTH=(\d+)').firstMatch(l)?.group(1) ??
                    '') ??
            0;
        final h = int.tryParse(
                RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(l)?.group(1) ??
                    '') ??
            0;
        final v = _Variant(master.resolve(uri).toString(), bw, avg, h);
        if (h > 0) {
          final old = byHeight[h];
          if (old == null || v.bandwidth > old.bandwidth) byHeight[h] = v;
        } else {
          noHeight.add(v);
        }
      }
      final variants = <_Variant>[
        ...(byHeight.values.toList()..sort((a, b) => b.height - a.height)),
        ...(noHeight..sort((a, b) => b.bandwidth - a.bandwidth)),
      ];
      if (variants.isEmpty) throw 'No video found in this stream.';

      // One look at the best quality's playlist gives the length and tells us
      // early whether it is protected / live.
      final probe = await _text(client, Uri.parse(variants.first.url), headers);
      _checkSavable(probe);
      final seconds = _duration(probe);

      final out = <DownloadOption>[];
      for (var i = 0; i < variants.length; i++) {
        final v = variants[i];
        final rate = v.average > 0 ? v.average : v.bandwidth;
        final bytes =
            (seconds > 0 && rate > 0) ? (rate / 8 * seconds).round() : null;
        final label = v.height > 0
            ? '${v.height}p'
            : (v.bandwidth > 0
                ? '${(v.bandwidth / 1000).round()} kbps'
                : 'Quality ${i + 1}');
        final tags = <String>[
          if (v.height >= 2160)
            '4K'
          else if (v.height >= 1080)
            'Full HD'
          else if (v.height >= 720)
            'HD'
          else if (v.height > 0)
            'Data saver',
          if (i == 0) 'Best quality',
        ];
        out.add(DownloadOption(
          label: label,
          detail: [
            ...tags,
            if (seconds > 0) _fmtDuration(seconds),
          ].join(' · '),
          url: v.url,
          kind: StreamKind.hls,
          referer: referer,
          userAgent: f.userAgent,
          bytes: bytes,
          height: v.height,
        ));
      }
      return DownloadOptionsResult(out);
    } finally {
      client.close();
    }
  }
}

class _Variant {
  final String url;
  final int bandwidth;
  final int average;
  final int height;
  const _Variant(this.url, this.bandwidth, this.average, this.height);
}
