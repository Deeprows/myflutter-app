import 'package:flutter/material.dart';

/// Branded loading and recovery surface for live streams.
class StreamLoadingOverlay extends StatefulWidget {
  final bool failed;
  final String? message;

  const StreamLoadingOverlay({
    super.key,
    this.failed = false,
    this.message,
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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxHeight < 300;
          final iconSize = compact ? 54.0 : 66.0;
          return Center(
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) {
                final t = _pulse.value;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: iconSize,
                        height: iconSize,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              width: iconSize - 4,
                              height: iconSize - 4,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFFB51225).withValues(alpha: .08 + t * .06),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFE11D36).withValues(alpha: .10 + t * .15),
                                    blurRadius: 16 + t * 8,
                                    spreadRadius: 1 + t * 2,
                                  ),
                                ],
                              ),
                            ),
                            if (!widget.failed)
                              SizedBox(
                                width: iconSize - 5,
                                height: iconSize - 5,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: const Color(0xFFE52B43).withValues(alpha: .7 + t * .3),
                                  strokeCap: StrokeCap.round,
                                ),
                              )
                            else
                              Container(
                                width: iconSize - 2,
                                height: iconSize - 2,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: const Color(0xFFE52B43), width: 1.6),
                                ),
                              ),
                            Container(
                              width: iconSize * .68,
                              height: iconSize * .68,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF171A20),
                                border: Border.all(color: Colors.white.withValues(alpha: .10)),
                              ),
                              child: Icon(
                                widget.failed ? Icons.signal_wifi_connected_no_internet_4_rounded : Icons.downloading_rounded,
                                size: compact ? 23 : 27,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: compact ? 9 : 12),
                      const Text(
                        'DEEPROWSS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          letterSpacing: 2.4,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "LET'S GO DEEP!",
                        style: TextStyle(
                          color: const Color(0xFFFF5267).withValues(alpha: .8 + t * .2),
                          fontSize: 8,
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(height: compact ? 8 : 11),
                      Text(
                        widget.failed ? 'THIS CHANNEL IS UNAVAILABLE' : 'LOADING STREAM...',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: .84),
                          fontSize: 9,
                          letterSpacing: 1.25,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (!widget.failed) ...[
                        const SizedBox(height: 9),
                        SizedBox(
                          width: 94,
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
                        const SizedBox(height: 6),
                        Text(
                          widget.message ?? 'Select another channel or use the alternative button.',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 10, height: 1.25),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
