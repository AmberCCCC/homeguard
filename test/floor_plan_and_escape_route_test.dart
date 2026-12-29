// Unit tests for the AI Floor Plan grid layout (Use Case 4.3.8) and the
// AI Escape Planner's BFS pathfinding over the room adjacency graph (Use
// Case 4.3.11). Pure Dart, no Firebase dependency -- see
// safety_scoring_service_test.dart for why these tests avoid Firebase.

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/services/ai_vision_service.dart';
import 'package:homeguard_ai/services/escape_route_service.dart';
import 'package:homeguard_ai/services/floor_plan_service.dart';
import 'package:homeguard_ai/services/furniture_catalog.dart';
import 'package:homeguard_ai/services/room_layout_detection.dart';

void main() {
  group('FloorPlanService.generateGridLayout', () {
    test('lays out one room per input, all within canvas bounds', () {
      final inputs = [
        FloorPlanGeneratorInput(roomType: 'Kitchen', imageBytes: Uint8List(0)),
        FloorPlanGeneratorInput(roomType: 'Bedroom', imageBytes: Uint8List(0)),
        FloorPlanGeneratorInput(roomType: 'Living Room', imageBytes: Uint8List(0)),
        FloorPlanGeneratorInput(roomType: 'Bathroom', imageBytes: Uint8List(0)),
      ];
      final rooms = FloorPlanService.generateGridLayout(
        planId: 'plan-1',
        householdId: 'house-1',
        rooms: inputs,
      );

      // The four photographed rooms come first, in input order (any
      // storage cupboard the generator adds follows them).
      expect(rooms.take(4).map((r) => r.roomType).toList(),
          ['Kitchen', 'Bedroom', 'Living Room', 'Bathroom']);
      for (final r in rooms) {
        expect(r.householdId, 'house-1');
        expect(r.x, greaterThanOrEqualTo(0));
        expect(r.y, greaterThanOrEqualTo(0));
        expect(r.x + r.width, lessThanOrEqualTo(kCanvasWidth));
        expect(r.y + r.height, lessThanOrEqualTo(kCanvasHeight));
        // Every photographed room is seeded with its room-type's furniture
        // template (Use Case 4.3.9), editable afterwards; the hallway
        // stays clear.
        if (r.roomType != FloorPlanService.kHallway) expect(r.furniture, isNotEmpty);
      }
    });

    test('empty input produces no rooms', () {
      expect(FloorPlanService.generateGridLayout(
          planId: 'p', householdId: 'h', rooms: []), isEmpty);
    });
  });

  group('Generated layout accuracy', () {
    List<Room> house() => FloorPlanService.generateGridLayout(
          planId: 'p',
          householdId: 'h',
          rooms: [
            for (final t in ['Living Room', 'Kitchen', 'Bedroom', 'Bathroom', 'Bedroom'])
              FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
          ],
        );

    test('rooms are packed so neighbours share walls, without overlapping', () {
      final rooms = house();
      final doors = FloorPlanService.computeDoors(rooms);
      for (final r in rooms) {
        expect(doors.any((d) => d.roomAId == r.roomId || d.roomBId == r.roomId), isTrue,
            reason: '${r.roomType} should touch a neighbour');
      }
      for (var i = 0; i < rooms.length; i++) {
        for (var j = i + 1; j < rooms.length; j++) {
          final a = rooms[i], b = rooms[j];
          final ox = min(a.x + a.width, b.x + b.width) - max(a.x, b.x);
          final oy = min(a.y + a.height, b.y + b.height) - max(a.y, b.y);
          expect(ox <= 0.01 || oy <= 0.01, isTrue);
        }
      }
    });

    test('room sizes are realistic and furniture is to scale inside the room', () {
      for (final r in house()) {
        if (r.roomType != FloorPlanService.kHallway) {
          expect(r.width / kPxPerMeter, inInclusiveRange(1.0, 8.05));
          expect(r.height / kPxPerMeter, inInclusiveRange(1.0, 5.6));
        }
        final rects = r.furniture.map((f) => FloorPlanService.furnitureRect(r, f)).toList();
        for (final q in rects) {
          expect(q.left, greaterThanOrEqualTo(r.x - 0.01));
          expect(q.top, greaterThanOrEqualTo(r.y - 0.01));
          expect(q.left + q.width, lessThanOrEqualTo(r.x + r.width + 0.01));
          expect(q.top + q.height, lessThanOrEqualTo(r.y + r.height + 0.01));
        }
        for (var i = 0; i < rects.length; i++) {
          for (var j = i + 1; j < rects.length; j++) {
            final x = rects[i].intersection(rects[j]);
            expect(x == null || x.width < 1 || x.height < 1, isTrue,
                reason: '${r.roomType}: ${r.furniture[i].icon} overlaps ${r.furniture[j].icon}');
          }
        }
      }
    });

    test('kitchen gets its appliances against a wall', () {
      final kitchen = house().firstWhere((r) => r.roomType == 'Kitchen');
      expect(kitchen.furniture.map((f) => f.icon).toSet(),
          containsAll(['stove', 'kitchen-sink', 'fridge']));
      final stove = kitchen.furniture.firstWhere((f) => f.icon == 'stove');
      final rect = FloorPlanService.furnitureRect(kitchen, stove);
      final toWall = [
        rect.top - kitchen.y,
        kitchen.y + kitchen.height - (rect.top + rect.height),
        rect.left - kitchen.x,
        kitchen.x + kitchen.width - (rect.left + rect.width),
      ].reduce(min);
      expect(toWall, lessThan(0.15 * kPxPerMeter));
    });

    test('doors are placed where furniture does not block them', () {
      final rooms = house();
      final front = FloorPlanService.exteriorDoorFor(rooms);
      expect(front, isNotNull);
      expect(front!.roomBId, isNull);
      final byId = {for (final r in rooms) r.roomId: r};
      for (final d in [...FloorPlanService.computeDoors(rooms), front]) {
        final a = byId[d.roomAId]!;
        final p = FloorPlanService.doorPosition(a, d);
        final n = FloorPlanService.inwardNormal(d.side);
        final probe = Point(p.x + n.x * 0.4 * kPxPerMeter, p.y + n.y * 0.4 * kPxPerMeter);
        final blocked = a.furniture
            .any((f) => FloorPlanService.furnitureRect(a, f).containsPoint(probe));
        expect(blocked, isFalse, reason: 'door on ${a.roomType} ${d.side} is blocked');
      }
    });

    test('outside walls get windows and every door cuts an opening', () {
      final rooms = house();
      final doors = [
        ...FloorPlanService.computeDoors(rooms),
        FloorPlanService.exteriorDoorFor(rooms)!,
      ];
      final walls = FloorPlanService.buildWalls(rooms, doors);
      expect(walls.where((w) => w.exterior), isNotEmpty);
      expect(walls.where((w) => !w.exterior), isNotEmpty);
      final openings = walls.expand((w) => w.openings).toList();
      // One leaf per door (a neighbouring wall may get an extra gap-only cut).
      expect(openings.where((o) => o.isDoor && o.leaf).length, doors.length);
      expect(openings.where((o) => o.isDoor).map((o) => o.doorId).toSet().length, doors.length);
      expect(openings.where((o) => !o.isDoor), isNotEmpty);
    });

    test('a door between rooms that do not quite touch opens both rooms\' walls', () {
      Room r(String id, double x, double y, double w, double h) => Room(
          roomId: id, planId: 'p', householdId: 'h', roomType: id, x: x, y: y, width: w, height: h);
      // Like a real plan: Living Room 4.5 m, a 0.32 m gap, then the Bedroom.
      final rooms = [r('L', 0, 0, 225, 275), r('B', 241, 0, 150, 275)];
      final side = FloorPlanService.facingSide(rooms[0], rooms[1])!;
      final d = Door(doorId: 'd', roomAId: 'L', roomBId: 'B', side: side.side, t: side.t);
      final walls = FloorPlanService.buildWalls(rooms, [d]);
      final along = FloorPlanService.doorPosition(rooms[0], d).y;
      for (final x in [225.0, 241.0]) {
        final wall = walls.firstWhere((w) => w.vertical && (w.edge - x).abs() < 3 &&
            w.from <= along && w.to >= along);
        expect(wall.openings.any((o) => o.isDoor && o.start <= along - 15 && o.end >= along + 15), isTrue,
            reason: 'wall at x=$x still blocks the door');
        expect(wall.openings.where((o) => !o.isDoor).any((o) => o.start < along + 21 && o.end > along - 21), isFalse,
            reason: 'a window was put in the doorway at x=$x');
      }
      expect(walls.expand((w) => w.openings).where((o) => o.isDoor && o.leaf).length, 1);
    });

    test('no wall is left standing in a doorway, even next to a corner', () {
      Room r(String id, double x, double y, double w, double h) => Room(
          roomId: id, planId: 'p', householdId: 'h', roomType: id, x: x, y: y, width: w, height: h);
      final layouts = [
        [r('A', 0, 0, 200, 150), r('B', 200, 0, 150, 150)],
        [r('A', 0, 0, 300, 300), r('B', 300, 0, 200, 180)],
        [r('A', 0, 0, 400, 200), r('B', 0, 200, 250, 200)],
        [r('A', 0, 0, 300, 200), r('B', 100, 200, 300, 200)],
      ];
      for (final rooms in layouts) {
        for (final side in ['left', 'right', 'top', 'bottom']) {
          for (var k = 1; k < 20; k++) {
            for (final toB in [true, false]) {
              final d = Door(doorId: 'd', roomAId: 'A', roomBId: toB ? 'B' : null, side: side, t: k / 20);
              final walls = FloorPlanService.buildWalls(rooms, [d]);
              final p = FloorPlanService.doorPosition(rooms.first, d);
              final along = d.vertical ? p.y : p.x;
              final edge = d.vertical ? p.x : p.y;
              final half = (toB ? kInteriorDoorPx : kExteriorDoorPx) / 2;
              for (final w in walls.where((w) => w.vertical == d.vertical && (w.edge - edge).abs() < 3)) {
                final s = max(w.from, along - half + 2), e = min(w.to, along + half - 2);
                if (e - s < 1) continue;
                expect(w.openings.any((o) => o.isDoor && o.start <= s + 1 && o.end >= e - 1), isTrue,
                    reason: '$side t=${k / 20}: wall ${w.from}-${w.to} still blocks $s-$e');
              }
              expect(walls.expand((w) => w.openings).where((o) => o.isDoor && o.leaf).length, 1);
            }
          }
        }
      }
    });

    test('AI-detected furniture is kept where it was seen, snapped to its wall', () {
      final room = FloorPlanService.generateGridLayout(
        planId: 'p',
        householdId: 'h',
        rooms: [
          FloorPlanGeneratorInput(
            roomType: 'Bedroom',
            imageBytes: Uint8List(0),
            layout: RoomLayoutResult(widthM: 4, depthM: 4, aiDetected: true, furniture: [
              DetectedFurniture(type: 'bed-900', relX: 0.2, relY: 0.4, rotation: 270),
              DetectedFurniture(type: 'wardrobe', relX: 0.7, relY: 0.1, rotation: 0),
            ]),
          ),
        ],
      ).single;
      expect(room.furniture.map((f) => f.icon), ['bed-900', 'wardrobe']);
      expect(room.furnitureSource, 'ai');
      final bed = room.furniture.first;
      expect(bed.rotation, 270);
      final rect = FloorPlanService.furnitureRect(room, bed);
      expect(rect.left - room.x, lessThan(0.1 * kPxPerMeter));
      expect(bed.relY, closeTo(0.4, 0.01));
      expect(room.furniture.last.relX, closeTo(0.7, 0.01));
    });
  });

  group('Furniture detected in room photos', () {
    Room kitchen(List<DetectedFurniture> items) =>
        FloorPlanService.generateGridLayout(planId: 'p', householdId: 'h', rooms: [
          FloorPlanGeneratorInput(
            roomType: 'Kitchen',
            imageBytes: Uint8List(0),
            layout: RoomLayoutResult(widthM: 3, depthM: 2.4, aiDetected: true, furniture: items),
          ),
        ]).single;

    test('a hob on a worktop and wall cabinets above it are all kept, at real size', () {
      final room = kitchen([
        DetectedFurniture(type: 'kitchen-base', relX: 0.5, relY: 0.1, label: 'Worktop',
            widthM: 2.4, depthM: 0.6, heightM: 0.9, imageBox: [0.1, 0.4, 0.9, 0.8]),
        DetectedFurniture(type: 'stove', relX: 0.5, relY: 0.1, label: 'Gas hob',
            widthM: 0.6, depthM: 0.5, heightM: 0.05, elevationM: 0.9,
            imageBox: [0.4, 0.4, 0.6, 0.5]),
        DetectedFurniture(type: 'kitchen-upper', relX: 0.5, relY: 0.06, label: 'Wall cabinets',
            widthM: 2.4, depthM: 0.33, heightM: 0.7, elevationM: 1.5,
            imageBox: [0.1, 0.0, 0.9, 0.3]),
      ]);
      expect(room.furniture.map((f) => f.icon), ['kitchen-base', 'stove', 'kitchen-upper']);
      final base = room.furniture[0], hob = room.furniture[1];
      expect(base.widthM, closeTo(2.4, 0.001));
      expect(base.label, 'Worktop');
      expect(base.detected, isTrue);
      expect(hob.elevationM, closeTo(0.9, 0.001));
      // The hob stays where it was seen: on the worktop, not pushed aside.
      expect(hob.relX, closeTo(0.5, 0.01));
      expect(hob.relY, lessThan(0.25));
    });

    test('items that overlap on the floor are moved aside, never dropped', () {
      final room = kitchen([
        DetectedFurniture(type: 'fridge', relX: 0.2, relY: 0.1),
        DetectedFurniture(type: 'washer', relX: 0.2, relY: 0.1),
      ]);
      expect(room.furniture, hasLength(2));
      final a = FloorPlanService.furnitureRect(room, room.furniture[0]);
      final b = FloorPlanService.furnitureRect(room, room.furniture[1]);
      final overlap = a.intersection(b);
      expect(overlap == null || overlap.width < 1 || overlap.height < 1, isTrue);
    });

    test('rooms without a usable AI reading get the standard layout', () {
      final l = FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
        FloorPlanGeneratorInput(
          roomType: 'Bedroom',
          imageBytes: Uint8List(0),
          layout: RoomLayoutResult(widthM: 3.5, depthM: 3.5, aiDetected: true, furniture: [
            for (final y in [0.15, 0.5, 0.85])
              DetectedFurniture(type: 'wardrobe', relX: 0.9, relY: y, rotation: 90, widthM: 1.0),
          ]),
        ),
        FloorPlanGeneratorInput(
          roomType: 'Bathroom',
          imageBytes: Uint8List(0),
          layout: RoomLayoutResult(widthM: 2, depthM: 2, failure: 'HTTP 503'),
        ),
      ]);
      final bed = l.rooms.firstWhere((r) => r.roomType == 'Bedroom');
      expect(bed.furniture.where((f) => f.icon == 'wardrobe'), hasLength(3));
      expect(bed.furnitureSource, 'ai');
      final bath = l.rooms.firstWhere((r) => r.roomType == 'Bathroom');
      expect(bath.furnitureSource, 'template');
      expect(bath.layoutFailure, 'HTTP 503');
      expect(bath.furniture.map((f) => f.icon), contains('toilet'));
    });

    test('the AI answer is turned into wall-snapped plan positions', () {
      final r = parseRoomLayout({
        'width_m': 3.0,
        'depth_m': 4.0,
        'camera_x': 0.5,
        'objects': [
          {
            'name': 'Fridge', 'type': 'fridge', 'box': [100, 50, 600, 250], //
            'width_m': 0.7, 'depth_m': 0.7, 'height_m': 1.8, 'elevation_m': 0,
            'wall': 'left', 'along': 0.25, 'distance_m': 0, 'facing': 'camera',
          },
          {
            'name': 'Stool', 'type': 'chair', //
            'box': {'x0': 450, 'y0': 500, 'x1': 550, 'y1': 800},
            'width_m': 0.4, 'depth_m': 0.4, 'height_m': 0.6, 'elevation_m': 0,
            'wall': 'none', 'along': 0.5, 'distance_m': 2.0, 'facing': 'camera',
          },
        ],
      });
      expect(r.aiDetected, isTrue);
      final fridge = r.furniture[0], stool = r.furniture[1];
      expect(fridge.rotation, 270);
      expect(fridge.relX * 3.0, closeTo(0.35, 0.01));
      expect(fridge.relY, closeTo(0.25, 0.01));
      // Gemini's [ymin, xmin, ymax, xmax] becomes [x0, y0, x1, y1].
      expect(fridge.imageBox, [0.05, 0.1, 0.25, 0.6]);
      // Straight ahead of a camera in the middle, 2 m in.
      expect(stool.relX, closeTo(0.5, 0.01));
      expect(stool.relY * 4.0, closeTo(2.0, 0.01));
      expect(stool.againstWall, isFalse);
    });

    test('worktops are drawn first and wall cabinets last', () {
      FurniturePlacement p(String t) =>
          FurniturePlacement(furnitureId: t, icon: t, relX: 0.5, relY: 0.5);
      expect(furnitureDrawOrder([p('kitchen-upper'), p('stove'), p('kitchen-base')])
          .map((f) => f.icon), ['kitchen-base', 'stove', 'kitchen-upper']);
    });
  });

  group('Realistic floor plan zoning', () {
    ({List<Room> rooms, List<Door> doors}) layout(List<String> types,
            {Map<String, RoomLayoutResult> ai = const {}}) =>
        FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
          for (final t in types)
            FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0), layout: ai[t]),
        ]);
    double area(Room r) => (r.width / kPxPerMeter) * (r.height / kPxPerMeter);
    bool joined(List<Door> doors, Room a, Room b) => doors.any((d) =>
        (d.roomAId == a.roomId && d.roomBId == b.roomId) ||
        (d.roomAId == b.roomId && d.roomBId == a.roomId));
    Room room(List<Room> rooms, String type) => rooms.firstWhere((r) => r.roomType == type);

    test('bathroom stays a realistic size even when its photo says otherwise', () {
      // The case from the bug report: a lone bathroom used to be stretched
      // across the whole house (30 m2), and AI estimates were trusted as-is.
      final l = layout(['Bedroom', 'Kitchen', 'Living Room', 'Bathroom'],
          ai: {'Bathroom': RoomLayoutResult(widthM: 11, depthM: 6)});
      final bath = room(l.rooms, 'Bathroom');
      expect(bath.width / kPxPerMeter, lessThanOrEqualTo(2.81));
      expect(area(bath), lessThan(13));
      for (final t in ['Bedroom', 'Kitchen']) {
        expect(area(room(l.rooms, t)), lessThan(23), reason: '$t is too big');
      }
    });

    test('usual apartment: bathroom right of the bedroom, living room below, kitchen right of it', () {
      final l = layout(['Bedroom', 'Kitchen', 'Living Room', 'Bathroom']);
      final bed = room(l.rooms, 'Bedroom');
      final bath = room(l.rooms, 'Bathroom');
      final living = room(l.rooms, 'Living Room');
      final kitchen = room(l.rooms, 'Kitchen');
      expect(l.rooms.any((r) => r.roomType == FloorPlanService.kHallway), isFalse);

      expect(bath.y, closeTo(bed.y, 0.5));
      expect(bath.x, closeTo(bed.x + bed.width, 0.5));
      expect(living.y, closeTo(bed.y + bed.height, 0.5));
      expect(living.x, closeTo(bed.x, 0.5));
      expect(kitchen.y, closeTo(living.y, 0.5));
      expect(kitchen.x, closeTo(living.x + living.width, 0.5));

      // Bedroom, bathroom and kitchen open into the living room; the front
      // door is the living room's; no bathroom/bedroom door into the kitchen.
      expect(joined(l.doors, bed, living), isTrue);
      expect(joined(l.doors, bath, living), isTrue);
      expect(joined(l.doors, kitchen, living), isTrue);
      expect(joined(l.doors, bath, kitchen), isFalse);
      expect(joined(l.doors, bed, kitchen), isFalse);
      expect(l.doors.where((d) => d.roomBId == null).single.roomAId, living.roomId);
    });

    test('two bedrooms share the bathroom between them, all opening into the living room', () {
      final l = layout(['Living Room', 'Kitchen', 'Bedroom', 'Bedroom', 'Bathroom']);
      final living = room(l.rooms, 'Living Room');
      final back = l.rooms.where((r) => r.y + r.height <= living.y + 0.5).toList()
        ..sort((a, b) => a.x.compareTo(b.x));
      expect(back.map((r) => r.roomType).take(3), ['Bedroom', 'Bathroom', 'Bedroom']);
      for (final r in back.where((r) => r.roomType != FloorPlanService.kStorage)) {
        expect(joined(l.doors, r, living), isTrue, reason: '${r.roomType} opens into the living room');
      }
    });

    test('every room can be reached through a door', () {
      for (final types in [
        ['Bedroom', 'Kitchen', 'Living Room', 'Bathroom'],
        ['Living Room', 'Kitchen', 'Bedroom', 'Bedroom', 'Bathroom', 'Other'],
        ['Bedroom', 'Bedroom', 'Bedroom', 'Bathroom', 'Kitchen', 'Living Room'],
      ]) {
        final l = layout(types);
        for (final r in l.rooms) {
          expect(l.doors.any((d) => d.roomAId == r.roomId || d.roomBId == r.roomId), isTrue,
              reason: '${r.roomType} in $types has no door');
        }
      }
    });

    test('bigger homes get a hallway for the private rooms', () {
      final l = layout(['Bedroom', 'Bedroom', 'Bedroom', 'Bathroom', 'Kitchen', 'Living Room']);
      final hall = room(l.rooms, FloorPlanService.kHallway);
      const private = {'Bedroom', 'Bathroom', 'Living Room'};
      for (final r in l.rooms.where((r) => private.contains(r.roomType))) {
        expect(joined(l.doors, r, hall), isTrue, reason: '${r.roomType} has a hallway door');
      }
      final kitchen = room(l.rooms, 'Kitchen');
      for (final r in l.rooms.where((r) => r.roomType == 'Bedroom' || r.roomType == 'Bathroom')) {
        expect(joined(l.doors, r, kitchen), isFalse);
      }
      expect(joined(l.doors, kitchen, room(l.rooms, 'Living Room')), isTrue);
      expect(l.doors.firstWhere((d) => d.roomBId == null).roomAId, hall.roomId);
    });

    test('a full family home is arranged the way people live in one', () {
      final l = layout([
        'Foyer', 'Dining Area', 'Laundry Yard', 'Kids Bedroom', 'Living Room',
        'Kitchen', 'Master Bedroom', 'Study', 'Bathroom',
      ]);
      Room r(String name) => room(l.rooms, name);
      final hall = r(FloorPlanService.kHallway);
      // In through the foyer, with the living room beside it.
      final outside = l.doors.where((d) => d.roomBId == null).toList();
      expect(outside.first.roomAId, r('Foyer').roomId);
      // ... and out at the back through the laundry.
      expect(outside.skip(1).single.roomAId, r('Laundry Yard').roomId);
      expect(joined(l.doors, r('Living Room'), r('Foyer')), isTrue);
      expect(joined(l.doors, hall, r('Foyer')), isTrue);
      // Living -> dining -> kitchen -> laundry.
      expect(joined(l.doors, r('Dining Area'), r('Living Room')), isTrue);
      expect(joined(l.doors, r('Kitchen'), r('Dining Area')), isTrue);
      expect(joined(l.doors, r('Laundry Yard'), r('Kitchen')), isTrue);
      expect(joined(l.doors, r('Laundry Yard'), hall), isFalse);
      // Bedrooms and bathroom off the hallway; the master furthest back.
      for (final name in ['Master Bedroom', 'Kids Bedroom', 'Bathroom']) {
        expect(joined(l.doors, r(name), hall), isTrue, reason: name);
      }
      expect(r('Master Bedroom').y, lessThan(r('Kids Bedroom').y));
      // Wet rooms and the foyer are smaller than the living room, and the
      // hallway is short for the size of the house.
      double area(Room x) => x.width * x.height;
      for (final name in ['Bathroom', 'Foyer', 'Laundry Yard']) {
        expect(area(r(name)), lessThan(area(r('Living Room')) * 0.5), reason: name);
      }
      expect(area(hall), lessThan(l.rooms.fold<double>(0, (s, x) => s + area(x)) * 0.12));
    });

    test('the footprint is one clean rectangle', () {
      for (final types in [
        ['Bedroom', 'Kitchen', 'Living Room', 'Bathroom'],
        ['Bedroom', 'Bedroom', 'Bedroom', 'Bathroom', 'Kitchen', 'Living Room'],
        ['Foyer', 'Bedroom', 'Bathroom', 'Kitchen', 'Living Room'],
        ['Foyer', 'Living Room', 'Dining', 'Kitchen', 'Laundry', 'Bedroom', 'Study', 'Bathroom'],
      ]) {
        final rooms = layout(types).rooms;
        final w = rooms.map((r) => r.x + r.width).reduce(max) - rooms.map((r) => r.x).reduce(min);
        final h = rooms.map((r) => r.y + r.height).reduce(max) - rooms.map((r) => r.y).reduce(min);
        final total = rooms.fold<double>(0, (s, r) => s + r.width * r.height);
        expect(total, closeTo(w * h, w * h * 0.001), reason: '$types leaves gaps');
      }
    });

    test('escape routes go through doors, not through walls', () {
      final l = layout(['Bedroom', 'Kitchen', 'Living Room', 'Bathroom']);
      final living = room(l.rooms, 'Living Room');
      final routes = EscapeRouteService.allRoutesToExit(l.rooms, living.roomId, doors: l.doors);
      final bed = room(l.rooms, 'Bedroom');
      final bath = room(l.rooms, 'Bathroom');
      expect(routes[bed.roomId], [bed.roomId, living.roomId]);
      expect(routes[bath.roomId], [bath.roomId, living.roomId]);
    });
  });

  group('Hazard markers', () {
    Room kitchen() => FloorPlanService.generateGridLayout(
          planId: 'p',
          householdId: 'h',
          rooms: [FloorPlanGeneratorInput(roomType: 'Kitchen', imageBytes: Uint8List(0))],
        ).single;

    Hazard hazard(String id, String? anchor, {bool manual = false}) => Hazard(
          hazardId: id,
          inspectionId: 'i',
          householdId: 'h',
          type: 't',
          severity: HazardSeverity.high,
          description: '',
          recommendation: '',
          relX: 0.9,
          relY: 0.9,
          anchor: anchor,
          manuallyPlaced: manual,
        );

    test('are pinned on the object the AI found them next to', () {
      final room = kitchen();
      final stove = room.furniture.firstWhere((f) => f.icon == 'stove');
      final p = FloorPlanService.resolveHazardPositions(
          room, const [], [hazard('a', 'stove')])['a']!;
      final rect = FloorPlanService.furnitureRect(room, stove);
      expect(rect.containsPoint(Point(room.x + p.x * room.width, room.y + p.y * room.height)),
          isTrue);
    });

    test('follow their object when it is moved', () {
      final room = kitchen();
      final stove = room.furniture.firstWhere((f) => f.icon == 'stove');
      final before = FloorPlanService.resolveHazardPositions(
          room, const [], [hazard('a', 'stove')])['a']!;
      stove.relX += 0.2;
      final after = FloorPlanService.resolveHazardPositions(
          room, const [], [hazard('a', 'stove')])['a']!;
      expect(after.x - before.x, closeTo(0.2, 0.001));
    });

    test('several on one object are spread out; hand-placed ones stay put', () {
      final pos = FloorPlanService.resolveHazardPositions(kitchen(), const [],
          [hazard('a', 'stove'), hazard('b', 'stove'), hazard('c', 'stove', manual: true)]);
      expect(pos['a'], isNot(equals(pos['b'])));
      expect(pos['c'], (x: 0.9, y: 0.9));
    });

    test('fall back to the photo position when the object is missing', () {
      final pos = FloorPlanService.resolveHazardPositions(
          kitchen(), const [], [hazard('a', 'bathtub')]);
      expect(pos['a'], (x: 0.9, y: 0.9));
    });

    test('old saved furniture keys still resolve to catalog sizes', () {
      expect(furnitureDef('bed').type, 'bed-1600');
      expect(furnitureDef('sink').type, 'kitchen-sink');
    });
  });

  group('FloorPlanService.computeDoors', () {
    test('seeds a door only between rooms that share a wall, not a corner',
        () {
      // Same 2x2 grid as EscapeRouteService's buildHouse() below: Bedroom
      // and Living Room only touch at a corner and must not get a door.
      final rooms = [
        Room(roomId: 'bedroom', planId: 'p', householdId: 'h',
            roomType: 'Bedroom', x: 0, y: 0, width: 200, height: 150),
        Room(roomId: 'kitchen', planId: 'p', householdId: 'h',
            roomType: 'Kitchen', x: 200, y: 0, width: 200, height: 150),
        Room(roomId: 'bathroom', planId: 'p', householdId: 'h',
            roomType: 'Bathroom', x: 0, y: 150, width: 200, height: 150),
        Room(roomId: 'living', planId: 'p', householdId: 'h',
            roomType: 'Living Room', x: 200, y: 150, width: 200, height: 150),
      ];
      final doors = FloorPlanService.computeDoors(rooms);
      // Dart's Set doesn't give content equality via == by default, so
      // compare a canonical "a|b" string per pair instead of nested Sets.
      String pairKey(String? a, String? b) =>
          ([a ?? '', b ?? '']..sort()).join('|');
      final pairs = doors.map((d) => pairKey(d.roomAId, d.roomBId)).toSet();

      expect(pairs, contains(pairKey('bedroom', 'kitchen')));
      expect(pairs, contains(pairKey('bedroom', 'bathroom')));
      expect(pairs, contains(pairKey('kitchen', 'living')));
      expect(pairs, contains(pairKey('bathroom', 'living')));
      expect(pairs, isNot(contains(pairKey('bedroom', 'living'))));
      expect(pairs, isNot(contains(pairKey('kitchen', 'bathroom'))));
    });

    test('a single room has no doors', () {
      final rooms = [
        Room(roomId: 'r1', planId: 'p', householdId: 'h',
            roomType: 'Bedroom', x: 0, y: 0, width: 200, height: 150),
      ];
      expect(FloorPlanService.computeDoors(rooms), isEmpty);
    });
  });

  group('FloorPlanService.doorPosition', () {
    test('stays glued to the wall after the room is dragged/resized', () {
      // Regression test: an earlier version stored a door's canvas x/y at
      // generation time, so moving or resizing the room afterwards left
      // the door's drawn position behind on the old wall location.
      var room = Room(roomId: 'bedroom', planId: 'p', householdId: 'h',
          roomType: 'Bedroom', x: 0, y: 0, width: 200, height: 150);
      final door = Door(doorId: 'd1', roomAId: 'bedroom', side: 'right', t: 0.5);

      final before = FloorPlanService.doorPosition(room, door);
      expect(before.x, 200); // room's right edge
      expect(before.y, 75); // halfway down its height

      room = Room(roomId: 'bedroom', planId: 'p', householdId: 'h',
          roomType: 'Bedroom', x: 300, y: 50, width: 400, height: 240);
      final after = FloorPlanService.doorPosition(room, door);
      expect(after.x, 700); // still the (moved/resized) room's right edge
      expect(after.y, 170); // still halfway down its (new) height
    });
  });

  group('FloorPlanService.clampToCanvas', () {
    test('pulls an out-of-bounds room back onto the canvas', () {
      final room = Room(
        roomId: 'r1',
        planId: 'p1',
        householdId: 'h1',
        roomType: 'Kitchen',
        width: 200,
        height: 150,
        x: kCanvasWidth + 500,
        y: -300,
      );
      final clamped = FloorPlanService.clampToCanvas(room);
      expect(clamped.x + clamped.width, lessThanOrEqualTo(kCanvasWidth));
      expect(clamped.y, greaterThanOrEqualTo(0));
    });
  });

  group('EscapeRouteService', () {
    // A simple 2x2 grid of touching rooms:
    // [Bedroom ][Kitchen ]
    // [Bathroom][LivingRm]  <- Living Room nearest the canvas edge (exit)
    List<Room> buildHouse() => [
          Room(roomId: 'bedroom', planId: 'p', householdId: 'h',
              roomType: 'Bedroom', x: 0, y: 0, width: 200, height: 150),
          Room(roomId: 'kitchen', planId: 'p', householdId: 'h',
              roomType: 'Kitchen', x: 200, y: 0, width: 200, height: 150),
          Room(roomId: 'bathroom', planId: 'p', householdId: 'h',
              roomType: 'Bathroom', x: 0, y: 150, width: 200, height: 150),
          Room(roomId: 'living', planId: 'p', householdId: 'h',
              roomType: 'Living Room', x: 200, y: 150, width: 200, height: 150),
        ];

    test('pickDefaultExit returns a room touching the canvas boundary', () {
      final rooms = buildHouse();
      final exitId = EscapeRouteService.pickDefaultExit(rooms);
      expect(rooms.map((r) => r.roomId), contains(exitId));
    });

    test('every room has a path to the exit room', () {
      final rooms = buildHouse();
      final routes = EscapeRouteService.allRoutesToExit(rooms, 'living');

      expect(routes.keys.toSet(), rooms.map((r) => r.roomId).toSet());
      for (final entry in routes.entries) {
        expect(entry.value.last, 'living',
            reason: '${entry.key}\'s route must end at the exit room');
        expect(entry.value.first, entry.key);
      }
    });

    test('the exit room routes trivially to itself', () {
      final rooms = buildHouse();
      final routes = EscapeRouteService.allRoutesToExit(rooms, 'living');
      expect(routes['living'], ['living']);
    });

    test('primaryRoute picks the longest path to the exit', () {
      final rooms = buildHouse();
      final primary = EscapeRouteService.primaryRoute(rooms, 'living');
      // Bedroom (diagonally opposite the exit) must take 2+ hops.
      expect(primary.length, greaterThanOrEqualTo(2));
      expect(primary.last, 'living');
    });

    test('a lone disconnected room is still linked to its nearest neighbour',
        () {
      final rooms = [
        ...buildHouse(),
        Room(roomId: 'attic', planId: 'p', householdId: 'h',
            roomType: 'Other', x: 900, y: 900, width: 60, height: 60),
      ];
      final routes = EscapeRouteService.allRoutesToExit(rooms, 'living');
      expect(routes.containsKey('attic'), isTrue);
      expect(routes['attic']!.last, 'living');
    });
  });

  group('Escape routes are the shortest walk', () {
    Room box(String id, double x, double y, double w, double h,
            [List<FurniturePlacement> furniture = const []]) =>
        Room(roomId: id, planId: 'p', householdId: 'h', roomType: id,
            x: x, y: y, width: w, height: h, furniture: [...furniture]);
    Door door(String a, String? b, String side, double t) =>
        Door(doorId: '$a-$b-$side-$t', roomAId: a, roomBId: b, side: side, t: t);

    test('a short way through more rooms beats a long way through fewer', () {
      // From A: through the long room L (2 rooms, a big detour), or through
      // the small rooms S and T (3 rooms, straight on).
      final rooms = [
        box('A', 0, 0, 200, 200),
        box('L', 0, 200, 200, 800),
        box('S', 200, 0, 200, 200),
        box('T', 400, 0, 200, 200),
        box('X', 200, 200, 400, 800),
      ];
      final doors = [
        door('A', 'L', 'bottom', .5), door('L', 'X', 'right', .95),
        door('A', 'S', 'right', .5), door('S', 'T', 'right', .5), door('T', 'X', 'bottom', .5),
        door('X', null, 'right', .05),
      ];
      final routes = EscapeRouteService.allRoutesToExit(rooms, 'X', doors: doors);
      expect(routes['A'], ['A', 'S', 'T', 'X']);
      // With T on fire the long way is the only one left.
      expect(EscapeRouteService.allRoutesToExit(rooms, 'X', doors: doors, blocked: {'T'})['A'],
          ['A', 'L', 'X']);
    });

    test('the nearer of two doors to the same room is used', () {
      final rooms = [box('A', 0, 0, 600, 200), box('X', 0, 200, 600, 200)];
      final doors = [
        door('A', 'X', 'bottom', .1), door('A', 'X', 'bottom', .6), door('X', null, 'bottom', .7),
      ];
      final g = FloorPlanService.routeGeometry(
          rooms, doors, EscapeRouteService.allRoutesToExit(rooms, 'X', doors: doors));
      expect(g.paths.first.any((p) => (p.x - 360).abs() < 1 && (p.y - 200).abs() < 1), isTrue);
    });

    test('every outside door is an exit, and each room uses the nearest one', () {
      final rooms = [box('F', 0, 0, 200, 200), box('M', 0, 200, 200, 400), box('N', 0, 600, 200, 100),
        box('B', 0, 700, 200, 200)];
      final doors = [
        door('F', null, 'top', .5), door('F', 'M', 'bottom', .5), door('M', 'N', 'bottom', .5),
        door('N', 'B', 'bottom', .5), door('B', null, 'bottom', .5),
      ];
      Map<String, List<String>> plan([Set<String> fire = const {}]) =>
          EscapeRouteService.allRoutesToExit(rooms, 'F', doors: doors, blocked: fire);
      expect(plan(), {'F': ['F'], 'M': ['M', 'F'], 'N': ['N', 'B'], 'B': ['B']});
      // Fire at the front door: the back door takes over.
      expect(plan({'F'}), {'M': ['M', 'N', 'B'], 'N': ['N', 'B'], 'B': ['B']});
      // Fire at the back: everyone else leaves by the front.
      expect(plan({'B'}), {'F': ['F'], 'M': ['M', 'F'], 'N': ['N', 'M', 'F']});
      expect(plan({'F', 'B'}), isEmpty);
      final g = FloorPlanService.routeGeometry(rooms, doors, plan());
      expect(g.exits.length, 2);
      expect(g.paths.length, 4);
      expect(g.paths.every((p) => g.exits.contains(p.last)), isTrue);
    });

    test('a small home has a front door however full its rooms are', () {
      // rotation: the wall its back is against (0 top, 90 right, 180 bottom, 270 left).
      DetectedFurniture item(String type, double x, double y, int rotation, double w, double d,
              {bool wall = true}) =>
          DetectedFurniture(type: type, relX: x, relY: y, rotation: rotation, againstWall: wall,
              widthM: w, depthM: d, imageBox: const [0, 0, 1, 1]);
      final rug = [
        item('sofa', .5, .05, 0, 2.2, .9),
        item('tv-stand', .5, .95, 180, 1.8, .4),
        item('rug', .5, .5, 0, 2.9, 3.3, wall: false),
      ];
      final packed = [
        for (var a = .15; a < 1; a += .23)
          for (final (x, y, turn) in [(a, .05, 0), (.95, a, 90), (a, .95, 180), (.05, a, 270)])
            item('wardrobe', x, y, turn, 1.0, .6),
      ];
      for (final furniture in [rug, packed]) {
        for (final types in [
          ['Living Room', 'Bedroom'],
          ['Living Room'],
          ['Living Room', 'Bedroom', 'Kitchen', 'Bathroom'],
        ]) {
          final home = FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
            for (final t in types)
              FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0),
                  layout: RoomLayoutResult(
                      widthM: 4.8, depthM: 5.2, aiDetected: true, furniture: furniture)),
          ]);
          final what = '$types with ${furniture.length} items each';
          final front = home.doors.where((d) => d.roomBId == null).toList();
          expect(front, isNotEmpty, reason: '$what has no front door');
          final room = home.rooms.firstWhere((r) => r.roomId == front.first.roomAId);
          final p = FloorPlanService.doorPosition(room, front.first);
          final n = FloorPlanService.inwardNormal(front.first.side);
          final inside = Point(p.x + n.x * 25, p.y + n.y * 25);
          expect(room.furniture, isNotEmpty);
          for (final f in room.furniture.where((f) => f.icon != 'rug')) {
            expect(FloorPlanService.furnitureRect(room, f).containsPoint(inside), isFalse,
                reason: '${f.icon} stands in the front door of $what');
          }
          final routes =
              EscapeRouteService.allRoutesToExit(home.rooms, room.roomId, doors: home.doors);
          expect(routes.length, home.rooms.length, reason: 'everyone gets out of $what');
        }
      }
    });

    test('the back door is there however full the laundry photo is', () {
      final home = FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
        for (final t in ['Foyer', 'Living Room', 'Kitchen', 'Bedroom', 'Bathroom'])
          FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
        FloorPlanGeneratorInput(
          roomType: 'Laundry Yard',
          imageBytes: Uint8List(0),
          layout: RoomLayoutResult(widthM: 2.8, depthM: 3, aiDetected: true, furniture: [
            for (var x = .1; x < 1; x += .2)
              for (final y in [.1, .9])
                DetectedFurniture(type: 'washing-machine', relX: x, relY: y, rotation: 0,
                    againstWall: true),
          ]),
        ),
      ]);
      final laundry = home.rooms.firstWhere((r) => r.roomType == 'Laundry Yard');
      final back = home.doors.singleWhere((d) => d.roomBId == null && d.roomAId == laundry.roomId);
      final p = FloorPlanService.doorPosition(laundry, back);
      final inside = Point(
          p.x + FloorPlanService.inwardNormal(back.side).x * 25,
          p.y + FloorPlanService.inwardNormal(back.side).y * 25);
      expect(laundry.furniture, isNotEmpty);
      for (final f in laundry.furniture) {
        expect(FloorPlanService.furnitureRect(laundry, f).containsPoint(inside), isFalse,
            reason: '${f.icon} stands in the back door');
      }
    });

    test('in a full home, fire on the usual way sends rooms out at the back', () {
      final home = FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
        for (final t in ['Foyer', 'Dining Area', 'Laundry Yard', 'Kids Bedroom', 'Living Room',
          'Kitchen', 'Master Bedroom', 'Study', 'Bathroom'])
          FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
      ]);
      final id = {for (final r in home.rooms) r.roomType: r.roomId};
      Map<String, List<String>> plan(Set<String> fire) => EscapeRouteService.allRoutesToExit(
          home.rooms, id['Foyer']!, doors: home.doors, blocked: {for (final f in fire) id[f]!});
      // Fire in the foyer: everyone not cut off by it leaves by the back door.
      final front = plan({'Foyer'});
      expect(front[id['Living Room']], [for (final r in ['Living Room', 'Dining Area', 'Kitchen', 'Laundry Yard']) id[r]]);
      expect(front[id['Master Bedroom']]!.last, id['Laundry Yard']);
      expect(front.containsKey(id['Study']), isFalse); // its only door is in the fire
      // Fire in the kitchen: the laundry still has its own door, the rest the front.
      final kitchen = plan({'Kitchen'});
      expect(kitchen[id['Laundry Yard']], [id['Laundry Yard']]);
      expect(kitchen[id['Dining Area']]!.last, id['Foyer']);
      // No route ever enters a burning room.
      for (final fire in id.keys) {
        for (final route in plan({fire}).values) {
          expect(route.contains(id[fire]), isFalse);
        }
      }
    });

    test('the dining area leaves by the hallway, not through the living room', () {
      final home = FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
        for (final t in ['Foyer', 'Dining Area', 'Laundry Yard', 'Kids Bedroom', 'Living Room',
          'Kitchen', 'Master Bedroom', 'Study', 'Bathroom'])
          FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
      ]);
      final name = {for (final r in home.rooms) r.roomId: r.roomType};
      final id = {for (final r in home.rooms) r.roomType: r.roomId};
      // As if the home had no back door: everyone leaves by the front.
      final doors = [
        for (final d in home.doors)
          if (d.roomBId != null || d.roomAId == id['Foyer']) d,
      ];
      final routes = EscapeRouteService.allRoutesToExit(home.rooms, id['Foyer']!, doors: doors);
      expect(routes.length, home.rooms.length);
      List<String?> of(String r) => routes[id[r]]!.map((x) => name[x]).toList();
      expect(of('Dining Area'), ['Dining Area', 'Hallway', 'Foyer']);
      expect(of('Laundry Yard'), ['Laundry Yard', 'Kitchen', 'Dining Area', 'Hallway', 'Foyer']);
      expect(of('Living Room'), ['Living Room', 'Foyer']);

      // No drawn route walks over furniture standing on the floor.
      final g = FloorPlanService.routeGeometry(home.rooms, doors, routes);
      for (final path in g.paths) {
        for (var i = 1; i < path.length; i++) {
          for (var k = 0; k <= 40; k++) {
            final x = path[i - 1].x + (path[i].x - path[i - 1].x) * k / 40;
            final y = path[i - 1].y + (path[i].y - path[i - 1].y) * k / 40;
            for (final r in home.rooms) {
              for (final f in r.furniture) {
                if (f.icon == 'rug' || furnitureElevationM(f) >= 1.9) continue;
                expect(FloorPlanService.furnitureRect(r, f).containsPoint(Point(x, y)), isFalse,
                    reason: 'route over the ${f.icon} in ${r.roomType}');
              }
            }
          }
        }
      }
    });

    test('a room packed with furniture still shows a way out', () {
      final rooms = [
        box('A', 0, 0, 200, 200, [
          FurniturePlacement(furnitureId: 'f', icon: 'bed-1600', relX: .5, relY: .5,
              widthM: 3.9, depthM: 1.5),
        ]),
        box('X', 0, 200, 200, 200),
      ];
      final doors = [door('A', 'X', 'bottom', .5), door('X', null, 'bottom', .5)];
      expect(EscapeRouteService.allRoutesToExit(rooms, 'X', doors: doors)['A'], ['A', 'X']);
    });
  });

  test('a home with custom room names is laid out in full', () {
    // Names the user typed, as they come from "From inspections".
    const names = [
      'Foyer', 'Dining Area', 'Laundry Yard', 'Kids Bedroom', 'Living Room',
      'Kitchen', 'Master Bedroom', 'Study', 'Bathroom',
    ];
    final rnd = Random(1);
    for (var n = 1; n <= names.length; n++) {
      for (var k = 0; k < 40; k++) {
        final chosen = ([...names]..shuffle(rnd)).take(n).toList();
        final home = FloorPlanService.generateLayout(planId: 'p', householdId: 'h', rooms: [
          for (final t in chosen)
            FloorPlanGeneratorInput(
                roomType: t,
                imageBytes: Uint8List(1),
                layout: RoomLayoutResult(
                    widthM: 1.5 + rnd.nextDouble() * 5, depthM: 1.5 + rnd.nextDouble() * 4)),
        ]);
        // Every room is there, under its own name and with its photo.
        expect(home.rooms.take(n).map((r) => r.roomType), chosen);
        expect(home.rooms.take(n).every((r) => r.photoBase64 != null), isTrue);
        // Every room can be walked to from the front door.
        final reached = {home.doors.firstWhere((d) => d.roomBId == null).roomAId};
        for (var again = true; again;) {
          again = false;
          for (final d in home.doors.where((d) => d.roomBId != null)) {
            if (reached.contains(d.roomAId) != reached.contains(d.roomBId)) {
              reached.addAll([d.roomAId, d.roomBId!]);
              again = true;
            }
          }
        }
        expect(home.rooms.where((r) => !reached.contains(r.roomId)).map((r) => r.roomType), isEmpty,
            reason: 'in $chosen');
        for (final a in home.rooms) {
          if (home.rooms.length > 1) {
            expect(home.doors.any((d) => d.roomAId == a.roomId || d.roomBId == a.roomId), isTrue,
                reason: '${a.roomType} has no door in $chosen');
          }
          for (final b in home.rooms) {
            if (identical(a, b)) continue;
            final overlapX = min(a.x + a.width, b.x + b.width) - max(a.x, b.x);
            final overlapY = min(a.y + a.height, b.y + b.height) - max(a.y, b.y);
            expect(overlapX > 1 && overlapY > 1, isFalse,
                reason: '${a.roomType} overlaps ${b.roomType} in $chosen');
          }
        }
      }
    }
  });
}
