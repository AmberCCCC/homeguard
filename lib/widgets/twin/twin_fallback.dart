// Flutter-drawn digital twin, used where Three.js can't run (Windows/Linux
// desktop builds and widget tests). Same scene JSON as the WebGL twin: an
// orthographic 3D view of the rooms (tinted by safety score), holographic
// walls and hazard beacons. Drag to rotate, hover/tap a room.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

class _TRoom {
  final String id, name;
  final double x, z, w, d;
  final int? score;
  final int hazards;
  _TRoom(
    this.id,
    this.name,
    this.x,
    this.z,
    this.w,
    this.d,
    this.score,
    this.hazards,
  );
}

class TwinFallback extends StatefulWidget {
  final String sceneJson;
  final ValueChanged<String> onRoomTap;
  const TwinFallback({
    super.key,
    required this.sceneJson,
    required this.onRoomTap,
  });

  @override
  State<TwinFallback> createState() => _TwinFallbackState();
}

class _TwinFallbackState extends State<TwinFallback> {
  List<_TRoom> _rooms = const [];
  List<({double x, double z, Color color})> _hazards = const [];
  double _yaw = 0.7;
  bool _intro = false;
  String? _hover;
  Offset? _hoverAt;
  _Projector? _proj;

  @override
  void initState() {
    super.initState();
    _parse();
  }

  @override
  void didUpdateWidget(covariant TwinFallback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sceneJson != widget.sceneJson) _parse();
  }

  static double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

  /// Shown when no scene is given (e.g. the login screen).
  static const _demo =
      '{"rooms":['
      '{"id":"d1","name":"Living Room","x":0,"z":0,"w":5,"d":4,"score":88},'
      '{"id":"d2","name":"Kitchen","x":5,"z":0,"w":3.4,"d":4,"score":66},'
      '{"id":"d3","name":"Bedroom","x":0,"z":4,"w":4,"d":3.4,"score":92},'
      '{"id":"d4","name":"Bathroom","x":4,"z":4,"w":4.4,"d":3.4}],'
      '"hazards":[{"x":6.6,"z":1.2,"color":"#e08a5a"}]}';

  bool get _isDemo => widget.sceneJson.trim().isEmpty;

  void _parse() {
    try {
      final s =
          jsonDecode(_isDemo ? _demo : widget.sceneJson)
              as Map<String, dynamic>;
      _intro = s['intro'] == true;
      _rooms = [
        for (final r in (s['rooms'] as List? ?? const []))
          _TRoom(
            '${r['id']}',
            '${r['name']}',
            _n(r['x']),
            _n(r['z']),
            _n(r['w']),
            _n(r['d']),
            (r['score'] as num?)?.toInt(),
            (r['hazards'] as num?)?.toInt() ?? 0,
          ),
      ];
      _hazards = [
        for (final h in (s['hazards'] as List? ?? const []))
          (x: _n(h['x']), z: _n(h['z']), color: _hex('${h['color']}')),
      ];
    } catch (_) {
      _rooms = const [];
      _hazards = const [];
    }
  }

  static Color _hex(String h) {
    final v = int.tryParse(h.replaceFirst('#', ''), radix: 16);
    return v == null ? AppColors.critical : Color(0xFF000000 | v);
  }

  String? _pick(Offset p) {
    final proj = _proj;
    if (proj == null) return null;
    for (final r in _rooms.reversed) {
      if (proj.floor(r).contains(p)) return r.id;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (_rooms.isEmpty) {
      return Center(
        child: Text(
          'Add a floor plan to see your home in 3D',
          style: AppFonts.label(size: 10),
        ),
      );
    }
    _TRoom? hovered;
    for (final r in _rooms) {
      if (r.id == _hover) hovered = r;
    }
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        _proj = _Projector(_rooms, size, _yaw);
        return MouseRegion(
          cursor: _hover != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.grab,
          onHover: (e) {
            final id = _pick(e.localPosition);
            if (id != _hover || id != null) {
              setState(() {
                _hover = id;
                _hoverAt = e.localPosition;
              });
            }
          },
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            onHorizontalDragUpdate: (d) =>
                setState(() => _yaw -= d.delta.dx * 0.01),
            onTapUp: (d) {
              final id = _pick(d.localPosition);
              if (id != null && !_isDemo) widget.onRoomTap(id);
            },
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _TwinPainter(
                      proj: _proj!,
                      rooms: _rooms,
                      hazards: _hazards,
                      hover: _hover,
                    ),
                  ),
                ),
                if (hovered != null && _hoverAt != null)
                  Positioned(
                    left: (_hoverAt!.dx - 80).clamp(
                      4,
                      math.max(4, size.width - 164),
                    ),
                    top: (_hoverAt!.dy - 70).clamp(
                      4,
                      math.max(4, size.height - 60),
                    ),
                    child: IgnorePointer(child: _Tip(room: hovered)),
                  ),
                if (!_intro)
                  Positioned(
                    left: 12,
                    bottom: 10,
                    child: IgnorePointer(
                      child: Text(
                        'DRAG TO ROTATE · TAP A ROOM',
                        style: AppFonts.label(size: 9, color: AppColors.muted2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Tip extends StatelessWidget {
  final _TRoom room;
  const _Tip({required this.room});

  @override
  Widget build(BuildContext context) {
    final c = room.score == null
        ? AppColors.cyan
        : AppColors.forScore(room.score!);
    return Container(
      width: 160,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.cardHi,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            room.name.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppFonts.displayStyle(12, color: c),
          ),
          Text(
            room.score == null
                ? 'Not inspected yet'
                : 'Score ${room.score} · ${AppColors.riskLabelFor(room.score!)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: AppColors.ink2),
          ),
        ],
      ),
    );
  }
}

/// Orthographic projection: yaw around the plan centre, fixed elevation.
class _Projector {
  late final double cx, cz, scale;
  final double yaw;
  final Size size;
  static const _el = 0.62; // camera elevation (radians)
  static const _wallH = 1.0; // drawn wall height in metres (cut-away)

  _Projector(List<_TRoom> rooms, this.size, this.yaw) {
    var x0 = double.infinity, z0 = double.infinity;
    var x1 = -double.infinity, z1 = -double.infinity;
    for (final r in rooms) {
      x0 = math.min(x0, r.x);
      z0 = math.min(z0, r.z);
      x1 = math.max(x1, r.x + r.w);
      z1 = math.max(z1, r.z + r.d);
    }
    cx = (x0 + x1) / 2;
    cz = (z0 + z1) / 2;
    final span = math.max(
      1.0,
      math.sqrt(math.pow(x1 - x0, 2) + math.pow(z1 - z0, 2)),
    );
    scale =
        math.min(
          size.width / span,
          size.height / (span * math.sin(_el) + _wallH * 2),
        ) *
        0.86;
  }

  Offset p(double x, double y, double z) {
    final dx = x - cx, dz = z - cz;
    final rx = dx * math.cos(yaw) - dz * math.sin(yaw);
    final rz = dx * math.sin(yaw) + dz * math.cos(yaw);
    return Offset(
      size.width / 2 + rx * scale,
      size.height / 2 +
          (rz * math.sin(_el) - y * math.cos(_el)) * scale +
          _wallH * scale * 0.3,
    );
  }

  Path floor(_TRoom r, [double y = 0]) => Path()
    ..addPolygon([
      p(r.x, y, r.z),
      p(r.x + r.w, y, r.z),
      p(r.x + r.w, y, r.z + r.d),
      p(r.x, y, r.z + r.d),
    ], true);
}

class _TwinPainter extends CustomPainter {
  final _Projector proj;
  final List<_TRoom> rooms;
  final List<({double x, double z, Color color})> hazards;
  final String? hover;
  _TwinPainter({
    required this.proj,
    required this.rooms,
    required this.hazards,
    this.hover,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // polar grid
    final c = proj.p(proj.cx, 0, proj.cz);
    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.05);
    for (var i = 1; i <= 5; i++) {
      final rr = proj.scale * i * 1.6;
      canvas.drawOval(
        Rect.fromCenter(
          center: c,
          width: rr * 2,
          height: rr * 2 * math.sin(_Projector._el),
        ),
        gridPaint,
      );
    }
    // shield dome outline
    final domeR = proj.scale * 6.5;
    final dome = Rect.fromCenter(
      center: c,
      width: domeR * 2,
      height: domeR * 2,
    );
    canvas.drawArc(
      dome,
      math.pi,
      math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.gold.withValues(alpha: 0.05),
            AppColors.gold.withValues(alpha: 0.4),
          ],
        ).createShader(dome),
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: c,
        width: domeR * 2,
        height: domeR * 2 * math.sin(_Projector._el),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = AppColors.gold.withValues(alpha: 0.45),
    );

    // rooms: back to front
    final sorted = [...rooms]
      ..sort(
        (a, b) => proj
            .p(a.x + a.w / 2, 0, a.z + a.d / 2)
            .dy
            .compareTo(proj.p(b.x + b.w / 2, 0, b.z + b.d / 2).dy),
      );
    for (final r in sorted) {
      final col = r.score == null
          ? AppColors.cyan
          : AppColors.forScore(r.score!);
      final hl = r.id == hover;
      canvas.drawPath(
        proj.floor(r),
        Paint()..color = col.withValues(alpha: hl ? 0.28 : 0.11),
      );
      canvas.drawPath(
        proj.floor(r),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = hl ? 1.8 : 1.1
          ..color = col.withValues(alpha: hl ? 0.95 : 0.6),
      );
      // holographic walls
      final wall = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = AppColors.cyan.withValues(alpha: 0.45);
      final top = proj.floor(r, _Projector._wallH);
      canvas.drawPath(top, wall);
      for (final (x, z) in [
        (r.x, r.z),
        (r.x + r.w, r.z),
        (r.x + r.w, r.z + r.d),
        (r.x, r.z + r.d),
      ]) {
        canvas.drawLine(proj.p(x, 0, z), proj.p(x, _Projector._wallH, z), wall);
      }
      canvas.drawPath(
        top,
        Paint()..color = AppColors.cyan.withValues(alpha: 0.025),
      );
    }
    // hazard beacons
    for (final h in hazards) {
      final base = proj.p(h.x, 0, h.z), top = proj.p(h.x, 1.8, h.z);
      canvas.drawLine(
        base,
        top,
        Paint()
          ..strokeWidth = 1.4
          ..color = h.color.withValues(alpha: 0.75),
      );
      canvas.drawCircle(
        top,
        9,
        Paint()..color = h.color.withValues(alpha: 0.2),
      );
      canvas.drawCircle(top, 4.5, Paint()..color = h.color);
      canvas.drawOval(
        Rect.fromCenter(
          center: base,
          width: 16,
          height: 16 * math.sin(_Projector._el),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = h.color.withValues(alpha: 0.7),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TwinPainter old) =>
      old.proj.yaw != proj.yaw ||
      old.hover != hover ||
      old.rooms != rooms ||
      old.proj.size != proj.size;
}
