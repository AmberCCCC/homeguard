// Fire Drill simulation (Home Safety Inspection System distinctive feature, building on the
// AI Escape Planner, Use Case 4.3.11).
//
// Given a room the fire starts in, this propagates fire/smoke outward
// through the SAME door-aware room-adjacency graph the escape route walks
// (EscapeRouteService.adjacencyOf): a breadth-first flood-fill records how
// many doorways the fire has to pass through to reach each room, which
// becomes the "step" at which that room fills. The Fire Drill screen then,
// at each moment in time, treats every already-filled room as blocked and
// re-runs the escape-route planner, so the suggested route visibly bends
// around the growing fire -- and rooms that get boxed in are flagged as
// cut off.
//
// This is a teaching/visualisation model of spread (one hop per step), not
// a physical combustion simulation; it reuses the floor-plan graph the
// rest of the app already trusts rather than inventing new geometry.

import '../models/models.dart';
import 'escape_route_service.dart';
import 'floor_plan_service.dart';

/// The pre-computed spread of a fire from one ignition room.
class FireSimulation {
  /// The room the fire started in.
  final String ignitionRoomId;

  /// roomId -> the step at which fire/smoke reaches that room (0 for the
  /// ignition room). Rooms unreachable from the ignition (no connecting
  /// doorway) are absent and never catch fire.
  final Map<String, int> arrivalStep;

  /// The last step at which any room catches fire.
  final int maxStep;

  const FireSimulation({
    required this.ignitionRoomId,
    required this.arrivalStep,
    required this.maxStep,
  });

  /// How engulfed [roomId] is at simulation time [t] (in steps): 0 = clear,
  /// ramping from light smoke (~0.4) the moment it is reached up to a fully
  /// involved room (1.0) a step later.
  double intensity(String roomId, double t) {
    final arrival = arrivalStep[roomId];
    if (arrival == null || t < arrival) return 0;
    return (0.4 + (t - arrival) * 0.6).clamp(0.0, 1.0);
  }

  /// Whether fire/smoke has reached [roomId] by time [t] -- i.e. the room
  /// is no longer safe to walk through.
  bool isBlocked(String roomId, double t) {
    final arrival = arrivalStep[roomId];
    return arrival != null && t >= arrival;
  }

  /// Every room that is impassable at time [t].
  Set<String> blockedAt(double t) => {
        for (final e in arrivalStep.entries)
          if (t >= e.value) e.key,
      };
}

class FireSimulationService {
  /// Floods fire out from [ignitionRoomId] across the room-adjacency
  /// graph, recording the step at which it reaches each room.
  static FireSimulation compute(
    List<Room> rooms,
    List<Door> doors,
    String ignitionRoomId,
  ) {
    final adj = EscapeRouteService.adjacencyOf(rooms, doors: doors);
    final arrival = <String, int>{ignitionRoomId: 0};
    final queue = <String>[ignitionRoomId];
    var maxStep = 0;
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      final here = arrival[current]!;
      for (final next in adj[current] ?? const <String>[]) {
        if (!arrival.containsKey(next)) {
          final step = here + 1;
          arrival[next] = step;
          if (step > maxStep) maxStep = step;
          queue.add(next);
        }
      }
    }
    return FireSimulation(
      ignitionRoomId: ignitionRoomId,
      arrivalStep: arrival,
      maxStep: maxStep,
    );
  }

  /// The escape route as it stands at simulation time [t]: the normal
  /// planner, but with every already-burning room removed from the graph
  /// so the route reroutes around the fire.
  static EscapeRouteGeometry routeAround(
    List<Room> rooms,
    List<Door> doors,
    String exitRoomId,
    Set<String> blocked,
  ) {
    final routes = EscapeRouteService.allRoutesToExit(
      rooms,
      exitRoomId,
      doors: doors,
      blocked: blocked,
    );
    return FloorPlanService.routeGeometry(rooms, doors, routes);
  }

  /// Rooms that still get out, but by a different way than without a fire:
  /// their shortest route was blocked and the next shortest took its place.
  static Set<String> reroutedRooms(
    List<Room> rooms,
    List<Door> doors,
    String exitRoomId,
    Set<String> blocked,
  ) {
    final usual = EscapeRouteService.allRoutesToExit(rooms, exitRoomId, doors: doors);
    final now =
        EscapeRouteService.allRoutesToExit(rooms, exitRoomId, doors: doors, blocked: blocked);
    return {
      for (final e in now.entries)
        if (e.value.join('>') != usual[e.key]?.join('>')) e.key,
    };
  }

  /// Rooms that are still clear at time [t] but can no longer reach the
  /// exit (the fire has boxed them in) -- the people there are trapped.
  static Set<String> cutOffRooms(
    List<Room> rooms,
    List<Door> doors,
    String exitRoomId,
    Set<String> blocked,
  ) {
    final routes = EscapeRouteService.allRoutesToExit(
      rooms,
      exitRoomId,
      doors: doors,
      blocked: blocked,
    );
    return {
      for (final r in rooms)
        if (!blocked.contains(r.roomId) && !routes.containsKey(r.roomId))
          r.roomId,
    };
  }
}
