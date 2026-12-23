// 2D floor plan (Use Cases 4.3.8-4.3.12), drawn in the style of the
// open-source house-planner project: grid paper, a lawn plot, thick grey
// walls with white door gaps and swing arcs, glazed windows, to-scale
// architectural furniture symbols, room name + area labels and
// dimension chains. Hazard and appliance markers sit on top.
//
// The whole plan is one CustomPainter in canvas units (see
// FloorPlanService: kPxPerMeter units per metre) inside an
// InteractiveViewer for pan/zoom. One GestureDetector in the same
// coordinate space does all hit-testing, so taps/drags land on the right
// object at any zoom level.

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/floor_plan_service.dart';
import '../../services/furniture_catalog.dart';
import '../../theme/app_theme.dart';
import 'furniture_symbols.dart';

/// What is selected on the plan.
class PlanSelection {
  final String kind; // room | furniture | door | hazard | appliance
  final String id;
  final String? roomId;
  const PlanSelection(this.kind, this.id, {this.roomId});

  @override
  bool operator ==(Object other) =>
      other is PlanSelection && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}

/// Dark blueprint palette (matches the app's graphite UI).
class PlanTheme {
  static const background = Color(0xFF121519);
  static const gridMinor = Color(0xFF181C22);
  static const gridMajor = Color(0xFF222731);
  static const lawn = Color(0xFF16201B);
  static const siteStroke = Color(0xFF3E4654);
  static const ink = Color(0xFFDCE1E9);
  static const inkMuted = Color(0xFF8A909C);
  static const wall = Color(0xFF59606E);
  static const floor = Color(0xFF1B1F26);
  static const accent = Color(0xFFD9B45A);
  static const accentSoft = Color(0x2ED9B45A);
  static const glass = Color(0xFF1E3340);
  // Blue: distinct from every hazard severity colour (red, orange, yellow,
  // green), the green lawn and the gold appliance markers.
  static const route = Color(0xFF5B9BF0);
}

Color severityColor(HazardSeverity s) => switch (s) {
      HazardSeverity.low => AppColors.low,
      HazardSeverity.moderate => AppColors.moderate,
      HazardSeverity.high => AppColors.high,
      HazardSeverity.critical => AppColors.critical,
    };

Room _copyRoom(Room r, {double? x, double? y, double? width, double? height,
        List<FurniturePlacement>? furniture}) =>
    Room(
      roomId: r.roomId,
      planId: r.planId,
      householdId: r.householdId,
      roomType: r.roomType,
      x: x ?? r.x,
      y: y ?? r.y,
      width: width ?? r.width,
      height: height ?? r.height,
      photoBase64: r.photoBase64,
      furniture: furniture ?? r.furniture,
    );

FurniturePlacement _copyFurniture(FurniturePlacement f, {double? relX, double? relY}) =>
    FurniturePlacement(
      furnitureId: f.furnitureId,
      icon: f.icon,
      relX: relX ?? f.relX,
      relY: relY ?? f.relY,
      size: f.size,
      widthM: f.widthM,
      depthM: f.depthM,
      rotation: f.rotation,
    );

/// Everything the plan draws, with any in-progress drag already applied.
/// Draws [scene] as a PNG picture, framed around the plan with room for
/// the dimension lines (used for the floor plan in the PDF report).
Future<Uint8List?> renderPlanPng(PlanScene scene, {double scale = 2.5}) async {
  final b = scene.bounds;
  if (b == null) return null;
  const margin = 70.0;
  final w = b.right - b.left + 2 * margin, h = b.bottom - b.top + 2 * margin;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(scale);
  canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = PlanTheme.background);
  canvas.translate(margin - b.left, margin - b.top);
  PlanPainter(scene: scene).paint(canvas, Size(b.right + margin, b.bottom + margin));
  final image = await recorder.endRecording().toImage((w * scale).round(), (h * scale).round());
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data?.buffer.asUint8List();
}

class PlanScene {
  final List<Room> rooms;
  final List<Door> doors;
  final List<WallSegment> walls;
  final List<({Hazard hazard, PlanPoint at, String roomId})> hazards;
  final List<({Appliance appliance, PlanPoint at})> appliances;
  final EscapeRouteGeometry? route;
  final String? exitRoomId;
  final Set<String> unreachable;

  PlanScene({
    required this.rooms,
    required this.doors,
    required this.walls,
    required this.hazards,
    required this.appliances,
    required this.route,
    required this.exitRoomId,
    this.unreachable = const {},
  });

  ({double left, double top, double right, double bottom})? get bounds {
    if (rooms.isEmpty) return null;
    return (
      left: rooms.map((r) => r.x).reduce(min),
      top: rooms.map((r) => r.y).reduce(min),
      right: rooms.map((r) => r.x + r.width).reduce(max),
      bottom: rooms.map((r) => r.y + r.height).reduce(max),
    );
  }

  /// Builds the scene from app state, applying drag previews.
  static PlanScene build({
    required AppState appState,
    required bool showHazards,
    Map<String, Room> roomPreview = const {},
    Map<String, ({double relX, double relY})> furniturePreview = const {},
    Map<String, double> doorPreview = const {},
    Map<String, PlanPoint> markerPreview = const {},
  }) {
    final plan = appState.currentFloorPlan!;
    final rooms = appState.currentRooms.map((r) {
      final base = roomPreview[r.roomId] ?? r;
      if (furniturePreview.isEmpty) return base;
      return _copyRoom(base,
          furniture: base.furniture.map((f) {
            final p = furniturePreview[f.furnitureId];
            return p == null ? f : _copyFurniture(f, relX: p.relX, relY: p.relY);
          }).toList());
    }).toList();
    final doors = plan.doors.map((d) {
      final t = doorPreview[d.doorId];
      return t == null
          ? d
          : Door(doorId: d.doorId, roomAId: d.roomAId, roomBId: d.roomBId, side: d.side, t: t);
    }).toList();

    final hazards = <({Hazard hazard, PlanPoint at, String roomId})>[];
    final appliances = <({Appliance appliance, PlanPoint at})>[];
    for (final room in rooms) {
      if (showHazards) {
        final list = appState.hazardsForRoom(room.roomId);
        final pos =
            FloorPlanService.resolveHazardPositions(room, doors, list, allRooms: rooms);
        for (final h in list) {
          final rel = pos[h.hazardId] ?? (x: h.relX, y: h.relY);
          hazards.add((
            hazard: h,
            roomId: room.roomId,
            at: markerPreview[h.hazardId] ??
                (x: room.x + rel.x * room.width, y: room.y + rel.y * room.height),
          ));
        }
      }
      for (final a in appState.appliancesForRoom(room.roomId)) {
        appliances.add((
          appliance: a,
          at: markerPreview[a.applianceId] ??
              (x: room.x + a.relX * room.width, y: room.y + a.relY * room.height),
        ));
      }
    }

    return PlanScene(
      rooms: rooms,
      doors: doors,
      walls: FloorPlanService.buildWalls(rooms, doors),
      hazards: hazards,
      appliances: appliances,
      route: appState.currentEscapePlan == null
          ? null
          : FloorPlanService.routeGeometry(rooms, doors, appState.routesToExit),
      exitRoomId: appState.effectiveExitRoomId,
      unreachable: appState.unreachableRoomIds,
    );
  }
}

class Plan2DView extends StatefulWidget {
  final AppState appState;
  final bool editMode;
  final bool showHazards;
  final bool placingAppliance;
  final PlanSelection? selection;
  final ValueChanged<PlanSelection?> onSelect;
  final void Function(Hazard hazard) onHazardTap;
  final void Function(Appliance appliance) onApplianceTap;
  final void Function(String roomId, double relX, double relY) onPlaceAppliance;

  const Plan2DView({
    super.key,
    required this.appState,
    required this.editMode,
    required this.showHazards,
    required this.placingAppliance,
    required this.selection,
    required this.onSelect,
    required this.onHazardTap,
    required this.onApplianceTap,
    required this.onPlaceAppliance,
  });

  @override
  State<Plan2DView> createState() => _Plan2DViewState();
}

class _Drag {
  final PlanSelection target;
  final String mode; // move | resize
  final PlanPoint start;
  _Drag(this.target, this.mode, this.start);
}

class _Plan2DViewState extends State<Plan2DView> {
  final _controller = TransformationController();
  Size? _fittedTo;

  final Map<String, Room> _roomPreview = {};
  final Map<String, ({double relX, double relY})> _furniturePreview = {};
  final Map<String, double> _doorPreview = {};
  final Map<String, PlanPoint> _markerPreview = {};
  _Drag? _drag;

  late PlanScene _scene;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _fit(Size viewport) {
    final b = _scene.bounds;
    if (b == null) return;
    const pad = 70.0;
    final w = b.right - b.left + pad * 2;
    final h = b.bottom - b.top + pad * 2;
    final s = min(viewport.width / w, viewport.height / h).clamp(0.2, 3.0);
    final cx = (b.left + b.right) / 2;
    final cy = (b.top + b.bottom) / 2;
    _controller.value = Matrix4.identity()
      ..translateByDouble(viewport.width / 2 - cx * s, viewport.height / 2 - cy * s, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
    _fittedTo = viewport;
  }

  void _zoom(double factor, Size viewport) {
    final centre = Offset(viewport.width / 2, viewport.height / 2);
    final m = _controller.value.clone();
    final scenePoint = _controller.toScene(centre);
    final current = m.getMaxScaleOnAxis();
    final next = (current * factor).clamp(0.2, 6.0);
    final f = next / current;
    m
      ..translateByDouble(scenePoint.dx, scenePoint.dy, 0, 1)
      ..scaleByDouble(f, f, 1, 1)
      ..translateByDouble(-scenePoint.dx, -scenePoint.dy, 0, 1);
    _controller.value = m;
  }

  // ------------------------------------------------------- hit testing
  Room? _roomAt(PlanPoint p) {
    for (final r in _scene.rooms.reversed) {
      if (p.x >= r.x && p.x <= r.x + r.width && p.y >= r.y && p.y <= r.y + r.height) {
        return r;
      }
    }
    return null;
  }

  PlanSelection? _hit(PlanPoint p) {
    double dist(PlanPoint a) => sqrt(pow(a.x - p.x, 2) + pow(a.y - p.y, 2));
    for (final h in _scene.hazards.reversed) {
      if (dist(h.at) <= 14) {
        return PlanSelection('hazard', h.hazard.hazardId, roomId: h.roomId);
      }
    }
    for (final a in _scene.appliances.reversed) {
      if (dist(a.at) <= 13) {
        return PlanSelection('appliance', a.appliance.applianceId, roomId: a.appliance.roomId);
      }
    }
    final byId = {for (final r in _scene.rooms) r.roomId: r};
    for (final d in _scene.doors) {
      final ra = byId[d.roomAId];
      if (ra == null) continue;
      final dp = FloorPlanService.doorPosition(ra, d);
      if (dist((x: dp.x, y: dp.y)) <= 22) return PlanSelection('door', d.doorId);
    }
    final sel = widget.selection;
    if (widget.editMode && sel?.kind == 'room') {
      final r = byId[sel!.id];
      if (r != null && dist((x: r.x + r.width, y: r.y + r.height)) <= 16) {
        return PlanSelection('resize', r.roomId, roomId: r.roomId);
      }
    }
    for (final r in _scene.rooms.reversed) {
      for (final f in furnitureDrawOrder(r.furniture).reversed) {
        final rect = FloorPlanService.furnitureRect(r, f);
        if (rect.containsPoint(Point(p.x, p.y))) {
          return PlanSelection('furniture', f.furnitureId, roomId: r.roomId);
        }
      }
    }
    final room = _roomAt(p);
    if (room != null) return PlanSelection('room', room.roomId, roomId: room.roomId);
    return null;
  }

  void _onTap(PlanPoint p) {
    if (widget.placingAppliance) {
      final room = _roomAt(p);
      if (room != null) {
        widget.onPlaceAppliance(
            room.roomId, (p.x - room.x) / room.width, (p.y - room.y) / room.height);
      }
      return;
    }
    final hit = _hit(p);
    if (hit?.kind == 'hazard') {
      final h = _scene.hazards.firstWhere((h) => h.hazard.hazardId == hit!.id).hazard;
      widget.onSelect(hit);
      widget.onHazardTap(h);
      return;
    }
    if (hit?.kind == 'appliance') {
      final a = _scene.appliances.firstWhere((a) => a.appliance.applianceId == hit!.id).appliance;
      widget.onApplianceTap(a);
      return;
    }
    if (hit?.kind == 'resize') {
      widget.onSelect(PlanSelection('room', hit!.id, roomId: hit.id));
      return;
    }
    widget.onSelect(hit);
  }

  // ------------------------------------------------------------- drag
  void _onPanStart(PlanPoint p) {
    final hit = _hit(p);
    if (hit == null) return;
    if (hit.kind == 'resize') {
      _drag = _Drag(PlanSelection('room', hit.id, roomId: hit.id), 'resize', p);
    } else {
      _drag = _Drag(hit, 'move', p);
      if (hit.kind != 'hazard' && hit.kind != 'appliance') widget.onSelect(hit);
    }
  }

  void _onPanUpdate(PlanPoint p) {
    final drag = _drag;
    if (drag == null) return;
    final dx = p.x - drag.start.x;
    final dy = p.y - drag.start.y;
    final app = widget.appState;
    final rooms = {for (final r in app.currentRooms) r.roomId: r};
    final t = drag.target;
    setState(() {
      switch (t.kind) {
        case 'room':
          final r = rooms[t.id];
          if (r == null) return;
          if (drag.mode == 'resize') {
            var w = max(80.0, r.width + dx);
            var h = max(80.0, r.height + dy);
            w = _snap(r.x + w, rooms.values, r.roomId, vertical: true) - r.x;
            h = _snap(r.y + h, rooms.values, r.roomId, vertical: false) - r.y;
            _roomPreview[t.id] = _copyRoom(r, width: w, height: h);
          } else {
            var x = (r.x + dx).clamp(0.0, kCanvasWidth - r.width);
            var y = (r.y + dy).clamp(0.0, kCanvasHeight - r.height);
            final sx = _snap(x, rooms.values, r.roomId, vertical: true);
            final sx2 = _snap(x + r.width, rooms.values, r.roomId, vertical: true) - r.width;
            x = (sx - x).abs() <= (sx2 - x).abs() ? sx : sx2;
            final sy = _snap(y, rooms.values, r.roomId, vertical: false);
            final sy2 = _snap(y + r.height, rooms.values, r.roomId, vertical: false) - r.height;
            y = (sy - y).abs() <= (sy2 - y).abs() ? sy : sy2;
            _roomPreview[t.id] = _copyRoom(r, x: x, y: y);
          }
        case 'furniture':
          final r = rooms[t.roomId];
          final f = r?.furniture.where((f) => f.furnitureId == t.id).firstOrNull;
          if (r == null || f == null) return;
          final fp = furnitureFootprintM(f);
          final hw = fp.w * kPxPerMeter / 2;
          final hd = fp.d * kPxPerMeter / 2;
          const gap = 0.08 * kPxPerMeter;
          var cx = r.x + f.relX * r.width + dx;
          var cy = r.y + f.relY * r.height + dy;
          cx = cx.clamp(r.x + gap + hw, max(r.x + gap + hw, r.x + r.width - gap - hw));
          cy = cy.clamp(r.y + gap + hd, max(r.y + gap + hd, r.y + r.height - gap - hd));
          // Snap flush to a wall when close to it.
          const snap = 0.25 * kPxPerMeter;
          if (cx - hw - r.x < gap + snap) cx = r.x + gap + hw;
          if (r.x + r.width - (cx + hw) < gap + snap) cx = r.x + r.width - gap - hw;
          if (cy - hd - r.y < gap + snap) cy = r.y + gap + hd;
          if (r.y + r.height - (cy + hd) < gap + snap) cy = r.y + r.height - gap - hd;
          _furniturePreview[t.id] =
              (relX: (cx - r.x) / r.width, relY: (cy - r.y) / r.height);
        case 'door':
          final d = app.currentFloorPlan?.doors.where((d) => d.doorId == t.id).firstOrNull;
          final ra = d == null ? null : rooms[d.roomAId];
          if (d == null || ra == null) return;
          final len = d.vertical ? ra.height : ra.width;
          _doorPreview[t.id] = (d.t + (d.vertical ? dy : dx) / len).clamp(0.05, 0.95);
        case 'hazard':
        case 'appliance':
          final r = rooms[t.roomId];
          if (r == null) return;
          final origin = t.kind == 'hazard'
              ? _scene.hazards.where((h) => h.hazard.hazardId == t.id).firstOrNull?.at
              : _scene.appliances.where((a) => a.appliance.applianceId == t.id).firstOrNull?.at;
          final base = _markerOrigin[t.id] ??= origin ?? drag.start;
          _markerPreview[t.id] = (
            x: (base.x + dx).clamp(r.x + 4, r.x + r.width - 4),
            y: (base.y + dy).clamp(r.y + 4, r.y + r.height - 4),
          );
      }
    });
  }

  final Map<String, PlanPoint> _markerOrigin = {};

  /// Snaps a room edge coordinate to another room's edge within 10 units,
  /// so dragged rooms line up and share walls.
  double _snap(double v, Iterable<Room> rooms, String self, {required bool vertical}) {
    var best = v;
    var bestD = 10.0;
    for (final o in rooms) {
      if (o.roomId == self) continue;
      for (final e in vertical ? [o.x, o.x + o.width] : [o.y, o.y + o.height]) {
        final d = (e - v).abs();
        if (d < bestD) {
          bestD = d;
          best = e;
        }
      }
    }
    return best;
  }

  Future<void> _onPanEnd() async {
    final drag = _drag;
    _drag = null;
    if (drag == null) return;
    final app = widget.appState;
    final t = drag.target;
    switch (t.kind) {
      case 'room':
        final p = _roomPreview[t.id];
        if (p != null) await app.updateRoom(p);
        _roomPreview.remove(t.id);
      case 'furniture':
        final p = _furniturePreview[t.id];
        if (p != null) await app.updateFurniturePosition(t.roomId!, t.id, p.relX, p.relY);
        _furniturePreview.remove(t.id);
      case 'door':
        final p = _doorPreview[t.id];
        if (p != null) await app.updateDoorT(t.id, p);
        _doorPreview.remove(t.id);
      case 'hazard':
      case 'appliance':
        final p = _markerPreview[t.id];
        final r = app.currentRooms.where((r) => r.roomId == t.roomId).firstOrNull;
        if (p != null && r != null) {
          final relX = (p.x - r.x) / r.width;
          final relY = (p.y - r.y) / r.height;
          if (t.kind == 'hazard') {
            await app.updateHazardPosition(t.id, relX, relY);
          } else {
            await app.placeApplianceOnFloorPlan(
                applianceId: t.id, roomId: r.roomId, relX: relX, relY: relY);
          }
        }
        _markerPreview.remove(t.id);
        _markerOrigin.remove(t.id);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _scene = PlanScene.build(
      appState: widget.appState,
      showHazards: widget.showHazards,
      roomPreview: _roomPreview,
      furniturePreview: _furniturePreview,
      doorPreview: _doorPreview,
      markerPreview: _markerPreview,
    );

    return LayoutBuilder(builder: (context, c) {
      final viewport = Size(c.maxWidth, c.maxHeight);
      if (_fittedTo == null ||
          (_fittedTo!.width - viewport.width).abs() > 40 ||
          (_fittedTo!.height - viewport.height).abs() > 40) {
        _fit(viewport);
      }
      final edit = widget.editMode;
      return Stack(
        children: [
          Positioned.fill(
            child: Container(color: PlanTheme.background),
          ),
          InteractiveViewer(
            transformationController: _controller,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            minScale: 0.2,
            maxScale: 6,
            panEnabled: !edit,
            scaleEnabled: !edit,
            child: SizedBox(
              width: kCanvasWidth,
              height: kCanvasHeight,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                // Measure drags from where the finger went down, so the
                // dragged item stays under it.
                dragStartBehavior: DragStartBehavior.down,
                onTapUp: (d) => _onTap((x: d.localPosition.dx, y: d.localPosition.dy)),
                onPanStart: edit
                    ? (d) => _onPanStart((x: d.localPosition.dx, y: d.localPosition.dy))
                    : null,
                onPanUpdate: edit
                    ? (d) => _onPanUpdate((x: d.localPosition.dx, y: d.localPosition.dy))
                    : null,
                onPanEnd: edit ? (_) => _onPanEnd() : null,
                child: CustomPaint(
                  size: const Size(kCanvasWidth, kCanvasHeight),
                  painter: PlanPainter(
                    scene: _scene,
                    selection: widget.selection,
                    editMode: edit,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 10,
            bottom: 10,
            child: _ViewControls(
              onZoomIn: () => _zoom(1.25, viewport),
              onZoomOut: () => _zoom(0.8, viewport),
              onFit: () => setState(() => _fit(viewport)),
            ),
          ),
        ],
      );
    });
  }
}

class _ViewControls extends StatelessWidget {
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  const _ViewControls({required this.onZoomIn, required this.onZoomOut, required this.onFit});

  @override
  Widget build(BuildContext context) {
    Widget b(IconData icon, String tip, VoidCallback onTap) => Tooltip(
          message: tip,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: Icon(icon, size: 18, color: PlanTheme.ink),
            ),
          ),
        );
    return Material(
      color: AppColors.cardHi,
      elevation: 1.5,
      borderRadius: BorderRadius.circular(10),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        b(Icons.remove_rounded, 'Zoom out', onZoomOut),
        b(Icons.add_rounded, 'Zoom in', onZoomIn),
        b(Icons.fit_screen_outlined, 'Fit plan', onFit),
      ]),
    );
  }
}

// ======================================================================
// Painter
// ======================================================================

class PlanPainter extends CustomPainter {
  final PlanScene scene;
  final PlanSelection? selection;
  final bool editMode;

  // ---- Fire Drill overlay (all optional; when [fireActive] is false this
  // painter behaves exactly as the normal floor-plan painter). ----------
  /// True while the Fire Drill simulation is driving this painter.
  final bool fireActive;

  /// roomId -> how engulfed the room is (0..1), drawn as spreading smoke
  /// and flames.
  final Map<String, double> fireByRoom;

  /// The room the fire started in (gets a flame marker).
  final String? ignitionRoomId;

  /// Rooms that are still clear but can no longer reach the exit.
  final Set<String> cutOffRooms;

  /// The live, rerouted escape path to draw instead of [scene.route] while
  /// the simulation runs (null = everyone is cut off, so nothing is drawn).
  final EscapeRouteGeometry? fireRoute;

  PlanPainter({
    required this.scene,
    this.selection,
    this.editMode = false,
    this.fireActive = false,
    this.fireByRoom = const {},
    this.ignitionRoomId,
    this.cutOffRooms = const {},
    this.fireRoute,
  });

  static const _mmToPx = kPxPerMeter / 1000;

  @override
  void paint(Canvas canvas, Size size) {
    _grid(canvas, size);
    final b = scene.bounds;
    if (b == null) return;
    _site(canvas, b);
    _floors(canvas);
    _furniture(canvas);
    // Smoke/flames sit over the floor and furniture but under the walls and
    // labels, so the plan's structure stays readable as the fire spreads.
    if (fireActive) _fireOverlay(canvas);
    _walls(canvas);
    _labels(canvas);
    _dimensions(canvas, b);
    final route = fireActive ? fireRoute : scene.route;
    if (route != null) {
      _route(canvas, route, color: fireActive ? AppColors.good : PlanTheme.route);
    }
    _appliances(canvas);
    if (fireActive) {
      _fireMarkers(canvas);
    } else {
      _hazards(canvas);
    }
    _selectionOverlay(canvas);
  }

  // ---------------------------------------------------------- fire drill
  void _fireOverlay(Canvas canvas) {
    for (final r in scene.rooms) {
      final rect = Rect.fromLTWH(r.x, r.y, r.width, r.height);
      final v = (fireByRoom[r.roomId] ?? 0).clamp(0.0, 1.0);
      if (v > 0) {
        // Smoke darkens first, then glows orange->red as the room becomes
        // fully involved.
        canvas.drawRect(
            rect, Paint()..color = Colors.black.withValues(alpha: 0.28 * v));
        final glow = Color.lerp(AppColors.high, AppColors.critical, v)!;
        canvas.drawRect(
            rect, Paint()..color = glow.withValues(alpha: 0.20 + 0.42 * v));
        // Diagonal hatch keeps a burning room obvious even on a greyscale
        // print-out of the plan.
        _hatch(canvas, rect, glow.withValues(alpha: 0.5 * v));
      } else if (cutOffRooms.contains(r.roomId)) {
        // Still clear, but no way out: a warning zone.
        canvas.drawRect(rect,
            Paint()..color = AppColors.moderate.withValues(alpha: 0.16));
      }
    }
  }

  void _hatch(Canvas canvas, Rect rect, Color color) {
    canvas.save();
    canvas.clipRect(rect);
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.4;
    const gap = 14.0;
    for (double x = rect.left - rect.height; x < rect.right; x += gap) {
      canvas.drawLine(Offset(x, rect.top), Offset(x + rect.height, rect.bottom), p);
    }
    canvas.restore();
  }

  void _fireMarkers(Canvas canvas) {
    // The ignition point: a flame badge.
    final ignition = scene.rooms.where((r) => r.roomId == ignitionRoomId).firstOrNull;
    if (ignition != null) {
      _iconBadge(canvas, Offset(ignition.centerX, ignition.centerY),
          Icons.local_fire_department_rounded, AppColors.critical, 15);
    }
    // Trapped rooms: a bold warning badge.
    for (final r in scene.rooms) {
      if (!cutOffRooms.contains(r.roomId)) continue;
      _iconBadge(canvas, Offset(r.centerX, r.centerY + 20),
          Icons.warning_amber_rounded, AppColors.moderate, 12);
    }
  }

  void _iconBadge(Canvas canvas, Offset c, IconData icon, Color color, double r) {
    canvas.drawCircle(c, r + 2.5, Paint()..color = PlanTheme.background);
    canvas.drawCircle(c, r, Paint()..color = color);
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            fontSize: r * 1.3,
            color: Colors.white),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  void _grid(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = PlanTheme.background);
    final minor = Paint()
      ..color = PlanTheme.gridMinor
      ..strokeWidth = 0.6;
    final major = Paint()
      ..color = PlanTheme.gridMajor
      ..strokeWidth = 0.8;
    const step = 0.5 * kPxPerMeter;
    var i = 0;
    for (double x = 0; x <= size.width; x += step, i++) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), i % 5 == 0 ? major : minor);
    }
    i = 0;
    for (double y = 0; y <= size.height; y += step, i++) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), i % 5 == 0 ? major : minor);
    }
  }

  void _site(Canvas canvas, ({double left, double top, double right, double bottom}) b) {
    const m = 2.5 * kPxPerMeter;
    final r = Rect.fromLTRB(b.left - m, b.top - m, b.right + m, b.bottom + m * 1.4);
    canvas.drawRect(r, Paint()..color = PlanTheme.lawn);
    canvas.drawPath(
      _dash(Path()..addRect(r), 9, 5),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = PlanTheme.siteStroke
        ..strokeWidth = 1,
    );
  }

  void _floors(Canvas canvas) {
    for (final r in scene.rooms) {
      final rect = Rect.fromLTWH(r.x, r.y, r.width, r.height);
      canvas.drawRect(rect, Paint()..color = PlanTheme.floor);
      if (selection?.kind == 'room' && selection!.id == r.roomId) {
        canvas.drawRect(rect, Paint()..color = PlanTheme.accentSoft);
      }
      // A room with no door to the exit: tint it and outline it in red so the
      // user knows to add a door.
      if (scene.unreachable.contains(r.roomId)) {
        canvas.drawRect(rect, Paint()..color = AppColors.critical.withValues(alpha: 0.12));
        canvas.drawPath(
          _dash(Path()..addRect(rect.deflate(3)), 10, 6),
          Paint()
            ..style = PaintingStyle.stroke
            ..color = AppColors.critical.withValues(alpha: 0.85)
            ..strokeWidth = 2,
        );
      }
    }
  }

  void _furniture(Canvas canvas) {
    for (final r in scene.rooms) {
      for (final f in furnitureDrawOrder(r.furniture)) {
        final def = furnitureDef(f.icon);
        final w = (f.widthM ?? def.w) * 1000;
        final d = (f.depthM ?? def.d) * 1000;
        final cx = r.x + f.relX * r.width, cy = r.y + f.relY * r.height;
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(f.rotation * pi / 180);
        canvas.scale(_mmToPx);
        paintFurnitureSymbol(canvas, def.type, w, d,
            mainStroke: 0.9 / _mmToPx, thinStroke: 0.55 / _mmToPx);
        canvas.restore();
        // Items without a symbol of their own carry their name.
        if (def.type == 'other' && f.label != null) {
          final tp = TextPainter(
            text: TextSpan(
                text: f.label,
                style: const TextStyle(color: PlanTheme.ink, fontSize: 7.5, height: 1.1)),
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
            maxLines: 2,
            ellipsis: '…',
          )..layout(maxWidth: max(30.0, (f.rotation % 180 == 0 ? w : d) * _mmToPx));
          tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
        }
      }
    }
  }

  /// Wall pieces between openings, as rectangles.
  Iterable<Rect> _wallPieces(WallSegment w) sync* {
    final cuts = [...w.openings]..sort((a, b) => a.start.compareTo(b.start));
    var s = w.from;
    for (final o in cuts) {
      if (o.start > s) yield _rect(w, s, o.start);
      s = max(s, o.end);
    }
    if (w.to > s) yield _rect(w, s, w.to);
  }

  Rect _rect(WallSegment w, double s, double e) {
    final t = w.thickness / 2;
    return w.vertical
        ? Rect.fromLTRB(w.a.x - t, s, w.a.x + t, e)
        : Rect.fromLTRB(s, w.a.y - t, e, w.a.y + t);
  }

  void _walls(Canvas canvas) {
    final outline = Paint()..color = PlanTheme.ink;
    final fill = Paint()..color = PlanTheme.wall;
    final pieces = [for (final w in scene.walls) ..._wallPieces(w)];
    for (final p in pieces) {
      canvas.drawRect(p.inflate(1.1), outline);
    }
    for (final p in pieces) {
      canvas.drawRect(p, fill);
    }
    for (final w in scene.walls) {
      for (final o in w.openings) {
        o.isDoor ? _door(canvas, w, o) : _window(canvas, w, o);
      }
    }
  }

  void _door(Canvas canvas, WallSegment w, WallOpening o) {
    final gap = _rect(w, o.start, o.end);
    canvas.drawRect(gap, Paint()..color = PlanTheme.floor);
    final selected = selection?.kind == 'door' && selection!.id == o.doorId;
    final ink = Paint()
      ..color = selected ? PlanTheme.accent : PlanTheme.ink
      ..strokeWidth = 1.2;
    // Jambs.
    if (w.vertical) {
      canvas.drawLine(Offset(gap.left, gap.top), Offset(gap.right, gap.top), ink);
      canvas.drawLine(Offset(gap.left, gap.bottom), Offset(gap.right, gap.bottom), ink);
    } else {
      canvas.drawLine(Offset(gap.left, gap.top), Offset(gap.left, gap.bottom), ink);
      canvas.drawLine(Offset(gap.right, gap.top), Offset(gap.right, gap.bottom), ink);
    }
    // Leaf + swing arc, hinged at the opening's start on the room edge
    // (only once per door: a neighbouring wall's extra cut is just a gap).
    if (!o.leaf) return;
    final width = o.end - o.start;
    final hinge = w.vertical ? Offset(w.edge, o.start) : Offset(o.start, w.edge);
    final closed = w.vertical ? Offset(w.edge, o.end) : Offset(o.end, w.edge);
    final leafEnd = hinge + Offset(o.swing.x, o.swing.y) * width;
    canvas.drawLine(
        hinge,
        leafEnd,
        Paint()
          ..color = selected ? PlanTheme.accent : PlanTheme.ink
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round);
    final a0 = atan2(leafEnd.dy - hinge.dy, leafEnd.dx - hinge.dx);
    final a1 = atan2(closed.dy - hinge.dy, closed.dx - hinge.dx);
    var sweep = a1 - a0;
    while (sweep > pi) {
      sweep -= 2 * pi;
    }
    while (sweep < -pi) {
      sweep += 2 * pi;
    }
    final arc = Path()..addArc(Rect.fromCircle(center: hinge, radius: width), a0, sweep);
    canvas.drawPath(
        _dash(arc, 4, 3),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = PlanTheme.inkMuted
          ..strokeWidth = 0.9);
  }

  void _window(Canvas canvas, WallSegment w, WallOpening o) {
    final r = _rect(w, o.start, o.end);
    canvas.drawRect(r, Paint()..color = PlanTheme.glass);
    final ink = Paint()
      ..color = PlanTheme.ink
      ..strokeWidth = 0.9
      ..style = PaintingStyle.stroke;
    canvas.drawRect(r, ink);
    final t = w.thickness;
    if (w.vertical) {
      canvas.drawLine(Offset(w.a.x - t / 6, r.top), Offset(w.a.x - t / 6, r.bottom), ink);
      canvas.drawLine(Offset(w.a.x + t / 6, r.top), Offset(w.a.x + t / 6, r.bottom), ink);
    } else {
      canvas.drawLine(Offset(r.left, w.a.y - t / 6), Offset(r.right, w.a.y - t / 6), ink);
      canvas.drawLine(Offset(r.left, w.a.y + t / 6), Offset(r.right, w.a.y + t / 6), ink);
    }
  }

  void _labels(Canvas canvas) {
    for (final r in scene.rooms) {
      final area = (r.width / kPxPerMeter) * (r.height / kPxPerMeter);
      final tp = TextPainter(
        text: TextSpan(children: [
          TextSpan(
              text: r.roomType,
              style: const TextStyle(
                  color: PlanTheme.ink, fontSize: 11.5, fontWeight: FontWeight.w600)),
          TextSpan(
              text: '  ·  ${area.toStringAsFixed(1)} m²',
              style: const TextStyle(color: PlanTheme.inkMuted, fontSize: 10.5)),
        ]),
        textDirection: TextDirection.ltr,
      )..layout();
      final pillW = tp.width + 16;
      final pillH = tp.height + 8;
      // Centre of the room, or the nearest spot that doesn't cover
      // furniture.
      final rects = r.furniture.map((f) {
        final q = FloorPlanService.furnitureRect(r, f);
        return Rect.fromLTWH(q.left, q.top, q.width, q.height);
      }).toList();
      Offset centre = Offset(r.centerX, r.centerY);
      for (final dy in [0.0, 0.18, -0.18, 0.3, -0.3, 0.4, -0.4]) {
        final c = Offset(r.centerX, r.centerY + dy * r.height);
        final pill = Rect.fromCenter(center: c, width: pillW, height: pillH);
        if (!rects.any((q) => q.overlaps(pill))) {
          centre = c;
          break;
        }
      }
      final pill = Rect.fromCenter(center: centre, width: pillW, height: pillH);
      canvas.drawRRect(
          RRect.fromRectAndRadius(pill.shift(const Offset(0, 1)), const Radius.circular(6)),
          Paint()..color = Colors.black.withValues(alpha: 0.3));
      canvas.drawRRect(RRect.fromRectAndRadius(pill, const Radius.circular(6)),
          Paint()..color = AppColors.cardHi.withValues(alpha: 0.95));
      tp.paint(canvas, pill.topLeft + const Offset(8, 4));
      if (scene.unreachable.contains(r.roomId)) {
        _warnTag(canvas, Offset(centre.dx, pill.bottom + 3), 'No escape route · add a door');
      }
    }
  }

  void _warnTag(Canvas canvas, Offset top, String text) {
    final tp = TextPainter(
      text: TextSpan(
          text: text,
          style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
    )..layout();
    final pill = Rect.fromCenter(
        center: Offset(top.dx, top.dy + (tp.height + 6) / 2), width: tp.width + 14, height: tp.height + 6);
    canvas.drawRRect(RRect.fromRectAndRadius(pill, const Radius.circular(5)),
        Paint()..color = AppColors.critical);
    tp.paint(canvas, pill.topLeft + const Offset(7, 3));
  }

  void _dimensions(Canvas canvas, ({double left, double top, double right, double bottom}) b) {
    final ink = Paint()
      ..color = PlanTheme.inkMuted
      ..strokeWidth = 0.8;
    void chain(List<double> stops, bool horizontal, double at) {
      stops = stops.toSet().toList()..sort();
      if (stops.length < 2) return;
      if (horizontal) {
        canvas.drawLine(Offset(stops.first, at), Offset(stops.last, at), ink);
      } else {
        canvas.drawLine(Offset(at, stops.first), Offset(at, stops.last), ink);
      }
      for (final s in stops) {
        final p = horizontal ? Offset(s, at) : Offset(at, s);
        canvas.drawLine(p - const Offset(4, 4), p + const Offset(4, 4), ink);
      }
      for (var i = 0; i < stops.length - 1; i++) {
        final len = (stops[i + 1] - stops[i]) / kPxPerMeter;
        if (len < 0.6) continue;
        final tp = TextPainter(
          text: TextSpan(
              text: len.toStringAsFixed(2),
              style: const TextStyle(color: PlanTheme.ink, fontSize: 9.5)),
          textDirection: TextDirection.ltr,
        )..layout();
        final mid = (stops[i] + stops[i + 1]) / 2;
        canvas.save();
        if (horizontal) {
          canvas.translate(mid - tp.width / 2, at - tp.height - 1);
        } else {
          canvas.translate(at - 2, mid + tp.width / 2);
          canvas.rotate(-pi / 2);
          canvas.translate(0, -tp.height + 1);
        }
        tp.paint(canvas, Offset.zero);
        canvas.restore();
      }
    }

    const off = kExteriorWallPx + 18;
    final topStops = <double>[];
    final leftStops = <double>[];
    for (final r in scene.rooms) {
      if ((r.y - b.top).abs() < 2) topStops..add(r.x)..add(r.x + r.width);
      if ((r.x - b.left).abs() < 2) leftStops..add(r.y)..add(r.y + r.height);
    }
    chain(topStops, true, b.top - off);
    chain([b.left, b.right], true, b.top - off - 22);
    chain(leftStops, false, b.left - off);
    chain([b.top, b.bottom], false, b.left - off - 22);
  }

  void _route(Canvas canvas, EscapeRouteGeometry g, {Color color = PlanTheme.route}) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // A dark outline under the line keeps it readable where it crosses
    // walls and furniture symbols.
    final halo = Paint()
      ..color = PlanTheme.background.withValues(alpha: 0.9)
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final path in g.paths) {
      final p = Path()..moveTo(path.first.x, path.first.y);
      for (final q in path.skip(1)) {
        p.lineTo(q.x, q.y);
      }
      canvas.drawPath(p, halo);
      canvas.drawPath(p, paint);
      for (var i = 0; i < path.length - 1; i++) {
        _arrow(canvas, Offset(path[i].x, path[i].y), Offset(path[i + 1].x, path[i + 1].y), paint);
      }
    }
    final out = g.outside;
    if (out != null) {
      final c = Offset(out.x, out.y);
      canvas.drawCircle(c, 6, Paint()..color = color);
      final tp = TextPainter(
        text: const TextSpan(
            text: 'EXIT',
            style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
      )..layout();
      final pill = Rect.fromCenter(
          center: c + const Offset(0, 18), width: tp.width + 12, height: tp.height + 4);
      canvas.drawRRect(
          RRect.fromRectAndRadius(pill, const Radius.circular(4)), Paint()..color = color);
      tp.paint(canvas, pill.topLeft + const Offset(6, 2));
    }
  }

  void _arrow(Canvas canvas, Offset from, Offset to, Paint paint) {
    final dir = to - from;
    final len = dir.distance;
    if (len < 20) return;
    final u = dir / len;
    final mid = from + u * (len * 0.55);
    final perp = Offset(-u.dy, u.dx);
    const s = 7.0;
    canvas.drawPath(
        Path()
          ..moveTo(mid.dx - u.dx * s + perp.dx * s * 0.7, mid.dy - u.dy * s + perp.dy * s * 0.7)
          ..lineTo(mid.dx, mid.dy)
          ..lineTo(mid.dx - u.dx * s - perp.dx * s * 0.7, mid.dy - u.dy * s - perp.dy * s * 0.7),
        paint);
  }

  void _appliances(Canvas canvas) {
    for (final a in scene.appliances) {
      final c = Offset(a.at.x, a.at.y);
      canvas.drawCircle(c, 10, Paint()..color = PlanTheme.background);
      canvas.drawCircle(c, 8.5, Paint()..color = AppColors.gold);
      final icon = Icons.electrical_services_rounded;
      final tp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              fontSize: 11,
              color: AppColors.navyDark),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
  }

  void _hazards(Canvas canvas) {
    for (final h in scene.hazards) {
      final c = Offset(h.at.x, h.at.y);
      final color = severityColor(h.hazard.severity);
      canvas.drawCircle(c, 17, Paint()..color = color.withValues(alpha: 0.18));
      final selected = selection?.kind == 'hazard' && selection!.id == h.hazard.hazardId;
      if (selected) canvas.drawCircle(c, 13.5, Paint()..color = PlanTheme.accent);
      canvas.drawCircle(c, 11, Paint()..color = PlanTheme.background);
      canvas.drawCircle(c, 9, Paint()..color = color);
      final tp = TextPainter(
        text: const TextSpan(
            text: '!',
            style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w900)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
    }
  }

  void _selectionOverlay(Canvas canvas) {
    final sel = selection;
    if (sel == null) return;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..color = PlanTheme.accent
      ..strokeWidth = 2;
    if (sel.kind == 'room') {
      final r = scene.rooms.where((r) => r.roomId == sel.id).firstOrNull;
      if (r == null) return;
      canvas.drawRect(Rect.fromLTWH(r.x, r.y, r.width, r.height), stroke);
      if (editMode) {
        final h = Offset(r.x + r.width, r.y + r.height);
        canvas.drawRect(Rect.fromCenter(center: h, width: 12, height: 12),
            Paint()..color = PlanTheme.floor);
        canvas.drawRect(Rect.fromCenter(center: h, width: 12, height: 12), stroke);
      }
    } else if (sel.kind == 'furniture') {
      final r = scene.rooms.where((r) => r.roomId == sel.roomId).firstOrNull;
      final f = r?.furniture.where((f) => f.furnitureId == sel.id).firstOrNull;
      if (r == null || f == null) return;
      final q = FloorPlanService.furnitureRect(r, f);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(q.left, q.top, q.width, q.height).inflate(3),
              const Radius.circular(3)),
          stroke);
    }
  }

  static Path _dash(Path src, double on, double off) {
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

  @override
  bool shouldRepaint(covariant PlanPainter old) => true;
}
