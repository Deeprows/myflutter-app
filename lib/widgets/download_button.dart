import 'package:flutter/material.dart';

import '../config.dart';
import '../screens/downloads_screen.dart';
import '../services/download_manager.dart';
import '../services/download_options.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';

/// Small round download icon for a replay / highlight card. Tapping it looks
/// for the real video behind [url], lists the download options (qualities)
/// in a sheet, starts the one the person picks and tells them where to follow
/// it (the Downloads screen).
class DownloadButton extends StatefulWidget {
  final String url;

  /// File name without extension.
  final String name;
  final double size;
  const DownloadButton({
    super.key,
    required this.url,
    required this.name,
    this.size = 26,
  });

  @override
  State<DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<DownloadButton> {
  bool _busy = false;

  Future<void> _start() async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Getting download options…'),
        duration: Duration(seconds: 40),
      ));

    DownloadOptionsResult result;
    try {
      result = await DownloadOptionsService.fetch(
        widget.url,
        referer: AppConfig.playerOrigin,
      );
    } catch (_) {
      result = const DownloadOptionsResult.failed(
          'Couldn\'t get the download options.');
    }
    messenger?.hideCurrentSnackBar();
    if (mounted) setState(() => _busy = false);
    if (!mounted) return;

    if (result.error != null || result.options.isEmpty) {
      messenger?.showSnackBar(SnackBar(
        content: Text(result.error ?? 'No download options found.'),
        duration: const Duration(seconds: 6),
      ));
      return;
    }

    final picked = await showModalBottomSheet<DownloadOption>(
      context: context,
      backgroundColor: Ui.panel,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ui.radius)),
      ),
      builder: (_) => _OptionsSheet(title: widget.name, options: result.options),
    );
    if (picked == null) return;

    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(const SnackBar(
      content: Text('Starting download…'),
      duration: Duration(seconds: 20),
    ));
    String? error;
    try {
      error = await DownloadManager.instance.enqueueOption(
        picked,
        title: widget.name,
        pageUrl: widget.url,
      );
    } catch (_) {
      error = 'Couldn\'t start the download.';
    }
    messenger?.hideCurrentSnackBar();
    if (error != null) {
      messenger?.showSnackBar(SnackBar(
        content: Text(error),
        duration: const Duration(seconds: 6),
      ));
      return;
    }
    messenger?.showSnackBar(SnackBar(
      content: Text('Downloading ${picked.label}'),
      duration: const Duration(seconds: 5),
      action: SnackBarAction(
        label: 'VIEW',
        textColor: Ui.redSoft,
        onPressed: () => nav.push(
          MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Tooltip(
      message: 'Download',
      child: Material(
        color: Colors.black.withValues(alpha: .45),
        shape: CircleBorder(side: BorderSide(color: Ui.line)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _busy ? null : _start,
          child: SizedBox(
            width: s,
            height: s,
            child: Center(
              child: _busy
                  ? SizedBox(
                      width: s * .5,
                      height: s * .5,
                      child: const CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.download_rounded, size: s * .62, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionsSheet extends StatelessWidget {
  final String title;
  final List<DownloadOption> options;
  const _OptionsSheet({required this.title, required this.options});

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * .7;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                'Download',
                style: TextStyle(
                  color: Ui.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Ui.muted,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                itemCount: options.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (ctx, i) {
                  final o = options[i];
                  final size = o.bytes == null ? '' : '≈ ${fmtBytes(o.bytes!)}';
                  return Material(
                    color: Ui.card,
                    borderRadius: BorderRadius.circular(12),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => Navigator.of(ctx).pop(o),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: Ui.red.withValues(alpha: .16),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(Icons.download_rounded,
                                  size: 20, color: Ui.red),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    o.label,
                                    style: TextStyle(
                                      color: Ui.text,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  if (o.detail.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      o.detail,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Ui.muted,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            if (size.isNotEmpty)
                              Text(
                                size,
                                style: TextStyle(
                                  color: Ui.dim,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
