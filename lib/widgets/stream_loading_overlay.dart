import 'package:flutter/material.dart';

/// Branded loading and recovery surface for live streams.
class StreamLoadingOverlay extends StatefulWidget {
  final bool failed;
  final String? message;
  final bool hasAlternative;
  final VoidCallback? onRetry;
  final VoidCallback? onNextChannel;

  const StreamLoadingOverlay({
    super.key,
    this.failed = false,
    this.message,
    this.hasAlternative = false,
    this.onRetry,
    this.onNextChannel,
  });

  @override
  State<StreamLoadingOverlay> createState() => _StreamLoadingOverlayState();
}

class _StreamLoadingOverlayState extends State<StreamLoadingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF030405),
      child: Center(
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (context, _) {
            final t = _pulse.value;
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 104,
                    height: 104,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFB51225).withValues(alpha: .07 + t * .08),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFE11D36).withValues(alpha: .12 + t * .20),
                                blurRadius: 24 + t * 12,
                                spreadRadius: 2 + t * 4,
                              ),
                            ],
                          ),
                        ),
                        if (!widget.failed)
                          SizedBox(
                            width: 88,
                            height: 88,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: const Color(0xFFE52B43).withValues(alpha: .65 + t * .35),
                              strokeCap: StrokeCap.round,
                            ),
                          )
                        else
                          Container(
                            width: 88,
                            height: 88,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: const Color(0xFFE52B43), width: 2),
                            ),
                          ),
                        Container(
                          width: 66,
                          height: 66,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF262A31), Color(0xFF090B0F)],
                            ),
                            border: Border.all(color: Colors.white.withValues(alpha: .12)),
                          ),
                          child: Icon(
                            widget.failed ? Icons.signal_wifi_connected_no_internet_4_rounded : Icons.play_arrow_rounded,
                            size: 36,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 23),
                  const Text(
                    'DEEPROWSS',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      letterSpacing: 4.2,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "LET'S GO DEEP!",
                    style: TextStyle(
                      color: const Color(0xFFFF5267).withValues(alpha: .78 + t * .22),
                      fontSize: 11,
                      letterSpacing: 3,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    widget.failed ? 'THIS CHANNEL IS UNAVAILABLE' : 'LOADING STREAM...',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: .82),
                      fontSize: 11,
                      letterSpacing: 1.8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    widget.failed
                        ? (widget.message ?? 'The stream did not respond. Try again or switch to another channel.')
                        : 'Connecting to your stream. Please wait...',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white60, fontSize: 12, height: 1.5),
                  ),
                  if (!widget.failed) ...[
                    const SizedBox(height: 18),
                    SizedBox(
                      width: 132,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: LinearProgressIndicator(
                          minHeight: 2,
                          backgroundColor: Colors.white.withValues(alpha: .10),
                          valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFE52B43)),
                        ),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 22),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        if (widget.onRetry != null)
                          FilledButton.icon(
                            onPressed: widget.onRetry,
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFFE52B43),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                            ),
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Retry'),
                          ),
                        if (widget.hasAlternative && widget.onNextChannel != null)
                          OutlinedButton.icon(
                            onPressed: widget.onNextChannel,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: BorderSide(color: Colors.white.withValues(alpha: .35)),
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                            ),
                            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                            label: const Text('Try another channel'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'You can switch channels at any time.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white38, fontSize: 10),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
