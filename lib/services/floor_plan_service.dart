// AI Floor Plan generator (Section 2.3 / Use Case 4.3.8).
//
// The report's flow is: the homeowner supplies photographs or a short
// video per room, the AI Engine infers room boundaries, and the system
// lays the identified rooms out as an editable 2D floor plan. For each
// room photo the AI vision backend (AIVisionService.analyseRoomLayout)
// estimates the room's floor size and detects the furniture in it with
// its position on a top-down plan of that room; this service then packs
// the rooms together so neighbouring rooms share walls (like a real
// house), places each detected item to scale against the right wall,
// seeds doors where they don't collide with furniture, and adds a front
// door and windows on the outside walls.
//
// Everything lives in one canvas coordinate system (Room.x/y/width/
// height, see the ERD, Section 4.5) at [kPxPerMeter] canvas units per
// metre, which is what lets the 2D plan, the 3D view and the area labels
// all agree. The result is still a fully editable FloorPlan: every room,
// door, furniture item and hazard marker can be moved afterwards (Use
// Case 4.3.9).

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../models/models.dart';
import 'ai_vision_service.dart';
import 'escape_route_service.dart';
import 'furniture_catalog.dart';

/// Logical size of the floor-plan canvas (32 m x 22 m). Screens render
/// this scaled to fit the available space.
const double kCanvasWidth = 1600;
const double kCanvasHeight = 1100;

/// Canvas units per metre.
const double kPxPerMeter = 50;

/// Wall thicknesses in canvas units.
const double kExteriorWallPx = 0.3 * kPxPerMeter;
const double kInteriorWallPx = 0.12 * kPxPerMeter;

/// Door leaf widths in canvas units.
const double kInteriorDoorPx = 0.85 * kPxPerMeter;
const double kExteriorDoorPx = 1.0 * kPxPerMeter;

typedef PlanPoint = ({double x, double y});

class FloorPlanGeneratorInput {
  final String roomType;
  final Uint8List imageBytes;

  /// What the AI read from the photo (room size + detected furniture).
  /// Null means "not analysed" and the room gets typical dimensions and
  /// the standard furniture layout for its type.
  final RoomLayoutResult? layout;

  FloorPlanGeneratorInput({
    required this.roomType,
    required this.imageBytes,
    this.layout,
  });
}

/// One opening (door or window) cut into a [WallSegment], measured along
/// the segment's axis in canvas units.
class WallOpening {
  final double start;
  final double end;
  final bool isDoor;
  final bool exterior;
  final String? doorId;

  /// Unit vector (canvas axes) pointing into the room the door leaf
  /// swings into.
  final PlanPoint swing;

  /// False for the extra cut a door makes in a neighbouring wall piece
  /// that reaches into its doorway: that piece only gets the gap, so the
  /// door leaf is drawn once, in the wall the door belongs to.
  final bool leaf;

  const WallOpening({
    required this.start,
    required this.end,
    required this.isDoor,
    this.exterior = false,
    this.doorId,
    this.swing = (x: 0, y: 0),
    this.leaf = true,
  });
}

/// A straight piece of wall on the plan. [a]/[b] are the wall's centre
/// line; [edge] is the coordinate of the room edge it belongs to (x for
/// vertical walls, y for horizontal ones). Exterior walls sit entirely
/// outside the room rectangle so they never cover furniture placed
/// against them; interior walls are centred on the shared edge.
class WallSegment {
  final PlanPoint a;
  final PlanPoint b;
  final bool exterior;
  final bool vertical;
  final double thickness;
  final double edge;
  final String roomId;
  final List<WallOpening> openings;

  WallSegment({
    required this.a,
    required this.b,
    required this.exterior,
    required this.vertical,
    required this.thickness,
    required this.edge,
    required this.roomId,
    List<WallOpening>? openings,
  }) : openings = openings ?? [];

  double get from => vertical ? a.y : a.x;
  double get to => vertical ? b.y : b.x;
  double get length => to - from;
}

/// Escape-route geometry shared by the 2D and 3D views.
class EscapeRouteGeometry {
  /// One line per room: from the room, through the doorways, to a point
  /// outside the house.
  final List<List<PlanPoint>> paths;

  /// Points just outside every usable way out.
  final List<PlanPoint> exits;
  const EscapeRouteGeometry(this.paths, this.exits);
}

class FloorPlanService {
  static const _uuid = Uuid();

  // ------------------------------------------------------------ layout
  /// Room types the generator adds itself (not from photos).
  static const kHallway = 'Hallway';
  static const kStorage = 'Storage';

  /// Realistic size range per room type, in metres: width along the row
  /// of rooms, depth away from the hallway. AI size estimates and the
  /// stretching needed to square the house off are both kept inside it,
  /// so a bathroom can never become a 30 m² hall.
  static const Map<String, ({double minW, double maxW, double minD, double maxD})> _limits = {
    'Living Room': (minW: 3.6, maxW: 7.0, minD: 3.4, maxD: 5.5),
    'Kitchen': (minW: 2.4, maxW: 4.8, minD: 2.4, maxD: 4.5),
    'Bedroom': (minW: 2.8, maxW: 5.0, minD: 2.8, maxD: 4.5),
    'Bathroom': (minW: 1.6, maxW: 2.8, minD: 1.8, maxD: 4.5),
    'Other': (minW: 2.4, maxW: 5.0, minD: 2.4, maxD: 4.5),
    kStorage: (minW: 1.0, maxW: 3.0, minD: 1.0, maxD: 4.5),
  };

  static ({double minW, double maxW, double minD, double maxD}) _limitsFor(String type) =>
      _limits[type] ?? _limits['Other']!;

  /// Which of the five standard room types a (possibly user-typed) room name
  /// belongs to, so "Master Bedroom" is laid out as a bedroom and "Study" or
  /// "Foyer" as an other room. The room itself keeps its own name.
  static String roomKind(String name) {
    if (name == kHallway || name == kStorage) return name;
    final n = name.toLowerCase();
    if (n.contains('bedroom')) return 'Bedroom';
    if (n.contains('bathroom') || n.contains('toilet')) return 'Bathroom';
    if (n.contains('kitchen')) return 'Kitchen';
    if (n.contains('living')) return 'Living Room';
    return 'Other';
  }

  /// Which rooms grow (or shrink) first when a row has to fit the house
  /// width: living rooms and bedrooms absorb it, wet rooms last.
  static int _flexRank(String type) => switch (type) {
        'Living Room' || 'Bedroom' || 'Other' => 0,
        'Kitchen' => 1,
        _ => 2,
      };

  static const double _hallDepthM = 1.2;

  /// Lays the analysed rooms out as a home, zoned the way a typical
  /// apartment is: bedrooms along the back with the bathroom beside them,
  /// the living room directly below them -- the hub every room opens into,
  /// with the front door -- and the kitchen to the right of the living
  /// room. Homes with more than two bedrooms get a hallway instead, with
  /// bedrooms and bathrooms on one side and living areas on the other.
  /// Room sizes come from the AI's estimate for each photo, kept within
  /// realistic limits for the room type; rooms widen within those limits
  /// so the footprint is a clean rectangle, and any gap left over becomes
  /// a storage cupboard. Each room is then furnished -- from what the AI
  /// detected in its photo, or the standard layout for its type --
  /// keeping every door's swing clear.
  ///
  /// Returns the input rooms first, in input order, followed by any
  /// hallway or storage room it added.
  static ({List<Room> rooms, List<Door> doors}) generateLayout({
    required String planId,
    required String householdId,
    required List<FloorPlanGeneratorInput> rooms,
  }) {
    if (rooms.isEmpty) return (rooms: <Room>[], doors: <Door>[]);

    String kind(int i) => roomKind(rooms[i].roomType);

    // Preferred size of each room, within its type's limits.
    final pref = [
      for (final r in rooms)
        () {
          final typical = kTypicalRoomSizeM[roomKind(r.roomType)] ?? kTypicalRoomSizeM['Other']!;
          final lim = _limitsFor(roomKind(r.roomType));
          return (
            w: (r.layout?.widthM ?? typical.w).clamp(lim.minW, lim.maxW).toDouble(),
            d: (r.layout?.depthM ?? typical.d).clamp(lim.minD, lim.maxD).toDouble(),
          );
        }(),
    ];

    Room make(String type, double x, double y, double w, double d, {Uint8List? photo}) => Room(
          roomId: _uuid.v4(),
          planId: planId,
          householdId: householdId,
          roomType: type,
          x: x,
          y: y,
          width: w,
          height: d,
          photoBase64: photo == null ? null : base64Encode(photo),
        );

    // ---- one or two rooms: side by side, no hallway needed.
    if (rooms.length <= 2) {
      final depth = pref.map((p) => p.d).reduce(max);
      final width = pref.fold<double>(0, (s, p) => s + p.w);
      final s = _fitScale(width, depth);
      final ox = (kCanvasWidth - width * kPxPerMeter * s) / 2;
      final oy = (kCanvasHeight - depth * kPxPerMeter * s) / 2;
      var x = 0.0;
      final placed = <Room>[];
      for (var i = 0; i < rooms.length; i++) {
        placed.add(make(rooms[i].roomType, ox + x * kPxPerMeter * s, oy,
            pref[i].w * kPxPerMeter * s, depth * kPxPerMeter * s,
            photo: rooms[i].imageBytes));
        x += pref[i].w;
      }
      final doorSide = placed.length == 2 ? const {0: 'right', 1: 'left'} : const <int, String>{};
      _furnishDetected(placed, [for (final r in rooms) r.layout], doorSide: doorSide);
      final doors = computeDoors(placed);
      final front =
          _frontDoor(placed, placed, [for (final r in rooms) r.layout], doors, doorSide);
      if (front != null) doors.add(front);
      _furnishAll(placed, [for (final r in rooms) r.layout], doors);
      return (rooms: placed, doors: doors);
    }

    // ---- a home with a foyer, dining area or laundry: each has its usual
    // place, which the simpler layouts below don't know about.
    final home = _homeLayout(rooms, pref, make);
    if (home != null &&
        rooms.any((r) => const {'Entry', 'Dining', 'Service'}.contains(_role(r.roomType)))) {
      return home;
    }

    // ---- the usual apartment: bedrooms with their bathroom beside them
    // along the back, the living room directly below them as the hub
    // every room opens into, and the kitchen to the right of the living
    // room. Used whenever the living room can reach under every back
    // room (up to two bedrooms); bigger homes get a hallway instead.
    final hub = _hubLayout(rooms, pref, make);
    if (hub != null) return hub;
    if (home != null) return home;

    // ---- otherwise: private rooms above a hallway, living areas below.
    bool private(int i) => const {'Bedroom', 'Bathroom'}.contains(kind(i));
    var top = [for (var i = 0; i < rooms.length; i++) if (private(i)) i];
    var bottom = [for (var i = 0; i < rooms.length; i++) if (!private(i)) i];
    if (top.isEmpty || bottom.isEmpty) {
      // Only one kind of room: split them over both sides.
      final all = [...top, ...bottom];
      top = all.sublist(0, all.length ~/ 2);
      bottom = all.sublist(all.length ~/ 2);
    }
    double rowWidth(List<int> row) => row.fold<double>(0, (s, i) => s + pref[i].w);
    // Keep the two sides roughly the same length.
    while (rowWidth(top) - rowWidth(bottom) > 3.0 && top.length > 1) {
      final move = top.lastWhere((i) => kind(i) == 'Bedroom', orElse: () => top.last);
      top.remove(move);
      bottom.add(move);
    }
    while (rowWidth(bottom) - rowWidth(top) > 3.0 && bottom.length > 1) {
      final move = bottom.lastWhere((i) => kind(i) != 'Living Room',
          orElse: () => bottom.last);
      bottom.remove(move);
      top.add(move);
    }
    // Bathrooms between bedrooms; living room first (by the front door),
    // kitchen right next to it.
    final beds = top.where((i) => kind(i) != 'Bathroom').toList();
    final baths = top.where((i) => kind(i) == 'Bathroom').toList();
    top = [
      for (var k = 0; k < max(beds.length, baths.length); k++) ...[
        if (k < beds.length) beds[k],
        if (k < baths.length) baths[k],
      ]
    ];
    int bottomRank(int i) => switch (kind(i)) {
          'Living Room' => 0,
          'Kitchen' => 1,
          'Other' => 2,
          _ => 3,
        };
    bottom.sort((a, b) => bottomRank(a).compareTo(bottomRank(b)));

    // ---- widths: both sides span the same house width -- the longer
    // side's natural length. The shorter side's rooms widen within their
    // limits, and whatever is still left becomes a storage closet, rather
    // than squeezing the longer side's rooms.
    final houseW = max(rowWidth(top), rowWidth(bottom));

    ({List<int> order, List<double> widths, double storage}) fit(List<int> row) {
      final w = [for (final i in row) pref[i].w];
      for (var pass = 0; pass < 30; pass++) {
        final delta = houseW - w.fold<double>(0, (s, v) => s + v);
        if (delta.abs() < 0.005) break;
        var moved = false;
        for (var rank = 0; rank <= 2 && !moved; rank++) {
          final cand = [
            for (var k = 0; k < row.length; k++)
              if (_flexRank(kind(row[k])) == rank &&
                  (delta > 0
                      ? w[k] < _limitsFor(kind(row[k])).maxW - 1e-6
                      : w[k] > _limitsFor(kind(row[k])).minW + 1e-6))
                k
          ];
          if (cand.isEmpty) continue;
          for (final k in cand) {
            final lim = _limitsFor(kind(row[k]));
            w[k] = (w[k] + delta / cand.length).clamp(lim.minW, lim.maxW).toDouble();
          }
          moved = true;
        }
        if (!moved) break;
      }
      final gap = houseW - w.fold<double>(0, (s, v) => s + v);
      if (gap >= 0.9) return (order: row, widths: w, storage: gap);
      // A sliver too small for a room: give it to the last room.
      if (gap.abs() > 0.005) w[w.length - 1] += gap;
      return (order: row, widths: w, storage: 0);
    }

    final topFit = fit(top);
    final bottomFit = fit(bottom);
    double rowDepth(List<int> row) {
      final main = row.where((i) => kind(i) != 'Bathroom');
      return (main.isEmpty ? row : main).map((i) => pref[i].d).reduce(max);
    }

    final topD = rowDepth(top);
    final bottomD = rowDepth(bottom);
    final houseD = topD + _hallDepthM + bottomD;
    final s = _fitScale(houseW, houseD);
    final ox = (kCanvasWidth - houseW * kPxPerMeter * s) / 2;
    final oy = (kCanvasHeight - houseD * kPxPerMeter * s) / 2;
    double px(double m) => m * kPxPerMeter * s;

    final placed = List<Room?>.filled(rooms.length, null);
    final extra = <Room>[];
    void layRow(({List<int> order, List<double> widths, double storage}) f, double y, double d) {
      var x = 0.0;
      for (var k = 0; k < f.order.length; k++) {
        final i = f.order[k];
        placed[i] = make(rooms[i].roomType, ox + px(x), oy + px(y), px(f.widths[k]), px(d),
            photo: rooms[i].imageBytes);
        x += f.widths[k];
      }
      if (f.storage > 0) {
        extra.add(make(kStorage, ox + px(x), oy + px(y), px(f.storage), px(d)));
      }
    }

    layRow(topFit, 0, topD);
    final hallway = make(kHallway, ox, oy + px(topD), px(houseW), px(_hallDepthM));
    layRow(bottomFit, topD + _hallDepthM, bottomD);
    final all = [...placed.cast<Room>(), hallway, ...extra];

    _furnishDetected(all, [for (final r in rooms) r.layout],
        doorSide: {for (final i in bottom) i: 'top'});

    // ---- doors: every room onto the hallway, kitchen <-> living room,
    // and the front door at the hallway's end.
    final doors = <Door>[];
    for (final r in all) {
      if (r == hallway) continue;
      final d = _doorBetween(r, hallway);
      if (d != null) doors.add(d);
    }
    final living = all.where((r) => roomKind(r.roomType) == 'Living Room');
    final kitchens = all.where((r) => roomKind(r.roomType) == 'Kitchen');
    for (final l in living) {
      for (final k in kitchens) {
        final d = _doorBetween(l, k);
        if (d != null) doors.add(d);
      }
    }
    doors.add(Door(doorId: _uuid.v4(), roomAId: hallway.roomId, side: 'left', t: 0.5));

    _furnishAll(all, [for (final r in rooms) r.layout], doors);
    return (rooms: all, doors: doors);
  }

  /// Widest the living room may get to reach under every back room.
  static const double _maxHubWidthM = 8.0;

  /// Door width plus clearance a back room needs over the living room to
  /// have its door open into it.
  static const double _hubDoorReachM = 1.1;

  /// The hub layout described in [generateLayout], or null when it can't
  /// work for these rooms (no bedroom/bathroom or no living area, more
  /// than two bedrooms, or a living room that would have to be too wide).
  static ({List<Room> rooms, List<Door> doors})? _hubLayout(
    List<FloorPlanGeneratorInput> rooms,
    List<({double w, double d})> pref,
    Room Function(String type, double x, double y, double w, double d, {Uint8List? photo}) make,
  ) {
    String type(int i) => roomKind(rooms[i].roomType);
    final beds = [for (var i = 0; i < rooms.length; i++) if (type(i) == 'Bedroom') i];
    final baths = [for (var i = 0; i < rooms.length; i++) if (type(i) == 'Bathroom') i];
    final others = [for (var i = 0; i < rooms.length; i++) if (type(i) == 'Other') i];
    final livings = [for (var i = 0; i < rooms.length; i++) if (type(i) == 'Living Room') i];
    final kitchens = [for (var i = 0; i < rooms.length; i++) if (type(i) == 'Kitchen') i];
    if (beds.length + baths.length == 0 || beds.length > 2) return null;

    // The hub: the living room, or failing that a study/other room.
    final hubPool = livings.isNotEmpty ? livings : others;
    if (hubPool.isEmpty) return null;
    final hub = hubPool.first;

    // Back row: each bathroom to the right of a bedroom, then any other
    // rooms (a study) -- all opening into the hub below.
    final top = <int>[
      for (var k = 0; k < max(beds.length, baths.length); k++) ...[
        if (k < beds.length) beds[k],
        if (k < baths.length) baths[k],
      ],
      ...others.where((i) => i != hub),
      ...livings.where((i) => i != hub),
    ];
    // Front row: the hub, then the kitchen(s) to its right.
    final bottomRest = kitchens;

    double sum(Iterable<double> v) => v.fold<double>(0, (s, x) => s + x);

    // Back row at a given house width: bedrooms widen first, then
    // bathrooms, within their limits; any leftover is a storage cupboard.
    ({List<double> w, double storage}) backRow(double houseW) {
      final w = [for (final i in top) pref[i].w];
      for (final wet in [false, true]) {
        for (var pass = 0; pass < 6; pass++) {
          final gap = houseW - sum(w);
          if (gap <= 0.005) break;
          final idx = [
            for (var k = 0; k < top.length; k++)
              if ((type(top[k]) == 'Bathroom') == wet &&
                  w[k] < _limitsFor(type(top[k])).maxW - 1e-6)
                k
          ];
          if (idx.isEmpty) break;
          for (final k in idx) {
            w[k] = (w[k] + gap / idx.length).clamp(0.0, _limitsFor(type(top[k])).maxW).toDouble();
          }
        }
      }
      final gap = houseW - sum(w);
      if (gap >= 0.9) return (w: w, storage: gap);
      if (gap > 0.005) w[w.length - 1] += gap;
      return (w: w, storage: 0.0);
    }

    final restMin = sum(bottomRest.map((i) => _limitsFor(type(i)).minW));
    var houseW = max(sum(top.map((i) => pref[i].w)),
        pref[hub].w + sum(bottomRest.map((i) => pref[i].w)));
    late ({List<double> w, double storage}) back;
    late double hubW;
    for (var iter = 0; iter < 6; iter++) {
      back = backRow(houseW);
      // The living room must reach under the last back room far enough
      // for that room's door to open into it.
      final lastStart = sum(back.w) - back.w.last;
      hubW = top.length <= 1 ? pref[hub].w : max(pref[hub].w, lastStart + _hubDoorReachM);
      if (hubW > _maxHubWidthM) return null;
      if (bottomRest.isEmpty) {
        houseW = max(houseW, hubW);
        break;
      }
      // Leave the kitchen at least its minimum width.
      if (houseW - hubW < restMin - 1e-6) {
        houseW = hubW + restMin;
        continue;
      }
      break;
    }
    final topW = back.w;
    final topStorage = back.storage;

    // Front row: the kitchen(s) take the rest of the width, within their
    // limits; the living room takes any surplus, then a cupboard.
    final restW = [for (final i in bottomRest) pref[i].w];
    var gap = houseW - hubW - sum(restW);
    if (gap < 0) {
      // Narrow the kitchen(s) towards their minimum.
      for (var k = 0; k < restW.length && gap < -0.005; k++) {
        final give = min(-gap, restW[k] - _limitsFor(type(bottomRest[k])).minW);
        restW[k] -= give;
        gap += give;
      }
    }
    for (var k = 0; k < restW.length && gap > 0.005; k++) {
      final grow = min(gap, _limitsFor(type(bottomRest[k])).maxW - restW[k]);
      if (grow > 0) {
        restW[k] += grow;
        gap -= grow;
      }
    }
    if (gap > 0.005) {
      final grow = min(gap, _maxHubWidthM - hubW);
      hubW += grow;
      gap -= grow;
    }
    final bottomStorage = gap >= 0.9 ? gap : 0.0;
    if (gap > 0.005 && bottomStorage == 0) {
      if (restW.isNotEmpty) {
        restW[restW.length - 1] += gap;
      } else {
        hubW += gap;
      }
    }

    double depth(Iterable<int> row) {
      final main = row.where((i) => type(i) != 'Bathroom');
      return (main.isEmpty ? row : main).map((i) => pref[i].d).reduce(max);
    }

    final topD = depth(top);
    final bottomD = depth([hub, ...bottomRest]);
    final houseD = topD + bottomD;
    final s = _fitScale(houseW, houseD);
    final ox = (kCanvasWidth - houseW * kPxPerMeter * s) / 2;
    final oy = (kCanvasHeight - houseD * kPxPerMeter * s) / 2;
    double px(double m) => m * kPxPerMeter * s;

    final placed = List<Room?>.filled(rooms.length, null);
    final extra = <Room>[];
    var x = 0.0;
    for (var k = 0; k < top.length; k++) {
      final i = top[k];
      placed[i] = make(rooms[i].roomType, ox + px(x), oy, px(topW[k]), px(topD), photo: rooms[i].imageBytes);
      x += topW[k];
    }
    Room? topCupboard;
    if (topStorage > 0) {
      topCupboard = make(kStorage, ox + px(x), oy, px(topStorage), px(topD));
      extra.add(topCupboard);
    }
    final hubRoom = make(rooms[hub].roomType, ox, oy + px(topD), px(hubW), px(bottomD),
        photo: rooms[hub].imageBytes);
    placed[hub] = hubRoom;
    x = hubW;
    for (var k = 0; k < bottomRest.length; k++) {
      final i = bottomRest[k];
      placed[i] = make(rooms[i].roomType, ox + px(x), oy + px(topD), px(restW[k]), px(bottomD),
          photo: rooms[i].imageBytes);
      x += restW[k];
    }
    Room? bottomCupboard;
    if (bottomStorage > 0) {
      bottomCupboard = make(kStorage, ox + px(x), oy + px(topD), px(bottomStorage), px(bottomD));
      extra.add(bottomCupboard);
    }
    final all = [...placed.cast<Room>(), ...extra];

    final doorSide = {for (final i in bottomRest) i: 'left'};
    _furnishDetected(all, [for (final r in rooms) r.layout], doorSide: doorSide);

    // Doors: every back room into the living room; the kitchen opens to
    // the living room; a cupboard opens into whatever room it's next to.
    final doors = <Door>[];
    for (final i in top) {
      final d = _doorBetween(placed[i]!, hubRoom);
      if (d != null) doors.add(d);
    }
    final front = [hubRoom, for (final i in bottomRest) placed[i]!];
    for (var k = 1; k < front.length; k++) {
      final d = _doorBetween(front[k - 1], front[k]);
      if (d != null) doors.add(d);
    }
    if (topCupboard != null) {
      final below = all
          .where((r) => r.y > topCupboard!.y + 1 && _sharedWall(topCupboard, r) != null)
          .firstOrNull;
      final d = below == null ? null : _doorBetween(topCupboard, below);
      if (d != null) doors.add(d);
    }
    if (bottomCupboard != null) {
      final d = _doorBetween(bottomCupboard, front.last);
      if (d != null) doors.add(d);
    }
    final frontDoor =
        _frontDoor([hubRoom], all, [for (final r in rooms) r.layout], doors, doorSide);
    if (frontDoor != null) doors.add(frontDoor);

    _furnishAll(all, [for (final r in rooms) r.layout], doors);
    return (rooms: all, doors: doors);
  }

  /// What a room is for in a home, from its name: finer than [roomKind],
  /// because a foyer, a dining area and a laundry each have their place.
  static String _role(String name) {
    final kind = roomKind(name);
    if (kind != 'Other') return kind;
    final n = name.toLowerCase();
    bool has(List<String> words) => words.any(n.contains);
    if (has(['foyer', 'entrance', 'entry', 'porch'])) return 'Entry';
    if (has(['dining'])) return 'Dining';
    if (has(['laundry', 'yard', 'utility', 'washing', 'garage', 'store'])) return 'Service';
    return 'Study';
  }

  /// Sizes per role in [_homeLayout], in metres: `side` along the side
  /// wall the room is stacked on, `across` from that wall inwards.
  static const Map<String, ({double minS, double typS, double maxS, double minA, double maxA})>
      _homeSizes = {
    'Living Room': (minS: 3.6, typS: 5.0, maxS: 6.0, minA: 3.8, maxA: 5.4),
    'Dining': (minS: 2.6, typS: 3.4, maxS: 4.0, minA: 3.0, maxA: 4.8),
    'Kitchen': (minS: 2.6, typS: 3.4, maxS: 4.0, minA: 2.4, maxA: 3.8),
    'Service': (minS: 2.2, typS: 2.8, maxS: 3.4, minA: 1.8, maxA: 2.6),
    'Bedroom': (minS: 2.9, typS: 4.0, maxS: 4.6, minA: 3.2, maxA: 4.4),
    'Study': (minS: 2.4, typS: 3.0, maxS: 3.6, minA: 2.6, maxA: 4.2),
    'Bathroom': (minS: 1.7, typS: 2.2, maxS: 2.6, minA: 1.7, maxA: 2.6),
  };

  /// A family home: the front door opens into the foyer, with the living
  /// room beside it, the dining area behind that, then the kitchen, and the
  /// laundry reached through the kitchen. Across a short hallway are the
  /// study and the bedrooms, the master bedroom furthest back, with a
  /// bathroom closing off the end of the hallway.
  ///
  /// Null when the rooms don't suit it (no living side or no private side,
  /// or sides too unequal to share one rectangular house).
  static ({List<Room> rooms, List<Door> doors})? _homeLayout(
    List<FloorPlanGeneratorInput> rooms,
    List<({double w, double d})> pref,
    Room Function(String type, double x, double y, double w, double d, {Uint8List? photo}) make,
  ) {
    String role(int i) => _role(rooms[i].roomType);
    List<int> all(String r) => [for (var i = 0; i < rooms.length; i++) if (role(i) == r) i];
    double side(int i) {
      final z = _homeSizes[role(i)]!;
      // The photo is taken from the door, so its width runs along the wall
      // the door is in; a kitchen's door faces the front instead.
      return (role(i) == 'Kitchen' ? pref[i].d : pref[i].w).clamp(z.minS, z.typS).toDouble();
    }

    double across(int i) {
      final z = _homeSizes[role(i)]!;
      return (role(i) == 'Kitchen' ? pref[i].w : pref[i].d).clamp(z.minA, z.maxA).toDouble();
    }

    final entries = all('Entry'), kitchens = all('Kitchen'), services = all('Service');
    final baths = all('Bathroom');
    final beds = all('Bedroom')
      ..sort((a, b) {
        int master(int i) => rooms[i].roomType.toLowerCase().contains('master') ? 1 : 0;
        return master(a) != master(b) ? master(a) - master(b) : b - a;
      });
    if (entries.length > 1) return null;
    final entry = entries.firstOrNull;

    // ---- both sides, from the front of the house to the back.
    final living = <List<int>>[
      for (final i in [...all('Living Room'), ...all('Dining')]) [i],
    ];
    if (living.isEmpty) return null;
    for (var k = 0; k < kitchens.length; k++) {
      living.add([if (k < services.length) services[k], kitchens[k]]);
    }
    for (final i in services.skip(kitchens.length)) {
      living.add([i]);
    }
    final private = [...all('Study'), ...beds];
    if (private.isEmpty) return null;
    final endBath = baths.firstOrNull;
    // Any further bathroom goes in front of a bedroom, from the back.
    for (var k = 1; k < baths.length; k++) {
      private.insert(max(0, private.length - 2 * k + 1), baths[k]);
    }

    double rowSide(List<int> row) => side(row.last);
    double livingH() => living.fold<double>(0, (s, r) => s + rowSide(r));
    double privateH() => private.fold<double>(0, (s, i) => s + side(i));
    // A study or spare bedroom may also sit at the back of the living side.
    while (private.length > 1 && privateH() - livingH() > side(private.first)) {
      living.add([private.removeAt(0)]);
    }

    final entryD = entry == null ? 0.0 : pref[entry].d.clamp(2.0, 2.8).toDouble();
    var bathD = endBath == null ? 0.0 : pref[endBath].d.clamp(1.8, 2.6).toDouble();
    // The longer side gives way, down to its smallest sizes, so that the
    // shorter one doesn't have to fill the difference with empty space.
    final livingLead = [for (final r in living) r.last];
    double total(List<int> row, double Function(int) size) =>
        row.fold<double>(0, (s, i) => s + size(i));
    double smallest(int i) => _homeSizes[role(i)]!.minS;
    double largest(int i) => _homeSizes[role(i)]!.maxS;
    double sideDepth(List<int> row, List<int> other) =>
        min(total(row, side), max(total(row, smallest), total(other, largest)));
    final houseD = [
      sideDepth(livingLead, private),
      sideDepth(private, livingLead),
      entryD + 1.5 + bathD,
    ].reduce(max);

    // ---- fit each side to the depth of the house.
    ({List<double> sizes, double spare}) fitSide(List<int> lead) {
      final h = [for (final i in lead) side(i)];
      double left() => houseD - h.fold<double>(0, (s, v) => s + v);
      final give = [for (var k = 0; k < h.length; k++) h[k] - smallest(lead[k])];
      final giveSum = give.fold<double>(0, (s, v) => s + v);
      if (left() < -0.005 && giveSum > 0) {
        final part = min(1.0, -left() / giveSum);
        for (var k = 0; k < h.length; k++) {
          h[k] -= give[k] * part;
        }
      }
      for (var pass = 0; pass < 20 && left() > 0.005; pass++) {
        final grow = [
          for (var k = 0; k < h.length; k++)
            if (h[k] < largest(lead[k]) - 1e-6) k
        ];
        if (grow.isEmpty) break;
        final each = left() / grow.length;
        for (final k in grow) {
          h[k] = min(h[k] + each, largest(lead[k]));
        }
      }
      return (sizes: h, spare: max(0, left()));
    }

    void share(List<double> h, double extra) {
      for (var k = 0; k < h.length; k++) {
        h[k] += extra / h.length;
      }
    }

    final livingFit = fitSide(livingLead);
    final privateFit = fitSide(private);
    if (livingFit.spare > 2.0 || privateFit.spare > 2.4) return null;
    share(livingFit.sizes, livingFit.spare);
    // Room for a store by the front door; a sliver goes to the rooms.
    final store = privateFit.spare >= 1.1 ? privateFit.spare : 0.0;
    if (store == 0) share(privateFit.sizes, privateFit.spare);

    // The rooms at the back need wall left beside the hallway for a door.
    const reach = 1.1;
    bool viaNeighbour(int k) =>
        k > 0 &&
        const {'Living Room', 'Dining'}.contains(role(living[k - 1].last)) &&
        role(living[k].last) == 'Kitchen';
    if (endBath != null) {
      bathD = min(bathD, privateFit.sizes.last - reach);
      if (!viaNeighbour(living.length - 1)) bathD = min(bathD, livingFit.sizes.last - reach);
      if (bathD < 1.7) return null;
    }

    // ---- widths.
    final spineW = entry != null || endBath != null ? 1.9 : 1.2;
    final livingW = living
        .map((r) => r.fold<double>(0, (s, i) => s + across(i)))
        .reduce(max)
        .clamp(3.8, 6.4)
        .toDouble();
    final privateW = private.map(across).reduce(max);
    final houseW = livingW + spineW + privateW;

    final s = _fitScale(houseW, houseD);
    final ox = (kCanvasWidth - houseW * kPxPerMeter * s) / 2;
    final oy = (kCanvasHeight - houseD * kPxPerMeter * s) / 2;
    double px(double m) => m * kPxPerMeter * s;
    final placed = List<Room?>.filled(rooms.length, null);
    final cameraWall = <int, String>{};
    void put(int i, double x, double y, double w, double d, String door) {
      placed[i] = make(rooms[i].roomType, ox + px(x), oy + px(y), px(w), px(d),
          photo: rooms[i].imageBytes);
      cameraWall[i] = door;
    }

    var y = houseD;
    for (var k = 0; k < living.length; k++) {
      final d = livingFit.sizes[k];
      y -= d;
      final row = living[k];
      var x = 0.0;
      if (row.length > 1) {
        // The laundry beside the kitchen.
        final w = min(across(row.first), livingW - _homeSizes['Kitchen']!.minA);
        put(row.first, 0, y, w, d, 'right');
        x = w;
      }
      put(row.last, x, y, livingW - x, d, viaNeighbour(k) ? 'bottom' : 'right');
    }
    y = houseD;
    Room? storeRoom;
    final privateX = livingW + spineW;
    if (store > 0) {
      y -= store;
      storeRoom = make(kStorage, ox + px(privateX), oy + px(y), px(privateW), px(store));
    }
    for (var k = 0; k < private.length; k++) {
      y -= privateFit.sizes[k];
      put(private[k], privateX, y, privateW, privateFit.sizes[k], 'left');
    }
    if (endBath != null) put(endBath, livingW, 0, spineW, bathD, 'bottom');
    // A foyer is photographed from inside, looking at the front door.
    if (entry != null) put(entry, livingW, houseD - entryD, spineW, entryD, 'top');
    final hallway = make(kHallway, ox + px(livingW), oy + px(bathD), px(spineW),
        px(houseD - entryD - bathD));
    final result = [...placed.cast<Room>(), hallway, ?storeRoom];

    // A back door from the laundry (or else the kitchen), as most homes
    // have: the second way out when fire blocks the front of the house. Its
    // place is kept free before the furniture goes in.
    Door? backDoor;
    var backRoom = -1;
    for (var k = living.length - 1; k >= 0 && backDoor == null; k--) {
      final i = living[k].first;
      if (!const {'Service', 'Kitchen'}.contains(role(i))) continue;
      backRoom = i;
      backDoor = Door(
        doorId: _uuid.v4(),
        roomAId: placed[i]!.roomId,
        // A kitchen's back wall has its worktop.
        side: role(i) == 'Service' && k == living.length - 1 ? 'top' : 'left',
        t: 0.5,
      );
    }

    _furnishDetected(result, [for (final r in rooms) r.layout],
        doorSide: cameraWall,
        keepClear: {
          if (backDoor != null) backRoom: _doorZones(placed[backRoom]!, result, [backDoor]),
        });

    // ---- doors.
    final foyer = entry == null ? null : placed[entry]!;
    double shared(Room a, Room b) => min(a.y + a.height, b.y + b.height) - max(a.y, b.y);
    final doors = <Door>[];
    void connect(Room a, Room b) {
      final d = _doorBetween(a, b);
      if (d != null) doors.add(d);
    }

    void open(Room r, {bool foyerFirst = false}) {
      final fits = shared(r, hallway) >= px(1.0);
      connect(r, foyer != null && ((foyerFirst && shared(r, foyer) >= px(1.0)) || !fits) ? foyer : hallway);
    }

    for (var k = 0; k < living.length; k++) {
      final r = placed[living[k].last]!;
      if (viaNeighbour(k)) {
        connect(r, placed[living[k - 1].last]!);
      } else {
        open(r, foyerFirst: k == 0);
        if (k > 0 && role(living[k].last) == 'Dining') connect(r, placed[living[k - 1].last]!);
      }
      if (living[k].length > 1) connect(placed[living[k].first]!, r);
    }
    for (final i in private) {
      open(placed[i]!);
    }
    if (storeRoom != null) open(storeRoom, foyerFirst: true);
    if (endBath != null) connect(placed[endBath]!, hallway);
    if (foyer != null) connect(foyer, hallway);
    doors.add(Door(doorId: _uuid.v4(), roomAId: (foyer ?? hallway).roomId, side: 'bottom', t: 0.5));
    if (backDoor != null) doors.add(backDoor);

    _furnishAll(result, [for (final r in rooms) r.layout], doors);
    return (rooms: result, doors: doors);
  }

  /// Shrinks the layout to fit the canvas if it's very large.
  static double _fitScale(double wM, double dM) {
    const margin = 80.0;
    return min(
      1.0,
      min((kCanvasWidth - 2 * margin) / (wM * kPxPerMeter),
          (kCanvasHeight - 2 * margin) / (dM * kPxPerMeter)),
    );
  }

  /// Places the furniture the AI detected in each room's photo exactly
  /// where it was seen -- before the doors, which then find spots that
  /// don't clash with it. [layouts] holds the AI's reading for the first
  /// rooms (the ones from photos). [doorSide] is the wall each room's
  /// door will be in, by index: the photo was taken from the doorway, so
  /// the room is turned to put the camera's wall there. [keepClear] holds
  /// the swing of doors that are already fixed, by index.
  static void _furnishDetected(List<Room> rooms, List<RoomLayoutResult?> layouts,
      {Map<int, String> doorSide = const {},
      Map<int, List<Rectangle<double>>> keepClear = const {}}) {
    for (var i = 0; i < rooms.length && i < layouts.length; i++) {
      final layout = layouts[i];
      if (layout == null) continue;
      if (layout.aiDetected && layout.furniture.isNotEmpty) {
        rooms[i]
          ..furniture = furnishRoom(
              rooms[i], turnLayout(layout, doorSide[i] ?? 'bottom'),
              keepClear: keepClear[i] ?? const [])
          ..furnitureSource = 'ai'
          ..layoutFailure = null;
      } else {
        rooms[i].layoutFailure = layout.aiDetected
            ? 'The AI found no furniture in the photo.'
            : layout.failure;
      }
    }
  }

  /// The AI's reading of a photo taken from the bottom (near) wall, turned
  /// so that the camera's wall is [cameraSide] of the room instead.
  static RoomLayoutResult turnLayout(RoomLayoutResult l, String cameraSide) {
    if (cameraSide == 'bottom') return l;
    DetectedFurniture turn(DetectedFurniture f) {
      final (x, y, by) = switch (cameraSide) {
        'top' => (1 - f.relX, 1 - f.relY, 180),
        'left' => (1 - f.relY, f.relX, 90),
        _ => (f.relY, 1 - f.relX, 270),
      };
      return DetectedFurniture(
        type: f.type,
        relX: x,
        relY: y,
        rotation: (f.rotation + by) % 360,
        label: f.label,
        imageBox: f.imageBox,
        widthM: f.widthM,
        depthM: f.depthM,
        heightM: f.heightM,
        elevationM: f.elevationM,
        againstWall: f.againstWall,
      );
    }

    return RoomLayoutResult(
      widthM: l.widthM,
      depthM: l.depthM,
      furniture: l.furniture.map(turn).toList(),
      aiDetected: l.aiDetected,
      failure: l.failure,
    );
  }

  /// Re-furnishes an existing [room] from a fresh AI reading of its
  /// photo, turned to face its door in [doors]. True if the AI's items
  /// replaced the room's furniture; false (furniture untouched,
  /// [Room.layoutFailure] set) if it found nothing.
  static bool applyDetectedLayout(Room room, RoomLayoutResult layout,
      {List<Door> doors = const []}) {
    final door = doors
        .where((d) => d.roomBId != null && (d.roomAId == room.roomId || d.roomBId == room.roomId))
        .firstOrNull;
    final side = door == null
        ? 'bottom'
        : door.roomAId == room.roomId
            ? door.side
            : oppositeSide(door.side);
    _furnishDetected([room], [layout], doorSide: {0: side});
    return layout.aiDetected && layout.furniture.isNotEmpty;
  }

  /// Gives every room the AI didn't furnish its standard layout, around
  /// its door swings.
  static void _furnishAll(
      List<Room> rooms, List<RoomLayoutResult?> layouts, List<Door> doors) {
    for (final room in rooms) {
      if (room.furnitureSource == 'ai') continue;
      room
        ..furniture = furnishRoom(room, null, keepClear: _doorZones(room, rooms, doors))
        ..furnitureSource = 'template';
    }
  }

  /// [generateLayout]'s rooms only (doors can be re-derived with
  /// [computeDoors] / [exteriorDoorFor], which find the same spots).
  static List<Room> generateGridLayout({
    required String planId,
    required String householdId,
    required List<FloorPlanGeneratorInput> rooms,
  }) =>
      generateLayout(planId: planId, householdId: householdId, rooms: rooms).rooms;

  /// The floor area each door of [room] sweeps through, in metres
  /// relative to the room's top-left corner.
  static List<Rectangle<double>> _doorZones(
      Room room, List<Room> rooms, List<Door> doors) {
    final byId = {for (final r in rooms) r.roomId: r};
    final zones = <Rectangle<double>>[];
    for (final d in doors) {
      if (d.roomAId != room.roomId && d.roomBId != room.roomId) continue;
      final roomA = byId[d.roomAId];
      if (roomA == null) continue;
      final p = doorPosition(roomA, d);
      final side = d.roomAId == room.roomId ? d.side : oppositeSide(d.side);
      final width = (d.roomBId == null ? kExteriorDoorPx : kInteriorDoorPx) / kPxPerMeter;
      final half = width / 2 + 0.1;
      final depth = width + 0.15;
      final ax = (p.x - room.x) / kPxPerMeter;
      final ay = (p.y - room.y) / kPxPerMeter;
      final w = room.width / kPxPerMeter;
      final h = room.height / kPxPerMeter;
      zones.add(switch (side) {
        'left' => Rectangle(0, ay - half, depth, half * 2),
        'right' => Rectangle(w - depth, ay - half, depth, half * 2),
        'top' => Rectangle(ax - half, 0, half * 2, depth),
        _ => Rectangle(ax - half, h - depth, half * 2, depth),
      });
    }
    return zones;
  }

  /// Furniture for a freshly generated [room]: the items the AI detected
  /// in its photo (snapped to walls and to scale), or the standard
  /// layout for the room type if nothing was detected. Nothing is placed
  /// inside [keepClear] (door swings, in room-local metres).
  static List<FurniturePlacement> furnishRoom(Room room, RoomLayoutResult? layout,
      {List<Rectangle<double>> keepClear = const []}) {
    final placer =
        _Placer(room.width / kPxPerMeter, room.height / kPxPerMeter, keepClear);
    final detected = layout?.furniture ?? const <DetectedFurniture>[];
    if (detected.isNotEmpty) {
      for (final d in detected) {
        placer.detected(d);
      }
      if (placer.items.isNotEmpty) return placer.build();
    }
    (_templates[room.roomType] ?? _templates[roomKind(room.roomType)] ?? _furnishOther)(placer);
    return placer.build();
  }

  static final Map<String, void Function(_Placer)> _templates = {
    'Kitchen': _furnishKitchen,
    'Bedroom': _furnishBedroom,
    'Living Room': _furnishLiving,
    'Bathroom': _furnishBathroom,
    'Other': _furnishOther,
    kHallway: (_) {},
    kStorage: _furnishStorage,
  };

  static void _furnishStorage(_Placer p) {
    p.wall('bookcase', 'top', p.w / 2, anyWall: true);
  }

  static void _furnishKitchen(_Placer p) {
    // One run of units along the longest free wall: fridge at the end,
    // then cabinets, hob, sink and dishwasher, stepping past doorways.
    const run = [
      'fridge', 'kitchen-base', 'stove', 'kitchen-base', 'kitchen-sink',
      'dishwasher', 'kitchen-base', 'kitchen-base',
    ];
    final wall = p.freestWall(['top', 'bottom', 'left', 'right']);
    final length = wall == 'top' || wall == 'bottom' ? p.w : p.h;
    var along = 0.0;
    for (final type in run) {
      final w = furnitureDef(type).w;
      while (along + w <= length - 0.1) {
        if (p.wall(type, wall, along + w / 2, slide: false) != null) break;
        along += 0.1;
      }
      if (along + w > length - 0.1) break;
      along += w;
    }
    // Dining table in the open floor, at least 1 m from the worktop.
    p.free('dining-4', p.w / 2, p.h / 2 + 0.4, p.h - 1.6 >= 1.7 ? 0 : 90, search: true);
  }

  static void _furnishBedroom(_Placer p) {
    final isDouble = p.w >= 3.0 && p.h >= 3.0;
    final bed = isDouble ? 'bed-1600' : 'bed-900';
    final bedW = furnitureDef(bed).w;
    final placed = p.wall(bed, 'top', isDouble ? p.w / 2 : bedW / 2 + 0.1, anyWall: true);
    if (placed != null) {
      // Nightstands either side of the bed head, on the same wall.
      final along = placed.wall == 'top' || placed.wall == 'bottom' ? placed.cx : placed.cy;
      for (final side in [-1, 1]) {
        p.wall('nightstand', placed.wall, along + side * (bedW / 2 + 0.26), slide: false);
      }
    }
    p.wall('wardrobe', 'bottom', p.w - 0.65, anyWall: true);
    p.wall('desk', 'bottom', 0.7, anyWall: true);
  }

  static void _furnishLiving(_Placer p) {
    final tv = p.wall('tv-stand', 'top', p.w / 2, anyWall: true);
    final sofaWall = tv == null ? 'bottom' : oppositeSide(tv.wall);
    final sofa = p.wall('sofa', sofaWall, sofaWall == 'top' || sofaWall == 'bottom' ? p.w / 2 : p.h / 2,
        anyWall: true);
    if (sofa != null) {
      // Coffee table in front of the sofa.
      final n = inwardNormal(sofa.wall);
      final reach = 0.95 / 2 + 0.45 + 0.3;
      p.free('coffee-table', sofa.cx + n.x * reach, sofa.cy + n.y * reach,
          sofa.wall == 'left' || sofa.wall == 'right' ? 90 : 0,
          search: true);
    }
    p.wall('armchair', 'right', p.h / 2, anyWall: true);
    p.wall('bookcase', 'left', p.h / 2, anyWall: true);
    p.free('plant', 0.35, 0.35, 0, search: true);
  }

  static void _furnishBathroom(_Placer p) {
    if (p.w >= 1.85 || p.h >= 1.85) {
      p.wall('bathtub', p.w >= p.h ? 'top' : 'left', 0.93, anyWall: true);
    } else {
      p.wall('shower', 'top', 0.53, anyWall: true);
    }
    p.wall('toilet', 'bottom', p.w - 0.35, anyWall: true);
    p.wall('washbasin', 'bottom', p.w - 1.05, anyWall: true);
    p.wall('washer', 'left', p.h - 0.4, anyWall: true);
  }

  static void _furnishOther(_Placer p) {
    final desk = p.wall('desk', 'top', p.w / 2, anyWall: true);
    if (desk != null) {
      final n = inwardNormal(desk.wall);
      p.free('office-chair', desk.cx + n.x * 0.62, desk.cy + n.y * 0.62,
          switch (desk.wall) { 'right' => 270, 'bottom' => 0, 'left' => 90, _ => 180 },
          search: true);
    }
    p.wall('bookcase', 'left', p.h / 2, anyWall: true);
    p.free('plant', p.w - 0.35, p.h - 0.35, 0, search: true);
  }

  /// Keeps every room within canvas bounds after a drag/resize edit.
  static Room clampToCanvas(Room r) {
    r.width = r.width.clamp(80.0, kCanvasWidth);
    r.height = r.height.clamp(80.0, kCanvasHeight);
    r.x = r.x.clamp(0.0, kCanvasWidth - r.width);
    r.y = r.y.clamp(0.0, kCanvasHeight - r.height);
    return r;
  }

  // ------------------------------------------------------------ doors
  // Thresholds a pair of rooms must meet to count as sharing a wall:
  // overlapping along one axis (a real shared edge, not just a nearby
  // corner) with a small gap along the other. Used only to seed a
  // sensible starting set of doors -- once seeded, doors are freely
  // editable and no longer recomputed.
  static const double _gapTolerance = 40;
  static const double _minOverlap = 26;

  /// Which of room [a]'s four walls faces room [b], and how far along it
  /// (0..1), or null if they don't share a wall. Door itself stores just
  /// (roomAId, side, t), so re-deriving a door's canvas position from the
  /// room's CURRENT rect (via [doorPosition]) always lands back on the
  /// wall, even after the room has been dragged or resized.
  static ({String side, double t})? facingSide(Room a, Room b) {
    final s = _sharedWall(a, b);
    if (s == null) return null;
    final mid = (s.lo + s.hi) / 2;
    return (side: s.side, t: _tFor(a, s.side, mid));
  }

  /// The wall [a] shares with [b]: which side of [a] it is and the
  /// overlapping interval along that side, in canvas units.
  static ({String side, double lo, double hi})? _sharedWall(Room a, Room b) {
    final hGap = a.x < b.x ? b.x - (a.x + a.width) : a.x - (b.x + b.width);
    if (hGap >= -4 && hGap <= _gapTolerance) {
      final top = max(a.y, b.y);
      final bottom = min(a.y + a.height, b.y + b.height);
      if (bottom - top >= _minOverlap) {
        return (side: a.x < b.x ? 'right' : 'left', lo: top, hi: bottom);
      }
    }
    final vGap = a.y < b.y ? b.y - (a.y + a.height) : a.y - (b.y + b.height);
    if (vGap >= -4 && vGap <= _gapTolerance) {
      final left = max(a.x, b.x);
      final right = min(a.x + a.width, b.x + b.width);
      if (right - left >= _minOverlap) {
        return (side: a.y < b.y ? 'bottom' : 'top', lo: left, hi: right);
      }
    }
    return null;
  }

  static double _tFor(Room r, String side, double along) {
    final vertical = side == 'left' || side == 'right';
    return vertical
        ? ((along - r.y) / r.height).clamp(0.0, 1.0)
        : ((along - r.x) / r.width).clamp(0.0, 1.0);
  }

  /// A door's current canvas position, derived fresh from [roomA]'s
  /// present rect -- never stale, since nothing about a door's position
  /// is stored in absolute canvas coordinates.
  static ({double x, double y}) doorPosition(Room roomA, Door door) {
    switch (door.side) {
      case 'right':
        return (x: roomA.x + roomA.width, y: roomA.y + door.t * roomA.height);
      case 'top':
        return (x: roomA.x + door.t * roomA.width, y: roomA.y);
      case 'bottom':
        return (
          x: roomA.x + door.t * roomA.width,
          y: roomA.y + roomA.height
        );
      case 'left':
      default:
        return (x: roomA.x, y: roomA.y + door.t * roomA.height);
    }
  }

  /// Unit vector pointing from [side] of a room into that room.
  static PlanPoint inwardNormal(String side) => switch (side) {
        'left' => (x: 1.0, y: 0.0),
        'right' => (x: -1.0, y: 0.0),
        'top' => (x: 0.0, y: 1.0),
        _ => (x: 0.0, y: -1.0),
      };

  static String oppositeSide(String side) => switch (side) {
        'left' => 'right',
        'right' => 'left',
        'top' => 'bottom',
        _ => 'top',
      };

  /// A door's position and orientation for the facing edge between [a]
  /// and [b], or null if they don't share a wall. Used as a fallback by
  /// the escape route when no door has actually been placed for a given
  /// hop yet.
  static ({double x, double y, bool vertical})? facingDoorFor(Room a, Room b) {
    final fs = facingSide(a, b);
    if (fs == null) return null;
    final temp = Door(doorId: '', roomAId: a.roomId, side: fs.side, t: fs.t);
    final p = doorPosition(a, temp);
    return (x: p.x, y: p.y, vertical: temp.vertical);
  }

  /// Footprint of a placed furniture item in canvas units.
  static Rectangle<double> furnitureRect(Room room, FurniturePlacement f) {
    final fp = furnitureFootprintM(f);
    final w = fp.w * kPxPerMeter;
    final d = fp.d * kPxPerMeter;
    final cx = room.x + f.relX * room.width;
    final cy = room.y + f.relY * room.height;
    return Rectangle(cx - w / 2, cy - d / 2, w, d);
  }

  /// Whether a door of [width] centred at [along] on [side] of [room] has
  /// room to open -- no furniture in the square its leaf sweeps through.
  static bool _doorIsClear(Room room, String side, double along, double width) =>
      _inDoorway(room, side, along, width) == 0;

  /// How many pieces of furniture stand where that door would open. A door
  /// opens over a rug.
  static int _inDoorway(Room room, String side, double along, double width) {
    final depth = width + 0.1 * kPxPerMeter;
    final half = width / 2 + 4;
    final Rectangle<double> zone = switch (side) {
      'left' => Rectangle(room.x, along - half, depth, half * 2),
      'right' => Rectangle(room.x + room.width - depth, along - half, depth, half * 2),
      'top' => Rectangle(along - half, room.y, half * 2, depth),
      _ => Rectangle(along - half, room.y + room.height - depth, half * 2, depth),
    };
    return room.furniture
        .where((f) =>
            furnitureHeightM(f) > 0.05 &&
            furnitureElevationM(f) < 1.9 &&
            furnitureRect(room, f).intersects(zone))
        .length;
  }

  /// Candidate door centres along [lo]..[hi], nearest [preferred] first.
  static Iterable<double> _candidates(
      double lo, double hi, double width, double preferred) sync* {
    final a = lo + width / 2 + 6;
    final b = hi - width / 2 - 6;
    if (a > b) {
      yield (lo + hi) / 2;
      return;
    }
    final start = preferred.clamp(a, b);
    yield start;
    for (var step = 5.0; start - step >= a || start + step <= b; step += 5) {
      if (start - step >= a) yield start - step;
      if (start + step <= b) yield start + step;
    }
  }

  /// Seeds an initial set of doors for a freshly generated layout, one
  /// per pair of rooms that share a wall, slid along that wall to the
  /// spot closest to its middle where the door can open without hitting
  /// furniture on either side. The homeowner can then add, move or
  /// delete doors freely on the Floor Plan Editor.
  static List<Door> computeDoors(List<Room> rooms) {
    final doors = <Door>[];
    for (var i = 0; i < rooms.length; i++) {
      for (var j = i + 1; j < rooms.length; j++) {
        final d = _doorBetween(rooms[i], rooms[j]);
        if (d != null) doors.add(d);
      }
    }
    return doors;
  }

  /// A door in the wall [a] shares with [b] (null if they don't share
  /// one), near a corner as in most homes -- which leaves the middle of
  /// the wall free for a bed head, sofa or worktop -- and where it can
  /// open without hitting furniture on either side.
  static Door? _doorBetween(Room a, Room b) {
    final s = _sharedWall(a, b);
    if (s == null) return null;
    var along = (s.lo + s.hi) / 2;
    final nearCorner = s.lo + kInteriorDoorPx / 2 + 0.15 * kPxPerMeter;
    for (final c in _candidates(s.lo, s.hi, kInteriorDoorPx, nearCorner)) {
      if (_doorIsClear(a, s.side, c, kInteriorDoorPx) &&
          _doorIsClear(b, oppositeSide(s.side), c, kInteriorDoorPx)) {
        along = c;
        break;
      }
    }
    return Door(
      doorId: _uuid.v4(),
      roomAId: a.roomId,
      roomBId: b.roomId,
      side: s.side,
      t: _tFor(a, s.side, along),
    );
  }

  /// The front door of a new layout, in one of [candidates]. Every home has
  /// one: when furniture stands along all the outside walls, the door goes
  /// where the least is in its way and that room is furnished again around it.
  static Door? _frontDoor(List<Room> candidates, List<Room> rooms,
      List<RoomLayoutResult?> layouts, List<Door> doors, Map<int, String> doorSide) {
    final free = exteriorDoorFor(candidates);
    if (free != null) return free;
    final door = exteriorDoorFor(candidates, evenIfBlocked: true);
    if (door == null) return null;
    final i = rooms.indexWhere((r) => r.roomId == door.roomAId);
    _furnishDetected([rooms[i]], [i < layouts.length ? layouts[i] : null],
        doorSide: {0: doorSide[i] ?? 'bottom'},
        keepClear: {0: _doorZones(rooms[i], rooms, [...doors, door])});
    return door;
  }

  /// A front door on an outside wall -- preferably the living room's,
  /// on the bottom wall, wherever it can open freely. Null if furniture
  /// blocks every spot, unless [evenIfBlocked]: then the spot in the first
  /// suitable room with the fewest pieces in the way.
  static Door? exteriorDoorFor(List<Room> rooms, {bool evenIfBlocked = false}) {
    if (rooms.isEmpty) return null;
    const preference = ['Living Room', 'Other', 'Kitchen', 'Bedroom', 'Bathroom'];
    final ordered = [...rooms]..sort((a, b) {
        int rank(Room r) {
          final i = preference.indexOf(roomKind(r.roomType));
          return i == -1 ? preference.length : i;
        }

        return rank(a).compareTo(rank(b));
      });
    final walls = buildWalls(rooms, const []);
    for (final room in ordered) {
      Door? best;
      var fewest = room.furniture.length + 1;
      for (final side in ['bottom', 'left', 'right', 'top']) {
        final vertical = side == 'left' || side == 'right';
        final edge = switch (side) {
          'left' => room.x,
          'right' => room.x + room.width,
          'top' => room.y,
          _ => room.y + room.height,
        };
        final segs = walls.where((w) =>
            w.exterior &&
            w.roomId == room.roomId &&
            w.vertical == vertical &&
            (w.edge - edge).abs() < 1);
        for (final seg in segs) {
          final lo = max(seg.from, vertical ? room.y : room.x);
          final hi = min(seg.to, vertical ? room.y + room.height : room.x + room.width);
          if (hi - lo < kExteriorDoorPx + 20) continue;
          for (final c in _candidates(lo, hi, kExteriorDoorPx, (lo + hi) / 2)) {
            final blocking = _inDoorway(room, side, c, kExteriorDoorPx);
            if (blocking >= fewest) continue;
            fewest = blocking;
            best = Door(
              doorId: _uuid.v4(),
              roomAId: room.roomId,
              side: side,
              t: _tFor(room, side, c),
            );
            if (blocking == 0) return best;
          }
        }
      }
      if (evenIfBlocked && best != null) return best;
    }
    return null;
  }

  // ------------------------------------------------------------ walls
  /// Every wall of the plan, split into exterior pieces (not shared with
  /// another room) and interior pieces (emitted once per shared edge),
  /// with door and window openings cut into them.
  static List<WallSegment> buildWalls(List<Room> rooms, List<Door> doors) {
    final out = <WallSegment>[];
    const tol = 3.0;

    bool insideAnyRoom(double x, double y) => rooms.any((r) =>
        x > r.x + 0.5 &&
        x < r.x + r.width - 0.5 &&
        y > r.y + 0.5 &&
        y < r.y + r.height - 0.5);

    for (var i = 0; i < rooms.length; i++) {
      final r = rooms[i];
      for (final side in ['top', 'bottom', 'left', 'right']) {
        final vertical = side == 'left' || side == 'right';
        final edge = switch (side) {
          'left' => r.x,
          'right' => r.x + r.width,
          'top' => r.y,
          _ => r.y + r.height,
        };
        final s0 = vertical ? r.y : r.x;
        final s1 = vertical ? r.y + r.height : r.x + r.width;

        // Pieces of this edge covered by a neighbour's opposite edge.
        final covers = <({double lo, double hi, int j})>[];
        for (var j = 0; j < rooms.length; j++) {
          if (j == i) continue;
          final o = rooms[j];
          final oEdge = switch (oppositeSide(side)) {
            'left' => o.x,
            'right' => o.x + o.width,
            'top' => o.y,
            _ => o.y + o.height,
          };
          if ((oEdge - edge).abs() > tol) continue;
          final lo = max(s0, vertical ? o.y : o.x);
          final hi = min(s1, vertical ? o.y + o.height : o.x + o.width);
          if (hi - lo > 1) covers.add((lo: lo, hi: hi, j: j));
        }
        final cuts = <double>{s0, s1};
        for (final c in covers) {
          cuts..add(c.lo)..add(c.hi);
        }
        final sorted = cuts.toList()..sort();
        for (var k = 0; k < sorted.length - 1; k++) {
          final lo = sorted[k];
          final hi = sorted[k + 1];
          if (hi - lo < 1) continue;
          final midS = (lo + hi) / 2;
          final cover = covers.where((c) => c.lo <= midS && c.hi >= midS);
          if (cover.isNotEmpty) {
            if (cover.first.j < i) continue; // emitted by the other room
            out.add(_segment(r.roomId, vertical, edge, edge, lo, hi,
                kInteriorWallPx, false, kInteriorWallPx / 2, kInteriorWallPx / 2));
          } else {
            // Exterior: sits fully outside the room; extend the ends at
            // convex corners so neighbouring outside walls meet cleanly.
            final n = inwardNormal(side);
            const t = kExteriorWallPx;
            final centre = edge - (vertical ? n.x : n.y) * t / 2;
            double extend(double at, double dir) {
              final probeS = at + dir * t / 2;
              final probeN = edge - (vertical ? n.x : n.y) * t / 2;
              final inside = vertical
                  ? insideAnyRoom(probeN, probeS)
                  : insideAnyRoom(probeS, probeN);
              return inside ? 0 : t;
            }

            out.add(_segment(r.roomId, vertical, edge, centre, lo, hi, t, true,
                extend(lo, -1), extend(hi, 1)));
          }
        }
      }
    }

    _cutDoors(out, rooms, doors);
    _cutWindows(out, rooms);
    return out;
  }

  static WallSegment _segment(String roomId, bool vertical, double edge,
      double centre, double lo, double hi, double thickness, bool exterior,
      double extLo, double extHi) {
    final a = vertical ? (x: centre, y: lo - extLo) : (x: lo - extLo, y: centre);
    final b = vertical ? (x: centre, y: hi + extHi) : (x: hi + extHi, y: centre);
    return WallSegment(
      a: a,
      b: b,
      exterior: exterior,
      vertical: vertical,
      thickness: thickness,
      edge: edge,
      roomId: roomId,
    );
  }

  static void _cutDoors(
      List<WallSegment> walls, List<Room> rooms, List<Door> doors) {
    final byId = {for (final r in rooms) r.roomId: r};
    for (final d in doors) {
      final roomA = byId[d.roomAId];
      if (roomA == null) continue;
      final p = doorPosition(roomA, d);
      final exterior = d.roomBId == null;
      final width = exterior ? kExteriorDoorPx : kInteriorDoorPx;
      final along = d.vertical ? p.y : p.x;
      final edge = d.vertical ? p.x : p.y;
      // Cut the doorway out of EVERY wall piece on this line that reaches
      // into it, not just the first: at a corner the neighbouring room's
      // wall is extended to meet this one, and a door near that corner
      // was left with a piece of that wall standing in the doorway.
      final dLo = along - width / 2, dHi = along + width / 2;
      final reaching = walls
          .where((w) =>
              w.vertical == d.vertical &&
              (w.edge - edge).abs() < 3 &&
              w.to > dLo + 0.5 &&
              w.from < dHi - 0.5)
          .toList();
      if (reaching.isEmpty) continue;
      // The door belongs to the piece its centre sits on (as before).
      final home = reaching.firstWhere(
          (w) => along >= w.from - 1 && along <= w.to + 1,
          orElse: () => reaching.first);
      // Rooms up to _gapTolerance apart still count as neighbours (the
      // escape route goes through this door), so when they don't quite
      // touch, the other room's own wall facing this one gets the same
      // doorway too -- otherwise it stood right behind the open door.
      final roomB = d.roomBId == null ? null : byId[d.roomBId];
      final bEdge = roomB == null
          ? null
          : switch (d.side) {
              'right' => roomB.x,
              'left' => roomB.x + roomB.width,
              'bottom' => roomB.y,
              _ => roomB.y + roomB.height,
            };
      final through = (bEdge == null || (bEdge - edge).abs() < 3)
          ? const <WallSegment>[]
          : walls.where((w) =>
              w.vertical == d.vertical &&
              (w.edge - bEdge).abs() < 3 &&
              w.to > dLo + 0.5 &&
              w.from < dHi - 0.5);
      for (final s in [...reaching, ...through]) {
        final lo = max(s.from, dLo);
        final hi = min(s.to, dHi);
        s.openings.add(WallOpening(
          start: lo,
          end: hi,
          isDoor: true,
          exterior: exterior,
          doorId: d.doorId,
          swing: inwardNormal(d.side),
          leaf: s == home,
        ));
      }
    }
  }

  static void _cutWindows(List<WallSegment> walls, List<Room> rooms) {
    final byId = {for (final r in rooms) r.roomId: r};
    for (final w in walls.where((w) => w.exterior)) {
      final room = byId[w.roomId];
      if (room == null) continue;
      // Only the part of the wall along the room itself, not the corner
      // extensions.
      final lo = max(w.from, w.vertical ? room.y : room.x) + 0.35 * kPxPerMeter;
      final hi = min(w.to, w.vertical ? room.y + room.height : room.x + room.width) -
          0.35 * kPxPerMeter;
      final len = hi - lo;
      final width = (roomKind(room.roomType) == 'Bathroom' ? 0.6 : 1.2) * kPxPerMeter;
      if (len < width + 10) continue;
      final count = len >= 5.0 * kPxPerMeter ? 2 : 1;
      for (var k = 0; k < count; k++) {
        final centre = lo + len * (k + 0.5) / count;
        final options = [centre, centre - width, centre + width];
        for (final c in options) {
          final s = c - width / 2;
          final e = c + width / 2;
          if (s < lo || e > hi) continue;
          final clash = w.openings.any((o) =>
              s < o.end + 0.3 * kPxPerMeter && e > o.start - 0.3 * kPxPerMeter);
          if (clash) continue;
          w.openings.add(WallOpening(start: s, end: e, isDoor: false));
          break;
        }
      }
    }
  }

  // ------------------------------------------------------------ hazards
  /// Where each of [hazards] (all in [room]) should be drawn, as 0..1
  /// fractions of the room. A hazard the homeowner dragged stays where
  /// they put it; otherwise it's pinned onto the object the AI said it's
  /// next to -- the stove for unattended cooking, the basin for exposed
  /// wiring near water, the doorway for a blocked exit -- so it follows
  /// that furniture if it's moved. Several hazards on the same object
  /// are spread out side by side instead of stacking.
  ///
  /// Pass [allRooms] (the whole plan) so a hazard anchored to a window can
  /// be pinned on one of the room's actual windows.
  static Map<String, PlanPoint> resolveHazardPositions(
      Room room, List<Door> doors, List<Hazard> hazards,
      {List<Room>? allRooms}) {
    final out = <String, PlanPoint>{};
    final groups = <String, List<Hazard>>{};
    for (final h in hazards) {
      if (h.manuallyPlaced || h.anchor == null) {
        out[h.hazardId] = (x: h.relX, y: h.relY);
      } else {
        groups.putIfAbsent(h.anchor!, () => []).add(h);
      }
    }
    final w = room.width / kPxPerMeter;
    final hM = room.height / kPxPerMeter;
    PlanPoint rel(double xM, double yM) => (
          x: (xM / w).clamp(0.04, 0.96),
          y: (yM / hM).clamp(0.04, 0.96),
        );

    for (final entry in groups.entries) {
      final list = entry.value;
      const spread = 0.5;
      double offset(int k) => (k - (list.length - 1) / 2) * spread;
      final anchor = _anchorPoint(room, doors, entry.key, allRooms);
      for (var k = 0; k < list.length; k++) {
        final h = list[k];
        if (anchor == null) {
          out[h.hazardId] = (x: h.relX, y: h.relY);
          continue;
        }
        final o = offset(k);
        out[h.hazardId] =
            rel(anchor.x + anchor.lateral.x * o, anchor.y + anchor.lateral.y * o);
      }
    }
    _separate(out, hazards.where((h) => !h.manuallyPlaced).map((h) => h.hazardId).toSet(), w, hM);
    return out;
  }

  /// Nudges auto-placed markers ([movable]) apart so no two are closer
  /// than half a metre and they never hide each other.
  static void _separate(Map<String, PlanPoint> rel, Set<String> movable, double w, double h) {
    const minDist = 0.5;
    final ids = rel.keys.toList();
    for (var iter = 0; iter < 12; iter++) {
      var moved = false;
      for (var i = 0; i < ids.length; i++) {
        for (var j = i + 1; j < ids.length; j++) {
          final a = rel[ids[i]]!, b = rel[ids[j]]!;
          var dx = (b.x - a.x) * w, dy = (b.y - a.y) * h;
          var d = sqrt(dx * dx + dy * dy);
          if (d >= minDist) continue;
          if (d < 1e-6) {
            dx = 1;
            dy = 0;
            d = 1;
          }
          final push = (minDist - d) / 2 + 0.01;
          final mi = movable.contains(ids[i]), mj = movable.contains(ids[j]);
          if (!mi && !mj) continue;
          final share = mi && mj ? 1.0 : 2.0;
          PlanPoint shift(PlanPoint p, double sign) => (
                x: (p.x + sign * dx / d * push * share / w).clamp(0.04, 0.96),
                y: (p.y + sign * dy / d * push * share / h).clamp(0.04, 0.96),
              );
          if (mi) rel[ids[i]] = shift(a, -1);
          if (mj) rel[ids[j]] = shift(b, 1);
          moved = true;
        }
      }
      if (!moved) break;
    }
  }

  /// A point (metres, room-local) for [anchor], plus the direction to
  /// spread several markers along.
  static ({double x, double y, PlanPoint lateral})? _anchorPoint(
      Room room, List<Door> doors, String anchor, List<Room>? allRooms) {
    final w = room.width / kPxPerMeter;
    final h = room.height / kPxPerMeter;
    final types = kHazardAnchorTypes[anchor];
    if (types != null) {
      for (final type in types) {
        final f = room.furniture
            .where((f) => canonicalFurnitureType(f.icon) == type)
            .firstOrNull;
        if (f == null) continue;
        final fp = furnitureFootprintM(f);
        final cx = f.relX * w;
        final cy = f.relY * h;
        // On the item, towards its front edge (the side facing the room).
        final front = switch (f.rotation % 360) {
          90 => (x: -1.0, y: 0.0),
          180 => (x: 0.0, y: -1.0),
          270 => (x: 1.0, y: 0.0),
          _ => (x: 0.0, y: 1.0),
        };
        final reach = (front.x != 0 ? fp.w : fp.d) / 2 * 0.55;
        return (
          x: cx + front.x * reach,
          y: cy + front.y * reach,
          lateral: (x: front.y.abs(), y: front.x.abs()),
        );
      }
      return null;
    }
    switch (anchor) {
      case 'door':
        // Prefer the way out of the house, then any door on this room.
        final own = doors.where((d) => d.roomAId == room.roomId).toList()
          ..sort((a, b) =>
              (a.roomBId == null ? 0 : 1).compareTo(b.roomBId == null ? 0 : 1));
        if (own.isEmpty) return null;
        final d = own.first;
        final p = doorPosition(room, d);
        final n = inwardNormal(d.side);
        return (
          x: (p.x - room.x) / kPxPerMeter + n.x * 0.6,
          y: (p.y - room.y) / kPxPerMeter + n.y * 0.6,
          lateral: (x: n.y.abs(), y: n.x.abs()),
        );
      case 'ceiling':
        return (x: w / 2, y: h / 2, lateral: (x: 1.0, y: 0.0));
      case 'window':
        // Just inside the middle of one of this room's windows.
        if (allRooms != null) {
          for (final wall in buildWalls(allRooms, doors)) {
            if (wall.roomId != room.roomId) continue;
            for (final o in wall.openings.where((o) => !o.isDoor)) {
              final along = (o.start + o.end) / 2;
              final side = wall.vertical
                  ? (wall.edge <= room.x + 1 ? 'left' : 'right')
                  : (wall.edge <= room.y + 1 ? 'top' : 'bottom');
              final n = inwardNormal(side);
              final px = wall.vertical ? wall.edge : along;
              final py = wall.vertical ? along : wall.edge;
              return (
                x: (px - room.x) / kPxPerMeter + n.x * 0.4,
                y: (py - room.y) / kPxPerMeter + n.y * 0.4,
                lateral: (x: n.y.abs(), y: n.x.abs()),
              );
            }
          }
        }
        // No window on the plan: fall back to a wall without a door.
        continue wall;
      wall:
      case 'wall':
        // Middle of a wall with no doorway on it, just inside the room.
        final sidesWithDoor = doors
            .where((d) => d.roomAId == room.roomId)
            .map((d) => d.side)
            .toSet();
        for (final side in ['left', 'right', 'top', 'bottom']) {
          if (sidesWithDoor.contains(side)) continue;
          return switch (side) {
            'left' => (x: 0.25, y: h / 2, lateral: (x: 0.0, y: 1.0)),
            'right' => (x: w - 0.25, y: h / 2, lateral: (x: 0.0, y: 1.0)),
            'top' => (x: w / 2, y: 0.25, lateral: (x: 1.0, y: 0.0)),
            _ => (x: w / 2, y: h - 0.25, lateral: (x: 1.0, y: 0.0)),
          };
        }
        return (x: 0.25, y: h / 2, lateral: (x: 0.0, y: 1.0));
    }
    return null;
  }

  // ------------------------------------------------------- escape route
  /// Where [room] leads out of the house: its outside doors, or -- if it
  /// has none yet -- the wall nearest the edge of the plot; each with a
  /// point outside.
  static List<({PlanPoint door, PlanPoint outside})> waysOut(Room room, List<Door> doors) {
    var exterior =
        doors.where((d) => d.roomAId == room.roomId && d.roomBId == null).toList();
    if (exterior.isEmpty) {
      final distances = {
        'left': room.x,
        'top': room.y,
        'right': kCanvasWidth - (room.x + room.width),
        'bottom': kCanvasHeight - (room.y + room.height),
      };
      final side = distances.entries.reduce((a, b) => a.value <= b.value ? a : b).key;
      exterior = [Door(doorId: '', roomAId: room.roomId, side: side, t: 0.5)];
    }
    return [
      for (final d in exterior)
        () {
          final p = doorPosition(room, d);
          final n = inwardNormal(d.side);
          return (
            door: (x: p.x, y: p.y),
            outside: (x: p.x - n.x * 1.2 * kPxPerMeter, y: p.y - n.y * 1.2 * kPxPerMeter),
          );
        }(),
    ];
  }

  /// The escape route as drawable polylines: from each room straight to its
  /// doorway, on from doorway to doorway round the furniture, and out
  /// through the exit room's outside door to a point beyond the wall.
  static EscapeRouteGeometry routeGeometry(
      List<Room> rooms, List<Door> doors, Map<String, List<String>> routes) {
    final byId = {for (final r in rooms) r.roomId: r};
    final ways = {
      for (final id in {for (final route in routes.values) route.last})
        if (byId[id] != null) id: waysOut(byId[id]!, doors),
    };
    if (ways.isEmpty) return const EscapeRouteGeometry([], []);
    final graph = EscapeRouteService.walkGraph(rooms, doors);
    final paths = <List<PlanPoint>>[];
    for (final route in routes.values) {
      final out = ways[route.last];
      if (out == null || !route.every(graph.rooms.containsKey)) continue;
      // Nobody starts out in a hallway that is itself the way out.
      if (route.length == 1 && byId[route.first]!.roomType == kHallway) continue;
      final path =
          graph.along(route, graph.start(route.first), [for (final w in out) w.door]);
      if (path.isEmpty) continue;
      paths.add([...path, out.firstWhere((w) => w.door == path.last).outside]);
    }
    return EscapeRouteGeometry(paths, [for (final w in ways.values) ...w.map((x) => x.outside)]);
  }
}

/// Places furniture inside a room measured in metres -- against walls,
/// without overlaps and outside door swings -- then converts the result
/// into FurniturePlacements. Items only collide when their height ranges
/// overlap too, so a hob on a worktop or wall cabinets above it can share
/// floor space.
class _Placer {
  final double w;
  final double h;
  final List<Rectangle<double>> keepClear;
  final items = <_PlacedItem>[];
  static const _uuid = Uuid();

  /// Clearance between an item and the wall line (half an interior wall
  /// plus a hair), so items sit visibly against the wall.
  static const gap = 0.08;

  /// Anything mounted this high clears door swings.
  static const _aboveDoors = 1.9;

  _Placer(this.w, this.h, [this.keepClear = const []]);

  static int _rotFor(String wall) =>
      switch (wall) { 'right' => 90, 'bottom' => 180, 'left' => 270, _ => 0 };

  /// Footprint on the plan (x extent, y extent) of an item w x d at [rot].
  static ({double w, double d}) _foot(double w, double d, int rot) =>
      rot % 180 == 0 ? (w: w, d: d) : (w: d, d: w);

  _PlacedItem _item(String type, double cx, double cy, int rot,
      {double? w, double? d, double? height, double? elevation, String? label,
      List<double>? imageBox}) {
    final def = furnitureDef(type);
    return _PlacedItem(type, cx, cy, rot, w ?? def.w, d ?? def.d, height ?? def.h,
        elevation ?? def.elevation, label, imageBox);
  }

  bool _inside(_PlacedItem it) {
    final f = it.footprint;
    return it.cx - f.w / 2 >= gap - 0.001 &&
        it.cx + f.w / 2 <= w - gap + 0.001 &&
        it.cy - f.d / 2 >= gap - 0.001 &&
        it.cy + f.d / 2 <= h - gap + 0.001;
  }

  /// Appliances fitted into a run of base cabinets (under or in the
  /// worktop) rather than standing beside it.
  static const _builtIn = {
    'oven', 'dishwasher', 'washer', 'dryer', 'kitchen-sink', 'stove', 'fridge', 'bin',
  };

  /// [builtIn]: [it] was seen in the photo, so a built-in appliance may
  /// sit inside a worktop run it was seen in.
  /// Whether the item leaves the doors free to open: a rug or something high
  /// on the wall always does.
  bool _clearsDoors(_PlacedItem it) =>
      it.height <= 0.05 ||
      it.elevation >= _aboveDoors ||
      !keepClear.any((o) {
        final x = it.rect.intersection(o);
        return x != null && x.width > 0.01 && x.height > 0.01;
      });

  bool _fits(_PlacedItem it, {bool builtIn = false}) {
    if (!_inside(it)) return false;
    final me = it.rect;
    bool hits(Rectangle<double> o) {
      final x = me.intersection(o);
      return x != null && x.width > 0.01 && x.height > 0.01;
    }

    if (!_clearsDoors(it)) return false;
    for (final o in items) {
      if (builtIn &&
          ((o.type == 'kitchen-base' && _builtIn.contains(it.type)) ||
              (it.type == 'kitchen-base' && _builtIn.contains(o.type)))) {
        continue;
      }
      // Different heights (e.g. a hob on a worktop, wall cabinets above
      // it) can share floor space.
      final vertical = min(it.elevation + it.height, o.elevation + o.height) -
          max(it.elevation, o.elevation);
      if (vertical > 0.1 && hits(o.rect)) return false;
    }
    return true;
  }

  _PlacedItem _clamped(_PlacedItem it) {
    final f = it.footprint;
    return it.at(
      it.cx.clamp(gap + f.w / 2, max(gap + f.w / 2, w - gap - f.w / 2)).toDouble(),
      it.cy.clamp(gap + f.d / 2, max(gap + f.d / 2, h - gap - f.d / 2)).toDouble(),
    );
  }

  /// Centre of an item with its back against [wall], [along] metres from
  /// that wall's start (left end for top/bottom, top end for left/right).
  (double, double) _onWall(double itemW, double itemD, String wall, double along) {
    final f = _foot(itemW, itemD, _rotFor(wall));
    return switch (wall) {
      'top' => (along, gap + f.d / 2),
      'bottom' => (along, h - gap - f.d / 2),
      'left' => (gap + f.w / 2, along),
      _ => (w - gap - f.w / 2, along),
    };
  }

  /// Puts [type] with its back against [wall] at [along]. If that spot is
  /// taken and [slide] is set, the nearest free spot along the same wall
  /// is used; with [anyWall], the other walls are tried after that.
  ({double cx, double cy, int rot, String wall})? wall(String type, String wall, double along,
      {bool slide = true, bool anyWall = false}) {
    final def = furnitureDef(type);
    final walls = [wall, if (anyWall) ...['top', 'bottom', 'left', 'right'].where((x) => x != wall)];
    for (final wl in walls) {
      final rot = _rotFor(wl);
      final length = wl == 'top' || wl == 'bottom' ? w : h;
      final start = wl == wall ? along : length / 2;
      final tries = [start];
      if (slide) {
        for (var d = 0.1; d < length; d += 0.1) {
          tries..add(start - d)..add(start + d);
        }
      }
      for (final a in tries) {
        final (cx, cy) = _onWall(def.w, def.d, wl, a);
        final it = _item(type, cx, cy, rot);
        if (_fits(it)) {
          items.add(it);
          return (cx: cx, cy: cy, rot: rot, wall: wl);
        }
      }
    }
    return null;
  }

  /// Places [type] centred at ([cx], [cy]); with [search], the nearest
  /// free spot around it is used if that one is taken.
  bool free(String type, double cx, double cy, int rot, {bool search = false}) {
    final base = _clamped(_item(type, cx, cy, rot));
    final tries = <_PlacedItem>[base];
    if (search) {
      for (var r = 0.15; r <= 1.5; r += 0.15) {
        for (var k = 0; k < 8; k++) {
          final a = k * pi / 4;
          tries.add(_clamped(base.at(cx + cos(a) * r, cy + sin(a) * r)));
        }
      }
    }
    for (final it in tries) {
      if (_fits(it)) {
        items.add(it);
        return true;
      }
    }
    return false;
  }

  /// The wall with the most length not taken by a doorway.
  String freestWall(List<String> walls) {
    double free(String wl) {
      final horizontal = wl == 'top' || wl == 'bottom';
      final band = switch (wl) {
        'top' => Rectangle(0.0, 0.0, w, 0.7),
        'bottom' => Rectangle(0.0, h - 0.7, w, 0.7),
        'left' => Rectangle(0.0, 0.0, 0.7, h),
        _ => Rectangle(w - 0.7, 0.0, 0.7, h),
      };
      var length = horizontal ? w : h;
      for (final z in keepClear) {
        final x = band.intersection(z);
        if (x != null) length -= horizontal ? x.width : x.height;
      }
      return length;
    }

    return walls.reduce((a, b) => free(b) > free(a) + 0.01 ? b : a);
  }

  /// An item the AI located in the photo, at its real size: kept where it
  /// was seen (flush with its wall when it's against one). If that spot
  /// is taken it slides along its wall -- or, standing free, moves a
  /// little -- to the nearest free spot; it is never left out.
  void detected(DetectedFurniture d) {
    final rot = d.rotation % 360;
    final def = furnitureDef(d.type);
    final iw = min(d.widthM ?? def.w, (rot % 180 == 0 ? w : h) - 2 * gap);
    final idp = min(d.depthM ?? def.d, (rot % 180 == 0 ? h : w) - 2 * gap);
    var cx = d.relX * w;
    var cy = d.relY * h;
    final f = _foot(iw, idp, rot);
    // Flush with the wall its back is against.
    final wallName = switch (rot) { 90 => 'right', 180 => 'bottom', 270 => 'left', _ => 'top' };
    final nearWall = switch (wallName) {
      'top' => cy - f.d / 2 < 0.6,
      'bottom' => h - (cy + f.d / 2) < 0.6,
      'left' => cx - f.w / 2 < 0.6,
      _ => w - (cx + f.w / 2) < 0.6,
    };
    final onWall = d.againstWall || nearWall;
    if (onWall) {
      switch (wallName) {
        case 'top':
          cy = gap + f.d / 2;
        case 'bottom':
          cy = h - gap - f.d / 2;
        case 'left':
          cx = gap + f.w / 2;
        default:
          cx = w - gap - f.w / 2;
      }
    }
    final base = _clamped(_item(d.type, cx, cy, rot,
        w: iw,
        d: idp,
        height: d.heightM,
        elevation: d.elevationM,
        label: d.label,
        imageBox: d.imageBox));
    final tries = <_PlacedItem>[base];
    // Along its wall first (anywhere on it), then a little out from it.
    for (var r = 0.1; r <= max(w, h); r += 0.1) {
      if (onWall) {
        final alongX = wallName == 'top' || wallName == 'bottom';
        tries
          ..add(_clamped(alongX ? base.at(base.cx - r, base.cy) : base.at(base.cx, base.cy - r)))
          ..add(_clamped(alongX ? base.at(base.cx + r, base.cy) : base.at(base.cx, base.cy + r)));
      } else {
        for (var k = 0; k < 8; k++) {
          final a = k * pi / 4;
          tries.add(_clamped(base.at(base.cx + cos(a) * r, base.cy + sin(a) * r)));
        }
      }
    }
    // In a room too full for it, it may touch other furniture but not a door.
    items.add(tries.firstWhere((t) => _fits(t, builtIn: true),
        orElse: () => tries.firstWhere(_clearsDoors, orElse: () => base)));
  }

  List<FurniturePlacement> build() => items
      .map((i) => FurniturePlacement(
            furnitureId: _uuid.v4(),
            icon: i.type,
            relX: i.cx / w,
            relY: i.cy / h,
            rotation: i.rot,
            widthM: i.imageBox == null ? null : i.w,
            depthM: i.imageBox == null ? null : i.d,
            heightM: i.imageBox == null ? null : i.height,
            elevationM: i.imageBox == null ? null : i.elevation,
            label: i.label,
            imageBox: i.imageBox,
          ))
      .toList();
}

class _PlacedItem {
  final String type;
  final double cx, cy;
  final int rot;
  final double w, d, height, elevation;
  final String? label;
  final List<double>? imageBox;

  const _PlacedItem(this.type, this.cx, this.cy, this.rot, this.w, this.d, this.height,
      this.elevation, this.label, this.imageBox);

  ({double w, double d}) get footprint => _Placer._foot(w, d, rot);

  Rectangle<double> get rect {
    final f = footprint;
    return Rectangle(cx - f.w / 2, cy - f.d / 2, f.w, f.d);
  }

  _PlacedItem at(double x, double y) =>
      _PlacedItem(type, x, y, rot, w, d, height, elevation, label, imageBox);
}
