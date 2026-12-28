// Unit tests for the Fire Drill simulation (HomeGuard AI distinctive
// feature, built on the AI Escape Planner, Use Case 4.3.11). Pure Dart,
// no Firebase -- same rationale as the other floor-plan tests.
//
// Layout: a 2x2 ring of rooms with a doorway on every shared wall and an
// exterior door on D, so A can reach the exit D two ways (via B or via C).
//
//   A --- B
//   |     |
//   C --- D (exit)

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/services/escape_route_service.dart';
import 'package:homeguard_ai/services/fire_simulation_service.dart';

void main() {
  Room room(String id, double x, double y) => Room(
        roomId: id,
        planId: 'p',
        householdId: 'h',
        roomType: 'Bedroom',
        width: 200,
        height: 200,
        x: x,
        y: y,
      );

  final rooms = [
    room('A', 0, 0),
    room('B', 200, 0),
    room('C', 0, 200),
    room('D', 200, 200),
  ];
  Door door(String a, String? b) =>
      Door(doorId: '$a-${b ?? 'out'}', roomAId: a, roomBId: b);
  final doors = [
    door('A', 'B'),
    door('A', 'C'),
    door('B', 'D'),
    door('C', 'D'),
    door('D', null), // exterior door: D is the way out
  ];

  group('FireSimulationService.compute', () {
    test('fire reaches each room by its doorway distance from the origin', () {
      final sim = FireSimulationService.compute(rooms, doors, 'A');
      expect(sim.arrivalStep['A'], 0);
      expect(sim.arrivalStep['B'], 1);
      expect(sim.arrivalStep['C'], 1);
      expect(sim.arrivalStep['D'], 2);
      expect(sim.maxStep, 2);
    });

    test('blockedAt grows as time advances', () {
      final sim = FireSimulationService.compute(rooms, doors, 'A');
      expect(sim.blockedAt(0), {'A'});
      expect(sim.blockedAt(1), {'A', 'B', 'C'});
      expect(sim.blockedAt(2), {'A', 'B', 'C', 'D'});
    });

    test('intensity ramps from smoke to fully involved after reaching', () {
      final sim = FireSimulationService.compute(rooms, doors, 'A');
      expect(sim.intensity('A', 0), closeTo(0.4, 1e-9));
      expect(sim.intensity('A', 1), closeTo(1.0, 1e-9));
      expect(sim.intensity('B', 0), 0); // not reached yet
    });
  });

  group('Escape route re-plans around the fire', () {
    test('blocking one room reroutes A through the other side', () {
      // B on fire: A must escape via C.
      final routes = EscapeRouteService.allRoutesToExit(rooms, 'D',
          doors: doors, blocked: {'B'});
      expect(routes['A'], ['A', 'C', 'D']);
      expect(routes.containsKey('B'), isFalse); // the burning room has no route
    });

    test('rooms that lose their usual way out are counted as rerouted', () {
      expect(FireSimulationService.reroutedRooms(rooms, doors, 'D', const {}), isEmpty);
      final usual = EscapeRouteService.allRoutesToExit(rooms, 'D', doors: doors)['A']![1];
      expect(FireSimulationService.reroutedRooms(rooms, doors, 'D', {usual}), {'A'});
    });

    test('a room boxed in by fire is reported as cut off', () {
      // Both B and C alight: A can no longer reach the exit.
      final cutOff = FireSimulationService.cutOffRooms(rooms, doors, 'D', {'B', 'C'});
      expect(cutOff, {'A'});
    });

    test('no safe route survives once the exit itself is on fire', () {
      final routes = EscapeRouteService.allRoutesToExit(rooms, 'D',
          doors: doors, blocked: {'D'});
      expect(routes, isEmpty);
    });
  });
}
