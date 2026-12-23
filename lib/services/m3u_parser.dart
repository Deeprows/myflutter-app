class M3uEntry {
  final String name;
  final String url;
  final String? group;
  final String? referer;
  final String? userAgent;
  const M3uEntry(this.name, this.url, this.group,
      {this.referer, this.userAgent});
}

/// Parses M3U / M3U Plus entries and common VLC per-stream playback options.
List<M3uEntry> parseM3u(String text) {
  final out = <M3uEntry>[];
  String? name;
  String? group;
  String? referer;
  String? userAgent;

  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;

    if (line.startsWith('#EXTINF')) {
      final comma = line.lastIndexOf(',');
      name = comma >= 0 ? line.substring(comma + 1).trim() : null;
      group = RegExp(r'group-title="([^"]*)"')
          .firstMatch(line)?.group(1);
    } else if (line.startsWith('#EXTVLCOPT:')) {
      final option = line.substring('#EXTVLCOPT:'.length);
      final split = option.indexOf('=');
      if (split > 0) {
        final key = option.substring(0, split).trim().toLowerCase();
        final value = option.substring(split + 1).trim();
        if (key == 'http-referrer' || key == 'http-referer') {
          referer = value;
        } else if (key == 'http-user-agent') {
          userAgent = value;
        }
      }
    } else if (!line.startsWith('#')) {
      out.add(M3uEntry(
        (name == null || name.isEmpty) ? line : name,
        line,
        group,
        referer: referer,
        userAgent: userAgent,
      ));
      name = null;
      group = null;
      referer = null;
      userAgent = null;
    }
  }
  return out;
}
