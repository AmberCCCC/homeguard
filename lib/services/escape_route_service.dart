// AI Escape Planner (Section 2.3 / Use Case 4.3.11).
//
// "The AI Engine analyses the available rooms, exits, doors, and layout"
// then "generates a suggested escape route". This service builds a room
// graph from the plan's doors and finds, for every room, the shortest way
// on foot to the household's exit (Dijkstra's algorithm over the walking
// distances of walk_graph.dart, which go from doorway to doorway and round
// the furniture). If the homeowner has not explicitly marked an exit
// room, the room closest to the canvas edge is chosen automatically.

import 'dart:math';

import '../models/models.dart';
import 'floor_plan_service.dart';
import 'walk_graph.dart';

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

    // Interior doors that join two rooms on this plan.
    final interiorDoors = doors.where((d) =>
        d.roomBId != null &&
        adj.containsKey(d.roomAId) &&
        adj.containsKey(d.roomBId));

    if (interiorDoors.isNotEmpty) {
      // The plan has doors, so walking is only possible through a door --
      // never through a wall. Rooms with no connecting door are left
      // unconnected on purpose; such a room simply has no escape route until
      // a door is added, which is physically correct and prompts the user to
      // place the missing door.
      for (final d in interiorDoors) {
        link(d.roomAId, d.roomBId!);
      }
      return adj;
    }

    // No doors on the plan yet: fall back to the geometric shared-wall test so
    // the feature still works, and guarantee a connected graph.
    for (var i = 0; i < rooms.length; i++) {
      for (var j = i + 1; j < rooms.length; j++) {
        if (_adjacent(rooms[i], rooms[j])) link(rooms[i].roomId, rooms[j].roomId);
      }
    }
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
        if (nearest != null) link(r.roomId, nearest.roomId);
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

  /// The door-aware room-adjacency graph (which rooms you can walk
  /// between). Exposed for the Fire Drill simulation, which propagates
  /// fire/smoke along the same edges the escape route walks.
  static Map<String, List<String>> adjacencyOf(List<Room> rooms,
          {List<Door> doors = const []}) =>
      _buildAdjacency(rooms, doors);

  /// Returns, for every room, the ordered path of room ids leading to
  /// an exit room: the shortest walk to a way out of the house. Besides
  /// [exitRoomId], every room with a door to the outside is an exit, and
  /// each room uses the nearest one that isn't [blocked] -- so a back door
  /// takes over when the front door can't be reached.
  ///
  /// [blocked] rooms (e.g. ones filled with fire/smoke in the Fire Drill
  /// simulation) are removed from the graph entirely, so every returned
  /// route bends *around* them -- this is what makes the escape route
  /// re-plan itself live as a fire spreads. A room that is itself blocked,
  /// or that can no longer reach the exit once the blocked rooms are
  /// removed, gets no route (it is cut off).
  static Map<String, List<String>> allRoutesToExit(
    List<Room> rooms,
    String exitRoomId, {
    List<Door> doors = const [],
    Set<String> blocked = const {},
  }) {
    if (rooms.isEmpty) return {};
    final graph = walkGraph(rooms, doors);
    final exits = exitRooms(rooms, exitRoomId, doors: doors).difference(blocked);
    // Every way out is on fire -- nobody has a safe route.
    if (exits.isEmpty) return {};

    // Dijkstra from the ways out, over the doorways: how far it is from each
    // doorway to the outside, and which room the walk goes through next.
    final ways = graph.doorways;
    final dist = List.filled(ways.length, double.infinity);
    final via = List<String?>.filled(ways.length, null);
    final next = List.filled(ways.length, -1);
    final done = List.filled(ways.length, false);
    bool usable(int i) => !blocked.contains(ways[i].roomA) && !blocked.contains(ways[i].roomB);
    double across(String room, PlanPoint a, PlanPoint b) => pathLength(graph.walk(room, a, b));
    for (final id in exits) {
      final room = graph.rooms[id]!;
      for (final way in FloorPlanService.waysOut(room, doors)) {
        final out = WalkGraph.stepInto(room, way.door);
        for (final i in graph.of(id)) {
          if (!usable(i)) continue;
          final d = across(id, ways[i].inside[id]!, out);
          if (d < dist[i]) {
            dist[i] = d;
            via[i] = id;
          }
        }
      }
    }
    while (true) {
      var at = -1;
      for (var i = 0; i < ways.length; i++) {
        if (!done[i] && dist[i].isFinite && (at < 0 || dist[i] < dist[at])) at = i;
      }
      if (at < 0) break;
      done[at] = true;
      final room = ways[at].other(via[at]!);
      for (final i in graph.of(room)) {
        if (done[i] || !usable(i)) continue;
        // Through the doorway itself, then across this room.
        final d = dist[at] +
            pathLength([ways[at].inside[via[at]!]!, ways[at].at, ways[at].inside[room]!]) +
            across(room, ways[at].inside[room]!, ways[i].inside[room]!);
        if (d < dist[i]) {
          dist[i] = d;
          via[i] = room;
          next[i] = at;
        }
      }
    }

    final routes = <String, List<String>>{};
    for (final r in rooms) {
      if (blocked.contains(r.roomId)) continue; // on fire: no safe route
      if (exits.contains(r.roomId)) {
        routes[r.roomId] = [r.roomId];
        continue;
      }
      final from = graph.start(r.roomId);
      var best = -1;
      var bestDist = double.infinity;
      for (final i in graph.of(r.roomId)) {
        if (!dist[i].isFinite || via[i] == r.roomId) continue;
        final d = dist[i] + across(r.roomId, from, ways[i].inside[r.roomId]!);
        if (d < bestDist) {
          best = i;
          bestDist = d;
        }
      }
      if (best < 0) continue; // cut off / disconnected
      routes[r.roomId] = [
        r.roomId,
        for (var i = best; i >= 0; i = next[i]) via[i]!,
      ];
    }
    return routes;
  }

  /// The rooms one can leave the house from: [exitRoomId] and every room
  /// with a door to the outside.
  static Set<String> exitRooms(List<Room> rooms, String exitRoomId,
      {List<Door> doors = const []}) {
    final outside = {for (final d in doors) if (d.roomBId == null) d.roomAId};
    return {
      for (final r in rooms)
        if (r.roomId == exitRoomId || outside.contains(r.roomId)) r.roomId,
    };
  }

  /// The doorways of the plan, or -- while it has no doors yet -- the
  /// shared walls that stand in for them.
  ///
  /// The last graph is kept: the plan asks for its routes on every repaint,
  /// and the Fire Drill many times a second, mostly without any change.
  static WalkGraph walkGraph(List<Room> rooms, List<Door> doors) {
    final key = [
      for (final r in rooms) ...[
        r.roomId, r.x, r.y, r.width, r.height,
        for (final f in r.furniture) ...[
          f.icon, f.relX, f.relY, f.size, f.rotation, f.widthM, f.depthM, f.heightM, f.elevationM,
        ],
      ],
      for (final d in doors) ...[d.roomAId, d.roomBId, d.side, d.t],
    ].join('|');
    if (key != _graphKey) {
      _graph = _buildWalkGraph(rooms, doors);
      _graphKey = key;
    }
    return _graph!;
  }

  static WalkGraph? _graph;
  static String? _graphKey;

  static WalkGraph _buildWalkGraph(List<Room> rooms, List<Door> doors) {
    final ids = {for (final r in rooms) r.roomId};
    if (doors.any((d) => ids.contains(d.roomAId) && ids.contains(d.roomBId))) {
      return WalkGraph(rooms, doors);
    }
    return WalkGraph(rooms, const [], links: [
      for (final e in _buildAdjacency(rooms).entries)
        for (final other in e.value)
          if (e.key.compareTo(other) < 0) (e.key, other),
    ]);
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
