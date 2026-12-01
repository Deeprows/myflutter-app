import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'app_theme.dart';

/// Video players ask for the theme decoration (stripes, picture, watermark)
/// to be hidden while they are open, so nothing sits over a stream, a
/// highlight or a movie. Each player calls [hold] when it opens and
/// [release] when it closes.
class ThemeDecor {
  ThemeDecor._();
  static final ValueNotifier<int> _holds = ValueNotifier<int>(0);

  static void hold() => _later(() => _holds.value++);
  static void release() => _later(() {
        if (_holds.value > 0) _holds.value--;
      });

  // Changed after the current frame so it is safe to call from
  // initState / dispose.
  static void _later(VoidCallback change) {
    final b = SchedulerBinding.instance;
    b.addPostFrameCallback((_) => change());
    b.scheduleFrame();
  }
}

/// Extra decoration for the football-icon themes, drawn over the whole app
/// and never taking taps:
///  * faint jersey stripes (black & white for CR7, sky blue for Messi),
///  * a faint picture in the bottom-right corner (assets/themes/cr7.png or
///    messi.png),
///  * a big faint diagonal name ("MESSI 10", "CR7").
/// Draws nothing for the other themes.
class ThemeWatermark extends StatelessWidget {
  const ThemeWatermark({
    super.key,
    this.palette,
    this.strength = 1,
    this.ignoreHolds = false,
  });

  /// Palette to draw (null = the app's current theme).
  final Palette? palette;

  /// Multiplies the opacities above (the lock screen shows it stronger).
  final double strength;

  /// Draw even while a video player asks for the decoration to be hidden.
  final bool ignoreHolds;

  /// How strong each decoration is (0 = invisible). Kept very low because it is
  /// drawn over the whole app and must never hide text, cards or buttons.
  /// Raise a number a little if you want that part to show more.
  static const pictureOpacity = .04; // the player picture
  static const nameOpacity = .025; // the big diagonal name
  static const stripesOpacity = .02; // the jersey stripes

  @override
  Widget build(BuildContext context) {
    if (ignoreHolds) return _decor();
    return ValueListenableBuilder<int>(
      valueListenable: ThemeDecor._holds,
      builder: (_, holds, __) =>
          holds > 0 ? const SizedBox.shrink() : _decor(),
    );
  }

  Widget _decor() {
    final p = palette ?? Ui.palette;
    final text = p.watermark;
    final asset = p.backdropAsset;
    final hasText = text != null && text.isNotEmpty;
    if (!hasText && !p.stripes && asset == null && !p.christmas) return const SizedBox.shrink();

    return Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (p.christmas)
                CustomPaint(painter: _ChristmasPainter(p.accent, p.accentSoft, p.green)),
              if (p.stripes)
                CustomPaint(
                  painter: _StripesPainter(
                    p.stripeColor,
                    (stripesOpacity * strength).clamp(0.0, 1.0),
                  ),
                ),
              if (asset != null)
                Align(
                  alignment: Alignment.bottomRight,
                  child: FractionallySizedBox(
                    heightFactor: .52,
                    child: Opacity(
                      opacity: (pictureOpacity * strength).clamp(0.0, 1.0),
                      child: Image.asset(
                        asset,
                        fit: BoxFit.contain,
                        alignment: Alignment.bottomRight,
                        // File missing: just show nothing.
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              if (hasText)
                Center(
                  child: Transform.rotate(
                    angle: -0.42,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          text,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 84,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 6,
                            decoration: TextDecoration.none,
                            color: p.accent.withValues(
                                alpha: (nameOpacity * strength).clamp(0.0, 1.0)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Vertical bands, like the stripes of a football jersey.
class _StripesPainter extends CustomPainter {
  const _StripesPainter(this.color, this.opacity);
  final Color color;
  final double opacity;

  static const _band = 26.0;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color.withValues(alpha: opacity);
    for (var x = 0.0; x < size.width; x += _band * 2) {
      canvas.drawRect(Rect.fromLTWH(x, 0, _band, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StripesPainter old) =>
      old.color != color || old.opacity != opacity;
}


/// Subtle festive details drawn across every screen when Christmas theme is on.
class _ChristmasPainter extends CustomPainter {
  const _ChristmasPainter(this.red, this.gold, this.green);
  final Color red;
  final Color gold;
  final Color green;

  @override
  void paint(Canvas canvas, Size size) {
    final lights = [red, gold, green, const Color(0xFFECF5FF)];
    final wire = Paint()
      ..color = gold.withValues(alpha: .13)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final path = Path()..moveTo(0, 18);
    for (var x = 0.0; x <= size.width; x += 24) {
      path.lineTo(x, 18 + ((x / 24).floor().isEven ? 0 : 8));
    }
    canvas.drawPath(path, wire);
    for (var x = 14.0, i = 0; x < size.width; x += 34, i++) {
      final paint = Paint()..color = lights[i % lights.length].withValues(alpha: .48);
      canvas.drawCircle(Offset(x, 20 + (i.isEven ? 0 : 8)), 3.1, paint);
      canvas.drawCircle(
        Offset(x, 20 + (i.isEven ? 0 : 8)),
        6,
        Paint()..color = lights[i % lights.length].withValues(alpha: .07),
      );
    }
    // A large, soft Christmas tree sits behind page content as a seasonal watermark.
    final cx = size.width * .79;
    final baseY = size.height * .88;
    final treeWidth = size.width * .34;
    final treeHeight = size.height * .43;
    final treePaint = Paint()
      ..color = green.withValues(alpha: .105)
      ..style = PaintingStyle.fill;
    final treePath = Path()
      ..moveTo(cx, baseY - treeHeight)
      ..lineTo(cx - treeWidth * .50, baseY - treeHeight * .30)
      ..lineTo(cx - treeWidth * .27, baseY - treeHeight * .34)
      ..lineTo(cx - treeWidth * .62, baseY - treeHeight * .04)
      ..lineTo(cx + treeWidth * .62, baseY - treeHeight * .04)
      ..lineTo(cx + treeWidth * .27, baseY - treeHeight * .34)
      ..lineTo(cx + treeWidth * .50, baseY - treeHeight * .30)
      ..close();
    canvas.drawPath(treePath, treePaint);
    canvas.drawRect(
      Rect.fromCenter(center: Offset(cx, baseY + treeHeight * .025),
          width: treeWidth * .13, height: treeHeight * .16),
      Paint()..color = gold.withValues(alpha: .12),
    );
    final star = Path()
      ..moveTo(cx, baseY - treeHeight - 13)
      ..lineTo(cx + 4, baseY - treeHeight - 4)
      ..lineTo(cx + 13, baseY - treeHeight)
      ..lineTo(cx + 4, baseY - treeHeight + 4)
      ..lineTo(cx, baseY - treeHeight + 13)
      ..lineTo(cx - 4, baseY - treeHeight + 4)
      ..lineTo(cx - 13, baseY - treeHeight)
      ..lineTo(cx - 4, baseY - treeHeight - 4)
      ..close();
    canvas.drawPath(star, Paint()..color = gold.withValues(alpha: .30));
    for (var row = 0; row < 4; row++) {
      for (var col = -1; col <= 1; col++) {
        final x = cx + col * treeWidth * (.13 + row * .055);
        final y = baseY - treeHeight * (.72 - row * .19) + (col.abs() * 5);
        canvas.drawCircle(Offset(x, y), 3.4,
            Paint()..color = lights[(row + col.abs()) % lights.length].withValues(alpha: .28));
      }
    }
    final flakes = <Offset>[
      Offset(size.width * .12, size.height * .18),
      Offset(size.width * .82, size.height * .14),
      Offset(size.width * .91, size.height * .38),
      Offset(size.width * .20, size.height * .57),
      Offset(size.width * .72, size.height * .73),
      Offset(size.width * .08, size.height * .86),
      Offset(size.width * .56, size.height * .93),
    ];
    for (var i = 0; i < flakes.length; i++) {
      final center = flakes[i];
      final paint = Paint()
        ..color = (i.isEven ? gold : const Color(0xFFEAF7F0)).withValues(alpha: .20)
        ..strokeWidth = 1.1
        ..strokeCap = StrokeCap.round;
      for (var arm = 0; arm < 3; arm++) {
        final angle = arm * 1.0472;
        final dx = 4.5 * (arm == 0 ? 1 : .5);
        canvas.drawLine(
          Offset(center.dx - dx, center.dy - 4),
          Offset(center.dx + dx, center.dy + 4),
          paint,
        );
      }
      canvas.drawCircle(center, 1.2, paint..style = PaintingStyle.fill);
    }
  }

  @override
  bool shouldRepaint(covariant _ChristmasPainter old) =>
      old.red != red || old.gold != gold || old.green != green;
}
