import 'package:flutter/material.dart';

import '../config.dart';
import '../screens/downloads_screen.dart';
import '../services/download_manager.dart';
import '../theme/app_theme.dart';

/// Small round download icon for a replay / highlight card. Tapping it looks
/// for the real video behind [url], starts the download and tells the person
/// where to follow it (the Downloads screen).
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
        content: Text('Preparing download…'),
        duration: Duration(seconds: 30),
      ));
    String? error;
    try {
      error = await DownloadManager.instance.enqueueFromPage(
        widget.url,
        title: widget.name,
        referer: AppConfig.playerOrigin,
      );
    } catch (_) {
      error = 'Couldn\'t start the download.';
    }
    if (mounted) setState(() => _busy = false);
    messenger?.hideCurrentSnackBar();
    if (error != null) {
      messenger?.showSnackBar(SnackBar(
        content: Text(error),
        duration: const Duration(seconds: 6),
      ));
      return;
    }
    messenger?.showSnackBar(SnackBar(
      content: const Text('Download started'),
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
