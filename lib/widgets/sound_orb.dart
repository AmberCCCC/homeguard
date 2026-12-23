// Sound Guardian's "ears": a wireframe sphere that breathes with the
// microphone level and turns red when a danger sound is detected.
// Drawn in Flutter (orthographic 3D, rotating), so it works everywhere.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/ui_prefs.dart';
import '../theme/app_theme.dart';

class SoundOrb extends StatefulWidget {
  /// Microphone level 0..1.
  final double level;
  final bool alarm;
  final bool active;
  final double size;
  const SoundOrb(
      {super.key, required this.level, this.alarm = false, this.active = true, this.size = 200});

  @override
  State<SoundOrb> createState() => _SoundOrbState();
}

class _SoundOrbState extends State<SoundOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _t =
      AnimationController(vsync: this, duration: const Duration(seconds: 60));
  double _lvl = 0;

  @override
  void initState() {
    super.initState();
    _sync();
    UiPrefs.instance.addListener(_sync);
  }

  void _sync() {
    final run =
        widget.active && UiPrefs.motionAllowed && UiPrefs.instance.fx != FxLevel.minimal;
    if (run && !_t.isAnimating) _t.repeat();
    if (!run && _t.isAnimating) _t.stop();
  }

  @override
  void didUpdateWidget(covariant SoundOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    UiPrefs.instance.removeListener(_sync);
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _t,
        builder: (context, _) {
          _lvl += (widget.level - _lvl) * 0.2;
          return CustomPaint(
            painter: _OrbPainter(
              t: _t.value * 60,
              level: widget.active ? _lvl : 0,
              alarm: widget.alarm,
              cinematic: UiPrefs.instance.fx == FxLevel.cinematic,
            ),
          );
        },
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  final double t, level;
  final bool alarm, cinematic;
  _OrbPainter(
      {required this.t, required this.level, required this.alarm, required this.cinematic});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final base = size.width * 0.32 * (1 + level * 0.2);
    final glow = alarm ? AppColors.critical : AppColors.cyan;
    final glowRect = Rect.fromCircle(center: c, radius: base * 1.4);
    canvas.drawCircle(
        c,
        base * 1.4,
        Paint()
          ..shader = RadialGradient(colors: [
            glow.withValues(alpha: 0.18 + level * 0.35),
            glow.withValues(alpha: 0),
          ]).createShader(glowRect));

    final rot = t * 0.25;
    double noise(double x, double y, double z) =>
        math.sin(x * 1.7 + t * 1.3) * math.sin(y * 2.1 + t * 1.1) * math.sin(z * 1.9 + t * 0.9);
    Offset project(double lat, double lon) {
      var x = math.cos(lat) * math.cos(lon), y = math.sin(lat), z = math.cos(lat) * math.sin(lon);
      final d = noise(x * 2.6, y * 2.6, z * 2.6) * (0.08 + level * 0.5) +
          math.sin(y * 9 + t * 5) * level * 0.08;
      final r = 1 + d;
      x *= r;
      y *= r;
      z *= r;
      final rx = x * math.cos(rot) - z * math.sin(rot);
      final rz = x * math.sin(rot) + z * math.cos(rot);
      final ty = y * math.cos(0.35) - rz * math.sin(0.35); // slight tilt
      return c + Offset(rx * base, -ty * base);
    }

    Color col(double k) {
      final cc = Color.lerp(AppColors.cyan, AppColors.gold, k.clamp(0, 1))!;
      return alarm ? Color.lerp(cc, AppColors.critical, 0.75)! : cc;
    }

    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    const rings = 11, segs = 48;
    for (var i = 1; i < rings; i++) {
      final lat = -math.pi / 2 + i * math.pi / rings;
      final path = Path();
      for (var j = 0; j <= segs; j++) {
        final o = project(lat, j / segs * 2 * math.pi);
        j == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      p.color = col(i / rings + level).withValues(alpha: 0.28 + level * 0.5);
      canvas.drawPath(path, p);
    }
    for (var j = 0; j < 14; j++) {
      final lon = j / 14 * 2 * math.pi;
      final path = Path();
      for (var i = 0; i <= segs ~/ 2; i++) {
        final o = project(-math.pi / 2 + i / (segs / 2) * math.pi, lon);
        i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
      }
      p.color = col(level * 1.5).withValues(alpha: 0.18 + level * 0.4);
      canvas.drawPath(path, p);
    }
    canvas.drawCircle(c, base * 0.18 + level * base * 0.2,
        Paint()..color = glow.withValues(alpha: 0.35 + level * 0.6));
    if (cinematic) {
      final dust = Paint()..color = glow.withValues(alpha: 0.5);
      for (var k = 0; k < 40; k++) {
        final a = k * 2.399 + t * 0.05;
        final rr = base * (1.25 + (k % 7) * 0.08);
        final yy = ((k * 37 % 100) / 100 - (t * (0.05 + level * 0.4)) % 1) % 1;
        canvas.drawCircle(c + Offset(math.cos(a) * rr, (yy - 0.5) * base * 2.2), 1.2, dust);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OrbPainter old) => true;
}
