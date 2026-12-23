import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Household Safety Score ring: 72 ticks that light up to the score in the
/// risk colour, with the number in the display face. Animates on change.
class SafetyScoreGauge extends StatelessWidget {
  final int score;
  final double size;

  const SafetyScoreGauge({super.key, required this.score, this.size = 110});

  @override
  Widget build(BuildContext context) {
    final clamped = score.clamp(0, 100);
    final color = AppColors.forScore(clamped);
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: clamped.toDouble()),
        duration: const Duration(milliseconds: 1100),
        curve: Curves.easeOutCubic,
        builder: (context, v, _) => CustomPaint(
          painter: _TickRingPainter(value: v, color: color),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${v.round()}',
                  style: AppFonts.displayStyle(size * 0.3,
                      weight: FontWeight.w700),
                ),
                if (size >= 110)
                  Text(
                    'SAFETY SCORE',
                    style: AppFonts.label(size: math.max(7, size * 0.062)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TickRingPainter extends CustomPainter {
  final double value;
  final Color color;
  _TickRingPainter({required this.value, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    const n = 72;
    final lit = (value / 100 * n).round();
    final tickLen = math.max(4.0, r * 0.13);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.6, r * 0.035);
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i / n * 2 * math.pi;
      final dir = Offset(math.cos(a), math.sin(a));
      final on = i < lit;
      paint.color = on ? color : Colors.white.withValues(alpha: 0.09);
      canvas.drawLine(c + dir * (r - 2), c + dir * (r - 2 - tickLen), paint);
    }
    // thin inner hairline
    canvas.drawCircle(
        c,
        r - tickLen - 7,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: 0.07));
  }

  @override
  bool shouldRepaint(covariant _TickRingPainter old) =>
      old.value != value || old.color != color;
}
