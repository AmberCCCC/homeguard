// Architectural top-down furniture symbols for the 2D floor plan, drawn
// in the style of the open-source house-planner project (MIT): white
// paper fill, dark ink outlines, thin detail lines, blue-grey water.
//
// Every symbol is drawn in millimetres, centred on the origin, with its
// back edge at -d/2 (towards the top) and its front at +d/2. The caller
// translates/rotates/scales the canvas into place.

import 'dart:math';
import 'dart:ui';

enum _Stroke { main, thin, none }

enum _Fill { paper, tone, dark, water, none }

class _Sym {
  final Canvas c;
  final double main; // stroke widths, in mm
  final double thin;

  static const ink = Color(0xFFC9CFD9);
  static const thinInk = Color(0xFF8A909C);
  static const paper = Color(0xFF20242C);
  static const tone = Color(0xFF2A2F38);
  static const dark = Color(0xFF9AA3B5);
  static const water = Color(0xFF1D2C36);

  _Sym(this.c, this.main, this.thin);

  void _draw(Path p, _Stroke s, _Fill f, {bool dash = false}) {
    final fill = switch (f) {
      _Fill.paper => paper,
      _Fill.tone => tone,
      _Fill.dark => dark,
      _Fill.water => water,
      _Fill.none => null,
    };
    if (fill != null) c.drawPath(p, Paint()..color = fill);
    if (s == _Stroke.none) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = s == _Stroke.main ? main : thin
      ..color = s == _Stroke.main ? ink : thinInk
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    c.drawPath(dash ? _dashed(p, main * 4.5, main * 2.7) : p, paint);
  }

  static Path _dashed(Path src, double on, double off) {
    final out = Path();
    for (final m in src.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        out.addPath(m.extractPath(d, min(d + on, m.length)), Offset.zero);
        d += on + off;
      }
    }
    return out;
  }

  void rect(double x, double y, double w, double h,
      {double r = 0, _Stroke s = _Stroke.main, _Fill f = _Fill.paper, bool dash = false}) {
    final rr = min(r, min(w, h) / 2);
    _draw(Path()..addRRect(RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(rr))), s, f,
        dash: dash);
  }

  void circle(double cx, double cy, double r,
      {_Stroke s = _Stroke.main, _Fill f = _Fill.paper}) {
    _draw(Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r)), s, f);
  }

  void ellipse(double cx, double cy, double rx, double ry,
      {_Stroke s = _Stroke.main, _Fill f = _Fill.paper}) {
    _draw(Path()..addOval(Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2)),
        s, f);
  }

  void line(List<double> p, {_Stroke s = _Stroke.thin, bool dash = false}) {
    final path = Path()..moveTo(p[0], p[1]);
    for (var i = 2; i < p.length; i += 2) {
      path.lineTo(p[i], p[i + 1]);
    }
    _draw(path, s, _Fill.none, dash: dash);
  }

  void path(Path p, {_Stroke s = _Stroke.main, _Fill f = _Fill.paper}) => _draw(p, s, f);

  void group(double x, double y, double rotDeg, void Function() body) {
    c.save();
    c.translate(x, y);
    c.rotate(rotDeg * pi / 180);
    body();
    c.restore();
  }
}

/// Draws the plan symbol for furniture [type] of [w] x [d] millimetres.
/// [mainStroke]/[thinStroke] are line widths in the same millimetre
/// units, so callers can keep lines a constant thickness on screen.
void paintFurnitureSymbol(Canvas canvas, String type, double w, double d,
    {double mainStroke = 20, double thinStroke = 12}) {
  final s = _Sym(canvas, mainStroke, thinStroke);
  switch (type) {
    case 'bed-1600':
    case 'bed-1800':
      _bed(s, w, d, 2);
    case 'bed-900':
      _bed(s, w, d, 1);
    case 'nightstand':
      _nightstand(s, w, d);
    case 'wardrobe':
      _cabinetDoors(s, w, d);
    case 'dresser':
      _dresser(s, w, d);
    case 'sofa':
      _sofaPieces(s, -w / 2, -d / 2, w, d, min(230, d * 0.26), min(220, w * 0.12));
    case 'armchair':
      _sofaPieces(s, -w / 2, -d / 2, w, d, min(200, d * 0.24), min(170, w * 0.2));
    case 'coffee-table':
      s.rect(-w / 2, -d / 2, w, d, r: 60);
      s.rect(-w / 2 + 50, -d / 2 + 50, w - 100, d - 100, r: 30, s: _Stroke.thin, f: _Fill.none);
    case 'tv-stand':
      _tvStand(s, w, d);
    case 'bookcase':
      _bookcase(s, w, d);
    case 'plant':
      _plant(s, w, d);
    case 'kitchen-base':
      _kitchenBase(s, w, d);
    case 'kitchen-sink':
      _kitchenSink(s, w, d);
    case 'stove':
      _stove(s, w, d);
    case 'dishwasher':
      _dishwasher(s, w, d);
    case 'fridge':
      _fridge(s, w, d);
    case 'dining-4':
      _dining(s, w, d);
    case 'chair':
      _chair(s, w, d);
    case 'toilet':
      _toilet(s, w, d);
    case 'washbasin':
      _washbasin(s, w, d);
    case 'bathtub':
      _bathtub(s, w, d);
    case 'shower':
      _shower(s, w, d);
    case 'washer':
      _washer(s, w, d);
    case 'desk':
      _desk(s, w, d);
    case 'office-chair':
      _officeChair(s, w, d);
    case 'dryer':
      _washer(s, w, d);
    case 'cabinet':
      _dresser(s, w, d);
    // Mounted overhead: drawn dashed, the drafting convention for things
    // above the cut line, so the worktop or hob below stays readable.
    case 'kitchen-upper':
      s.rect(-w / 2, -d / 2, w, d, s: _Stroke.thin, f: _Fill.none, dash: true);
      s.line([-w / 2, -d / 2, w / 2, d / 2], dash: true);
    case 'cooker-hood':
      s.rect(-w / 2, -d / 2, w, d, s: _Stroke.thin, f: _Fill.none, dash: true);
      s.line([-w / 2, -d / 2, w / 2, d / 2], dash: true);
      s.line([w / 2, -d / 2, -w / 2, d / 2], dash: true);
    case 'air-conditioner':
      s.rect(-w / 2, -d / 2, w, d, r: 20, s: _Stroke.thin, f: _Fill.none, dash: true);
      for (var i = 1; i <= 3; i++) {
        final y = -d / 2 + d * i / 4;
        s.line([-w / 2 + 40, y, w / 2 - 40, y]);
      }
    case 'water-heater':
      s.circle(0, 0, min(w, d) / 2, s: _Stroke.thin, f: _Fill.none);
      s.circle(0, 0, min(w, d) * 0.3, s: _Stroke.thin, f: _Fill.none);
    case 'oven':
      s.rect(-w / 2, -d / 2, w, d, f: _Fill.tone);
      s.rect(-w / 2 + 50, -d / 2 + 50, w - 100, d - 130, r: 20, s: _Stroke.thin, f: _Fill.none);
    case 'microwave':
      s.rect(-w / 2, -d / 2, w, d, r: 15);
      s.rect(-w / 2 + 30, -d / 2 + 30, w * 0.62, d - 60, r: 15, s: _Stroke.thin, f: _Fill.tone);
      s.circle(w / 2 - w * 0.14, 0, min(w, d) * 0.07, s: _Stroke.thin);
    case 'small-appliance':
    case 'bin':
      s.rect(-w / 2, -d / 2, w, d, r: min(w, d) * 0.3, f: _Fill.tone);
    case 'wall-tv':
      s.rect(-w / 2, -d / 2, w, d, r: 10, f: _Fill.dark);
    case 'side-table':
      s.rect(-w / 2, -d / 2, w, d, r: 40);
      s.circle(0, 0, min(w, d) * 0.22, s: _Stroke.thin, f: _Fill.none);
    case 'rug':
      s.rect(-w / 2, -d / 2, w, d, s: _Stroke.thin, f: _Fill.none);
      s.rect(-w / 2 + 80, -d / 2 + 80, w - 160, d - 160, s: _Stroke.thin, f: _Fill.none, dash: true);
    case 'lamp':
      s.circle(0, 0, min(w, d) / 2, s: _Stroke.thin);
      s.circle(0, 0, min(w, d) * 0.12, s: _Stroke.main, f: _Fill.dark);
    case 'fan':
      s.circle(0, 0, min(w, d) / 2, s: _Stroke.thin, f: _Fill.none);
      for (var i = 0; i < 3; i++) {
        final a = i * 2 * pi / 3;
        s.ellipse(cos(a) * min(w, d) * 0.24, sin(a) * min(w, d) * 0.24, min(w, d) * 0.2,
            min(w, d) * 0.09,
            s: _Stroke.thin);
      }
      s.circle(0, 0, min(w, d) * 0.08, f: _Fill.dark);
    case 'heater':
      s.rect(-w / 2, -d / 2, w, d, r: 15);
      for (var x = -w / 2 + 60; x < w / 2 - 30; x += 70) {
        s.line([x, -d / 2 + 30, x, d / 2 - 30]);
      }
    case 'power-strip':
      s.rect(-w / 2, -d / 2, w, d, r: 10, f: _Fill.dark);
    default:
      s.rect(-w / 2, -d / 2, w, d, r: 10);
      s.line([-w / 2, -d / 2, w / 2, d / 2]);
      s.line([w / 2, -d / 2, -w / 2, d / 2]);
  }
}

void _bed(_Sym s, double w, double d, int pillows) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  const head = 70.0, m = 45.0, gap = 70.0;
  final mx0 = x0 + m;
  final mw = w - 2 * m;
  final pw = (mw - gap * (pillows + 1)) / pillows;
  final ph = min(380.0, d * 0.19);
  final py = y0 + head + 70;
  final by = py + ph + 90;
  final bx0 = mx0 - 12;
  final bx1 = x0 + w - m + 12;
  final by1 = y1 - m + 12;
  final fold = min(360.0, mw * 0.36);
  s.rect(x0, y0, w, d, r: 30);
  s.rect(x0, y0, w, head, r: 20, f: _Fill.tone);
  s.rect(mx0, y0 + head, mw, d - head - m, r: 40, s: _Stroke.thin);
  for (var i = 0; i < pillows; i++) {
    s.rect(mx0 + gap + i * (pw + gap), py, pw, ph, r: 90, s: _Stroke.thin);
  }
  s.path(Path()
    ..moveTo(bx0, by)
    ..lineTo(bx1, by)
    ..lineTo(bx1, by1 - fold)
    ..lineTo(bx1 - fold, by1)
    ..lineTo(bx0, by1)
    ..close());
  s.line([bx0, by + 230, bx1, by + 230]);
  s.path(
      Path()
        ..moveTo(bx1, by1 - fold)
        ..lineTo(bx1 - fold, by1)
        ..lineTo(bx1 - fold, by1 - fold)
        ..close(),
      s: _Stroke.thin,
      f: _Fill.tone);
}

void _cabinetDoors(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  s.rect(x0, y0, w, d, r: 10);
  final rodY = y0 + (d - 60) / 2;
  s.line([x0 + 40, rodY, x0 + w - 40, rodY]);
  for (var x = x0 + 90; x < x0 + w - 60; x += 110) {
    final half = (d - 150) / 2;
    s.line([x - half * 0.3, rodY - half, x + half * 0.3, rodY + half]);
  }
  final doors = max(1, (w / 500).round());
  s.line([x0, y1 - 30, x0 + w, y1 - 30]);
  for (var i = 1; i < doors; i++) {
    s.line([x0 + (w / doors) * i, y1 - 30, x0 + (w / doors) * i, y1]);
  }
}

void _dresser(_Sym s, double w, double d) {
  final x0 = -w / 2, y1 = d / 2;
  s.rect(x0, -d / 2, w, d, r: 10);
  s.line([x0, y1 - 30, x0 + w, y1 - 30]);
  final cols = max(1, (w / 500).round());
  for (var i = 1; i < cols; i++) {
    s.line([x0 + (w / cols) * i, y1 - 30, x0 + (w / cols) * i, y1]);
  }
}

void _nightstand(_Sym s, double w, double d) {
  s.rect(-w / 2, -d / 2, w, d, r: 12);
  s.line([-w / 2, d / 2 - 25, w / 2, d / 2 - 25]);
  s.circle(0, -15, min(w, d) * 0.24, s: _Stroke.thin, f: _Fill.none);
  s.circle(0, -15, min(w, d) * 0.07, s: _Stroke.thin, f: _Fill.tone);
}

void _sofaPieces(_Sym s, double x0, double y0, double w, double d, double back, double arm) {
  s.rect(x0, y0, w, back, r: 50);
  s.rect(x0, y0, arm, d, r: 50);
  s.rect(x0 + w - arm, y0, arm, d, r: 50);
  final seatW = w - 2 * arm;
  final count = max(1, (seatW / 700).round());
  final cw = seatW / count;
  for (var i = 0; i < count; i++) {
    s.rect(x0 + arm + i * cw + 8, y0 + back + 8, cw - 16, d - back - 16, r: 45, s: _Stroke.thin);
  }
}

void _tvStand(_Sym s, double w, double d) {
  final tw = min(w * 0.85, 1450.0);
  final y0 = -d / 2;
  s.rect(-w / 2, y0, w, d, r: 10);
  s.line([-w / 2, d / 2 - 30, w / 2, d / 2 - 30]);
  s.rect(-150, y0 + 70, 300, 160, r: 20, s: _Stroke.thin, f: _Fill.none);
  s.rect(-tw / 2, y0 + 110, tw, 45, r: 10, s: _Stroke.main, f: _Fill.dark);
}

void _bookcase(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  s.rect(x0, y0, w, d);
  s.rect(x0 + 25, y0 + 25, w - 50, d - 50, s: _Stroke.thin, f: _Fill.none);
  final sections = max(1, (w / 400).round());
  for (var i = 1; i < sections; i++) {
    s.line([x0 + (w / sections) * i, y0 + 25, x0 + (w / sections) * i, y0 + d - 25]);
  }
  s.line([x0, y0, x0 + w, y0 + d]);
}

void _plant(_Sym s, double w, double d) {
  final r = min(w, d) / 2;
  s.circle(0, 0, r * 0.62, s: _Stroke.thin, f: _Fill.tone);
  const leaves = 9;
  for (var i = 0; i < leaves; i++) {
    final a = (i / leaves) * pi * 2 + (i % 2) * 0.25;
    final len = r * (i.isOdd ? 0.86 : 1);
    final tx = cos(a) * len, ty = sin(a) * len;
    final mx = cos(a) * len * 0.5, my = sin(a) * len * 0.5;
    final wx = -sin(a) * len * 0.24, wy = cos(a) * len * 0.24;
    s.path(
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(mx + wx, my + wy, tx, ty)
          ..quadraticBezierTo(mx - wx, my - wy, 0, 0)
          ..close(),
        s: _Stroke.thin);
    s.line([cos(a) * len * 0.15, sin(a) * len * 0.15, tx * 0.85, ty * 0.85]);
  }
}

void _kitchenBase(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  s.rect(x0, y0, w, d);
  s.line([x0, y1 - 40, x0 + w, y1 - 40], dash: true);
  s.line([x0 + w - 70, y1 - 20, x0 + w - 70, y1 - 60], s: _Stroke.main);
}

void _kitchenSink(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  s.rect(x0, y0, w, d);
  s.line([x0, d / 2 - 40, x0 + w, d / 2 - 40], dash: true);
  final drainer = w >= 750;
  final bw = drainer ? min(450.0, w * 0.55) : w - 140;
  final bx = x0 + 70;
  final by = y0 + 110;
  final bh = d - 230;
  s.rect(bx, by, bw, bh, r: 60, f: _Fill.water);
  s.circle(bx + bw / 2, by + bh / 2 + 20, 28, s: _Stroke.thin, f: _Fill.none);
  s.circle(bx + bw / 2, y0 + 55, 22, s: _Stroke.thin);
  s.line([bx + bw / 2, y0 + 55, bx + bw / 2, by + 60], s: _Stroke.main);
  if (drainer) {
    final dx0 = bx + bw + 50;
    final dx1 = x0 + w - 60;
    s.rect(dx0, by, dx1 - dx0, bh, r: 30, s: _Stroke.thin, f: _Fill.none);
    for (var y = by + 60; y < by + bh - 30; y += 60) {
      s.line([dx0 + 40, y, dx1 - 40, y]);
    }
  }
}

void _stove(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  final qx = w / 4;
  final qy = (d - 90) / 4;
  final cy = y0 + (d - 90) / 2;
  final big = min(qx, qy) * 0.78;
  final small = big * 0.72;
  s.rect(x0, y0, w, d);
  s.line([x0, y1 - 90, x0 + w, y1 - 90]);
  for (final b in [
    (-qx, cy - qy, small),
    (qx, cy - qy, big),
    (-qx, cy + qy, big),
    (qx, cy + qy, small),
  ]) {
    s.circle(b.$1, b.$2, b.$3, s: _Stroke.main, f: _Fill.none);
    s.circle(b.$1, b.$2, b.$3 * 0.55, s: _Stroke.thin, f: _Fill.none);
  }
  for (var i = 0; i < 4; i++) {
    s.circle(x0 + (w / 5) * (i + 1), y1 - 45, 16, s: _Stroke.thin);
  }
}

void _dishwasher(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  s.rect(x0, y0, w, d);
  s.rect(x0 + 50, y0 + 50, w - 100, d - 130, r: 20, s: _Stroke.thin, f: _Fill.none);
  for (var i = 1; i <= 4; i++) {
    final x = x0 + 50 + ((w - 100) / 5) * i;
    s.line([x, y0 + 80, x, y0 + d - 110]);
  }
  s.line([x0, d / 2 - 40, x0 + w, d / 2 - 40], dash: true);
}

void _fridge(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  s.rect(x0, y0, w, d, r: 20);
  s.line([x0, y1 - 60, x0 + w, y1 - 60], s: _Stroke.main);
  s.line([x0 + 30, y0 + 30, x0 + w - 30, y1 - 90]);
  s.line([x0 + w - 30, y0 + 30, x0 + 30, y1 - 90]);
  s.line([x0 + w - 70, y1 - 60, x0 + w - 70, y1 - 10], s: _Stroke.main);
}

void _chair(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  s.rect(x0 + 15, y0 + 60, w - 30, d - 60, r: 50);
  s.rect(x0, y0, w, 100, r: 40, f: _Fill.tone);
}

// Dining table for four: table plus two chairs on each long side
// (house-planner's diningLayout for 'dining-4').
void _dining(_Sym s, double w, double d) {
  const chairW = 450.0, chairD = 520.0, tuck = 120.0;
  const reach = chairD - tuck;
  final tw = w;
  final td = max(600.0, d - 2 * reach);
  final yTop = -td / 2 - reach + chairD / 2;
  for (var i = 0; i < 2; i++) {
    final x = -tw / 2 + (tw / 2) * (i + 0.5);
    s.group(x, yTop, 0, () => _chair(s, chairW, chairD));
    s.group(x, -yTop, 180, () => _chair(s, chairW, chairD));
  }
  s.rect(-tw / 2, -td / 2, tw, td, r: 25);
  s.rect(-tw / 2 + 40, -td / 2 + 40, tw - 80, td - 80, r: 10, s: _Stroke.thin, f: _Fill.none);
}

void _toilet(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  final tank = min(190.0, d * 0.28);
  final top = y0 + tank - 20;
  final rx = w * 0.46;
  final len = y1 - top;
  Path bowl(double k, double dy) {
    final r = rx * k;
    final t = top + dy;
    final b = y1 - (1 - k) * len * 0.35;
    final l = b - t;
    return Path()
      ..moveTo(-r, t)
      ..lineTo(r, t)
      ..cubicTo(r, t + l * 0.6, r * 0.7, b, 0, b)
      ..cubicTo(-r * 0.7, b, -r, t + l * 0.6, -r, t)
      ..close();
  }

  s.path(bowl(1, 0));
  s.path(bowl(0.66, len * 0.22), s: _Stroke.thin, f: _Fill.water);
  s.rect(x0, y0, w, tank, r: 30);
  s.rect(-w * 0.12, y0 + tank * 0.35, w * 0.24, tank * 0.3, r: 12, s: _Stroke.thin, f: _Fill.none);
}

void _washbasin(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2, x1 = w / 2;
  final shoulder = y0 + d * 0.3;
  s.path(Path()
    ..moveTo(x0, y0)
    ..lineTo(x1, y0)
    ..lineTo(x1, shoulder)
    ..cubicTo(x1, y1, x1 * 0.55, y1, 0, y1)
    ..cubicTo(x0 * 0.55, y1, x0, y1, x0, shoulder)
    ..close());
  s.ellipse(0, y0 + d * 0.56, w * 0.36, d * 0.3, s: _Stroke.thin, f: _Fill.water);
  s.circle(0, y0 + d * 0.6, 22, s: _Stroke.thin, f: _Fill.none);
  s.circle(0, y0 + 55, 20, s: _Stroke.thin);
  s.line([0, y0 + 55, 0, y0 + d * 0.3], s: _Stroke.main);
}

void _bathtub(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  const m = 70.0;
  s.rect(x0, y0, w, d, r: 40);
  s.rect(x0 + m, y0 + m, w - 2 * m, d - 2 * m,
      r: min(220.0, (d - 2 * m) / 2), s: _Stroke.thin, f: _Fill.water);
  s.circle(x0 + m + 150, 0, 25, s: _Stroke.thin, f: _Fill.none);
  s.rect(x0 + 18, -60, 40, 120, r: 12, s: _Stroke.thin);
}

void _shower(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  const m = 45.0;
  final ix0 = x0 + m, iy0 = y0 + m, iw = w - 2 * m, ih = d - 2 * m;
  s.rect(x0, y0, w, d, r: 10);
  s.rect(ix0, iy0, iw, ih, r: 30, s: _Stroke.thin, f: _Fill.water);
  s.line([ix0 + 20, iy0 + 20, ix0 + iw - 20, iy0 + ih - 20]);
  s.line([ix0 + iw - 20, iy0 + 20, ix0 + 20, iy0 + ih - 20]);
  s.circle(0, 0, 45, s: _Stroke.thin);
  s.circle(0, 0, 20, s: _Stroke.thin, f: _Fill.none);
}

void _washer(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2;
  final r = min(w, d - 110) * 0.36;
  final cy = y0 + 110 + (d - 110) / 2;
  s.rect(x0, y0, w, d, r: 25);
  s.line([x0, y0 + 110, x0 + w, y0 + 110]);
  s.rect(x0 + 40, y0 + 30, w * 0.3, 55, r: 8, s: _Stroke.thin, f: _Fill.none);
  s.circle(x0 + w - 90, y0 + 57, 22, s: _Stroke.thin, f: _Fill.none);
  s.circle(0, cy, r, s: _Stroke.main, f: _Fill.none);
  s.circle(0, cy, r * 0.72, s: _Stroke.thin, f: _Fill.water);
}

void _desk(_Sym s, double w, double d) {
  final x0 = -w / 2, y0 = -d / 2, y1 = d / 2;
  final mw = min(600.0, w * 0.45);
  final kw = min(440.0, w * 0.36);
  s.rect(x0, y0, w, d, r: 10);
  s.rect(-mw / 2, y0 + 90, mw, 36, r: 8, s: _Stroke.thin, f: _Fill.dark);
  s.rect(-70, y0 + 126, 140, 60, r: 10, s: _Stroke.thin, f: _Fill.none);
  s.rect(-kw / 2, y1 - 230, kw, 140, r: 12, s: _Stroke.thin, f: _Fill.none);
  s.ellipse(kw / 2 + 110, y1 - 160, 34, 52, s: _Stroke.thin, f: _Fill.none);
}

void _officeChair(_Sym s, double w, double d) {
  final r = min(w, d) / 2 - 25;
  for (var i = 0; i < 5; i++) {
    final a = (i / 5) * pi * 2 + pi / 2;
    final x = cos(a) * r, y = sin(a) * r;
    s.line([0, 0, x, y], s: _Stroke.main);
    s.circle(x, y, 24, s: _Stroke.thin);
  }
  final sw = w * 0.74, sd = d * 0.64;
  s.rect(-sw / 2, -sd / 2 + 30, sw, sd, r: 90);
  s.path(
      Path()
        ..moveTo(-sw / 2 - 10, -sd / 2 + 60)
        ..quadraticBezierTo(0, -d / 2 - 40, sw / 2 + 10, -sd / 2 + 60)
        ..lineTo(sw / 2 - 20, -sd / 2 + 100)
        ..quadraticBezierTo(0, -d / 2 + 20, -sw / 2 + 20, -sd / 2 + 100)
        ..close(),
      f: _Fill.tone);
}
