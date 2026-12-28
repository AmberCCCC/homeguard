// Walking routes through a floor plan (Use Case 4.3.11): where a person
// can actually walk, and how far it is. Rooms are joined at their doorways;
// inside a room the way from one doorway to the next is a straight line, or
// goes round the corners of the furniture that is in the way. The escape
// planner runs Dijkstra's algorithm over these distances, so a route is the
// shortest one on foot, not merely the one through the fewest rooms.

import 'dart:math';

import '../models/models.dart';
import 'floor_plan_service.dart';
import 'furniture_catalog.dart';

/// A way between two rooms: usually a door.
class Doorway {
  final String roomA;
  final String roomB;
  final PlanPoint at;

  /// Just inside each room, so a route crosses the doorway squarely.
  final Map<String, PlanPoint> inside;

  const Doorway(this.roomA, this.roomB, this.at, this.inside);

  String other(String roomId) => roomId == roomA ? roomB : roomA;
}

double pathLength(List<PlanPoint> p) {
  var sum = 0.0;
  for (var i = 1; i < p.length; i++) {
    sum += _dist(p[i - 1], p[i]);
  }
  return sum;
}

double _dist(PlanPoint a, PlanPoint b) => sqrt(pow(a.x - b.x, 2) + pow(a.y - b.y, 2));

class WalkGraph {
  final Map<String, Room> rooms;
  final List<Doorway> doorways;
  final Map<String, List<int>> _of = {};
  final Map<String, List<PlanPoint>> _walks = {};
  final Map<String, List<Rectangle<double>>> _obstacles = {};

  /// How far inside a room a route starts to turn, and the clearance it
  /// keeps from furniture (half a person's width).
  static const double _step = 0.4 * kPxPerMeter;
  static const double _clear = 0.25 * kPxPerMeter;

  WalkGraph._(this.rooms, this.doorways) {
    for (var i = 0; i < doorways.length; i++) {
      (_of[doorways[i].roomA] ??= []).add(i);
      (_of[doorways[i].roomB] ??= []).add(i);
    }
  }

  /// [links] are room pairs to join when the plan has no door for them.
  factory WalkGraph(List<Room> rooms, List<Door> doors,
      {Iterable<(String, String)> links = const []}) {
    final byId = {for (final r in rooms) r.roomId: r};
    final ways = <Doorway>[];
    void add(Room a, Room b, PlanPoint at) => ways.add(Doorway(
        a.roomId, b.roomId, at, {a.roomId: stepInto(a, at), b.roomId: stepInto(b, at)}));
    for (final d in doors) {
      final a = byId[d.roomAId], b = byId[d.roomBId];
      if (a == null || b == null) continue;
      final p = FloorPlanService.doorPosition(a, d);
      add(a, b, (x: p.x, y: p.y));
    }
    for (final (idA, idB) in links) {
      final a = byId[idA], b = byId[idB];
      if (a == null || b == null) continue;
      final g = FloorPlanService.facingDoorFor(a, b);
      add(a, b, g != null
          ? (x: g.x, y: g.y)
          : (x: (a.centerX + b.centerX) / 2, y: (a.centerY + b.centerY) / 2));
    }
    return WalkGraph._(byId, ways);
  }

  Iterable<int> of(String roomId) => _of[roomId] ?? const [];

  /// [p] (a doorway in the wall of [r]) moved a step into the room.
  static PlanPoint stepInto(Room r, PlanPoint p) {
    double into(double v, double lo, double size) {
      final m = min(_step, size / 2);
      return v.clamp(lo + m, lo + size - m).toDouble();
    }

    return (x: into(p.x, r.x, r.width), y: into(p.y, r.y, r.height));
  }

  /// Where a route out of [roomId] starts: the middle of the room or, if
  /// furniture stands there, a free spot beside it on the side of a door.
  PlanPoint start(String roomId) {
    final r = rooms[roomId]!;
    final c = (x: r.centerX, y: r.centerY);
    final blocks = _blocks(r);
    if (!blocks.any((b) => _holds(b, c))) return c;
    final free = _corners(r, blocks);
    if (free.isEmpty) return c;
    final near = free.map((p) => _dist(p, c)).reduce(min) * 1.25;
    double toDoor(PlanPoint p) =>
        of(roomId).fold(double.infinity, (d, i) => min(d, _dist(p, doorways[i].inside[roomId]!)));
    return free
        .where((p) => _dist(p, c) <= near)
        .reduce((a, b) => toDoor(a) <= toDoor(b) ? a : b);
  }

  /// The shortest walk between two points of a room, around its furniture.
  /// If the furniture leaves no way through, the straight line: a cluttered
  /// room must still show the way out.
  List<PlanPoint> walk(String roomId, PlanPoint from, PlanPoint to) =>
      _walks['$roomId|$from|$to'] ??= _walk(rooms[roomId]!, from, to);

  List<PlanPoint> _walk(Room r, PlanPoint from, PlanPoint to) {
    // Furniture right at a doorway can't be walked round, so it is ignored.
    final blocks = [
      for (final b in _blocks(r)) if (!_holds(b, from) && !_holds(b, to)) b
    ];
    bool open(PlanPoint a, PlanPoint b) => !blocks.any((k) => _crosses(k, a, b));
    if (open(from, to)) return [from, to];

    final pts = [from, to, ..._corners(r, blocks)];
    final cost = List.filled(pts.length, double.infinity)..[0] = 0;
    final prev = List.filled(pts.length, -1);
    final done = List.filled(pts.length, false);
    while (true) {
      var at = -1;
      for (var i = 0; i < pts.length; i++) {
        if (!done[i] && cost[i].isFinite && (at < 0 || cost[i] < cost[at])) at = i;
      }
      if (at < 0) return [from, to];
      if (at == 1) break;
      done[at] = true;
      for (var i = 0; i < pts.length; i++) {
        final c = cost[at] + _dist(pts[at], pts[i]);
        if (!done[i] && c < cost[i] && open(pts[at], pts[i])) {
          cost[i] = c;
          prev[i] = at;
        }
      }
    }
    final path = <PlanPoint>[];
    for (var i = 1; i >= 0; i = prev[i]) {
      path.add(pts[i]);
    }
    return path.reversed.toList();
  }

  /// Things standing on the floor of [r], grown by the clearance to keep.
  List<Rectangle<double>> _blocks(Room r) => _obstacles[r.roomId] ??= [
        for (final f in r.furniture)
          if (furnitureElevationM(f) < 1.9 && (f.heightM ?? furnitureDef(f.icon).h) > 0.15)
            () {
              final b = FloorPlanService.furnitureRect(r, f);
              return Rectangle(b.left - _clear, b.top - _clear,
                  b.width + 2 * _clear, b.height + 2 * _clear);
            }(),
      ];

  /// Free spots at the corners of [blocks], inside the room.
  static List<PlanPoint> _corners(Room r, List<Rectangle<double>> blocks) => [
        for (final b in blocks)
          for (final p in [
            (x: b.left - 1, y: b.top - 1),
            (x: b.right + 1, y: b.top - 1),
            (x: b.left - 1, y: b.bottom + 1),
            (x: b.right + 1, y: b.bottom + 1),
          ])
            if (p.x > r.x + _clear * 0.8 &&
                p.x < r.x + r.width - _clear * 0.8 &&
                p.y > r.y + _clear * 0.8 &&
                p.y < r.y + r.height - _clear * 0.8 &&
                !blocks.any((k) => _holds(k, p)))
              p,
      ];

  static bool _holds(Rectangle<double> b, PlanPoint p) =>
      p.x > b.left && p.x < b.right && p.y > b.top && p.y < b.bottom;

  /// Whether the line [a]-[b] runs through [k] (Liang-Barsky clipping).
  static bool _crosses(Rectangle<double> k, PlanPoint a, PlanPoint b) {
    var t0 = 0.0, t1 = 1.0;
    final dx = b.x - a.x, dy = b.y - a.y;
    for (final (p, q) in [
      (-dx, a.x - k.left),
      (dx, k.right - a.x),
      (-dy, a.y - k.top),
      (dy, k.bottom - a.y),
    ]) {
      if (p == 0) {
        if (q <= 0) return false;
      } else {
        final t = q / p;
        if (p < 0) {
          t0 = max(t0, t);
        } else {
          t1 = min(t1, t);
        }
      }
    }
    return t0 < t1 - 1e-9;
  }

  /// The walk from [from] along the rooms of [route] and out of the nearest
  /// of [exits] (doors to the outside in the last room), taking the best
  /// door wherever two rooms share more than one.
  List<PlanPoint> along(List<String> route, PlanPoint from, List<PlanPoint> exits) {
    var best = <int, ({double cost, List<PlanPoint> path})>{
      -1: (cost: 0, path: [from])
    };
    for (var k = 0; k + 1 < route.length; k++) {
      final here = route[k], next = route[k + 1];
      final step = <int, ({double cost, List<PlanPoint> path})>{};
      for (final i in of(here)) {
        final way = doorways[i];
        if (way.other(here) != next) continue;
        for (final b in best.values) {
          final path = [
            ...b.path,
            ...walk(here, b.path.last, way.inside[here]!).skip(1),
            way.at,
            way.inside[next]!,
          ];
          final cost = pathLength(path);
          if (step[i] == null || cost < step[i]!.cost) step[i] = (cost: cost, path: path);
        }
      }
      if (step.isEmpty) return const [];
      best = step;
    }
    final last = route.last;
    List<PlanPoint>? shortest;
    for (final b in best.values) {
      for (final exit in exits) {
        final inside = stepInto(rooms[last]!, exit);
        final path = [...b.path, ...walk(last, b.path.last, inside).skip(1), exit];
        if (shortest == null || pathLength(path) < pathLength(shortest)) shortest = path;
      }
    }
    return shortest ?? const [];
  }
}
