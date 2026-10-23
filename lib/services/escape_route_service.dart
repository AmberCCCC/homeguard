// AI Escape Planner (Section 2.3 / Use Case 4.3.11).
//
// "The AI Engine analyses the available rooms, exits, doors, and layout"
// then "generates a suggested escape route". This service builds a room
// adjacency graph straight from each Room's geometry (two rooms are
// adjacent if their boundaries are within a small margin of touching,
// standing in for a shared door/wall) and runs a breadth-first search
// from every room back to the household's designated exit room, which
// is exactly how a real evacuation-route planner reasons once it has a
// floor plan graph. If the homeowner has not explicitly marked an exit
// room, the room closest to the canvas edge is chosen automatically.

import 'dart:math';

import '../models/models.dart';
import 'floor_plan_service.dart';

class EscapeRouteService {
  // Two rooms count as adjacent only if they face each other across the
  // generator's room margin along ONE axis (a shared vertical or
  // horizontal wall) -- not merely "near" in a uniformly-expanded
  // bounding box, which also catches diagonal rooms that only touch at
  // a corner and produces escape-route lines that cut across unrelated
  // rooms. These thresholds mirror the door-placement heuristic in
  // floor_plan_screen.dart's _facingDoor, so every adjacency edge drawn
  // here lines up with a doorway rendered on the plan.
  static const double _gapTolerance = 40;
  static const double _minOverlap = 26;

  static bool _adjacent(Room a, Room b) {
    final hGap =
        a.x < b.x ? b.x - (a.x + a.width) : a.x - (b.x + b.width);
    if (hGap >= -4 && hGap <= _gapTolerance) {
      final top = max(a.y, b.y);
      final bottom = min(a.y + a.height, b.y + b.height);
      if (bottom - top >= _minOverlap) return true;
    }
    final vGap =
        a.y < b.y ? b.y - (a.y + a.height) : a.y - (b.y + b.height);
    if (vGap >= -4 && vGap <= _gapTolerance) {
      final left = max(a.x, b.x);
      final right = min(a.x + a.width, b.x + b.width);
      if (right - left >= _minOverlap) return true;
    }
    return false;
  }

  /// Which rooms you can walk between. When the plan has doors, only
  /// rooms joined by a door count -- you can't escape through a wall --
  /// and the geometric shared-wall test is used only for rooms that have
  /// no door at all yet.
  static Map<String, List<String>> _buildAdjacency(List<Room> rooms,
      [List<Door> doors = const []]) {
    final adj = {for (final r in rooms) r.roomId: <String>[]};
    void link(String a, String b) {
      if (!adj[a]!.contains(b)) adj[a]!.add(b);
      if (!adj[b]!.contains(a)) adj[b]!.add(a);
    }

    for (final d in doors) {
      if (d.roomBId != null && adj.containsKey(d.roomAId) && adj.containsKey(d.roomBId)) {
        link(d.roomAId, d.roomBId!);
      }
    }
    for (var i = 0; i < rooms.length; i++) {
      for (var j = i + 1; j < rooms.length; j++) {
        final a = rooms[i];
        final b = rooms[j];
        final usesDoors = adj[a.roomId]!.isNotEmpty && adj[b.roomId]!.isNotEmpty;
        if (!usesDoors && _adjacent(a, b)) link(a.roomId, b.roomId);
      }
    }
    // Guarantee a connected graph: any still-isolated room is linked to
    // its nearest neighbour by centre distance (approximating a hallway
    // connection the AI inferred but which wasn't geometrically close).
    for (final r in rooms) {
      if (adj[r.roomId]!.isEmpty && rooms.length > 1) {
        Room? nearest;
        double best = double.infinity;
        for (final other in rooms) {
          if (other.roomId == r.roomId) continue;
          final d = sqrt(pow(other.centerX - r.centerX, 2) +
              pow(other.centerY - r.centerY, 2));
          if (d < best) {
            best = d;
            nearest = other;
          }
        }
        if (nearest != null) {
          adj[r.roomId]!.add(nearest.roomId);
          adj[nearest.roomId]!.add(r.roomId);
        }
      }
    }
    return adj;
  }

  /// Picks the room nearest to the canvas boundary as the default exit.
  static String pickDefaultExit(List<Room> rooms) {
    Room best = rooms.first;
    double bestDist = double.infinity;
    for (final r in rooms) {
      final distToEdge = min(
        min(r.x, r.y),
        min(kCanvasW - (r.x + r.width), kCanvasH - (r.y + r.height)),
      );
      if (distToEdge < bestDist) {
        bestDist = distToEdge;
        best = r;
      }
    }
    return best.roomId;
  }

  static const double kCanvasW = kCanvasWidth;
  static const double kCanvasH = kCanvasHeight;

  /// Returns, for every room, the ordered path of room ids leading to
  /// the exit room (BFS shortest path over the adjacency graph).
  static Map<String, List<String>> allRoutesToExit(
    List<Room> rooms,
    String exitRoomId, {
    List<Door> doors = const [],
  }) {
    if (rooms.isEmpty) return {};
    final adj = _buildAdjacency(rooms, doors);
    final routes = <String, List<String>>{};
    // BFS from the exit outward, recording parents, then reverse.
    final parent = <String, String?>{exitRoomId: null};
    final queue = <String>[exitRoomId];
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      for (final next in adj[current] ?? []) {
        if (!parent.containsKey(next)) {
          parent[next] = current;
          queue.add(next);
        }
      }
    }
    for (final r in rooms) {
      if (r.roomId == exitRoomId) {
        routes[r.roomId] = [exitRoomId];
        continue;
      }
      if (!parent.containsKey(r.roomId)) continue; // disconnected (rare)
      final path = <String>[r.roomId];
      String? cur = r.roomId;
      while (parent[cur] != null) {
        cur = parent[cur];
        path.add(cur!);
      }
      routes[r.roomId] = path;
    }
    return routes;
  }

  /// The single longest path to the exit, representing the primary
  /// suggested evacuation route stored on the EscapePlan record.
  static List<String> primaryRoute(List<Room> rooms, String exitRoomId,
      {List<Door> doors = const []}) {
    final routes = allRoutesToExit(rooms, exitRoomId, doors: doors);
    if (routes.isEmpty) return [exitRoomId];
    var longest = routes.values.first;
    for (final path in routes.values) {
      if (path.length > longest.length) longest = path;
    }
    return longest;
  }
}
