import 'package:flutter/material.dart';

/// Branded black loading surface shown while a live stream is preparing.
class StreamLoadingOverlay extends StatefulWidget {
  const StreamLoadingOverlay({super.key});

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
            return Column(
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
                      SizedBox(
                        width: 88,
                        height: 88,
                        child: CircularProgressIndicator(
                          value: null,
                          strokeWidth: 2.4,
                          color: const Color(0xFFE52B43).withValues(alpha: .65 + t * .35),
                          strokeCap: StrokeCap.round,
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
                        child: const Icon(Icons.play_arrow_rounded,
                            size: 39, color: Colors.white),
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
                    letterSpacing: 3.0,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 25),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 11,
                      height: 11,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(0xFFE52B43),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'LOADING STREAM...',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: .68),
                        fontSize: 10,
                        letterSpacing: 2.1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 17),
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
              ],
            );
          },
        ),
      ),
    );
  }
}
