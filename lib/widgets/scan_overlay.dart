// "AI is looking at this photo": a cyan grid wash, a laser sweeping down
// the image and (optionally) a live log of the analysis stages. Laid over
// a photo while the AI Safety Inspector or the nameplate reader runs.

import 'dart:async';

import 'package:flutter/material.dart';

import '../services/sfx/sfx.dart';
import '../services/ui_prefs.dart';
import '../theme/app_theme.dart';

class ScanOverlay extends StatefulWidget {
  /// Stage messages revealed one by one while the scan runs.
  final List<String> log;
  const ScanOverlay({super.key, this.log = const []});

  @override
  State<ScanOverlay> createState() => _ScanOverlayState();
}

class _ScanOverlayState extends State<ScanOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _laser =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  Timer? _timer;
  int _shown = 0;

  @override
  void initState() {
    super.initState();
    if (UiPrefs.motionAllowed) _laser.repeat();
    if (widget.log.isNotEmpty) {
      _shown = 1;
      _timer = Timer.periodic(const Duration(milliseconds: 900), (t) {
        if (_shown >= widget.log.length) {
          t.cancel();
          return;
        }
        Sfx.type();
        setState(() => _shown++);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _laser.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _GridPainter()),
            AnimatedBuilder(
              animation: _laser,
              builder: (context, _) => LayoutBuilder(builder: (context, c) {
                final y = -90 + (c.maxHeight + 90) * Curves.easeInOut.transform(_laser.value);
                return Stack(children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: y,
                    height: 90,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            AppColors.cyan.withValues(alpha: 0.22),
                            AppColors.cyanLight.withValues(alpha: 0.95),
                            Colors.transparent,
                          ],
                          stops: const [0, 0.8, 0.97, 1],
                        ),
                      ),
                    ),
                  ),
                ]);
              }),
            ),
            if (widget.log.isNotEmpty)
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final l in widget.log.take(_shown))
                      Text('› $l',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppFonts.label(size: 10.5, color: AppColors.cyanLight).copyWith(
                            letterSpacing: 0.4,
                            shadows: [
                              Shadow(color: AppColors.cyan.withValues(alpha: 0.8), blurRadius: 8),
                            ],
                          )),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFF0B1A22).withValues(alpha: 0.35));
    final p = Paint()
      ..color = AppColors.cyan.withValues(alpha: 0.12)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 24) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    for (var y = 0.0; y < size.height; y += 24) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    }
    // corner brackets
    final b = Paint()
      ..color = AppColors.cyanLight
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    const l = 18.0, m = 10.0;
    for (final (dx, dy) in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)]) {
      final c = Offset(dx == 0 ? m : size.width - m, dy == 0 ? m : size.height - m);
      final sx = dx == 0 ? 1.0 : -1.0, sy = dy == 0 ? 1.0 : -1.0;
      canvas.drawPath(
          Path()
            ..moveTo(c.dx, c.dy + sy * l)
            ..lineTo(c.dx, c.dy)
            ..lineTo(c.dx + sx * l, c.dy),
          b);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
