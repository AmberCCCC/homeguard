// 3D floor plan (Use Cases 4.3.8-4.3.12).
//
// The 3D view is a Three.js page bundled with the app
// (assets/plan3d/index.html) -- the same rendering approach as the
// open-source house-planner project, including its CC0 Kenney furniture
// models. This file turns the exact same PlanScene the 2D plan draws
// into a JSON scene in metres and hands it to that page: through an
// <iframe> on the web build, and a WebView on Android/iOS. Because both
// views come from one PlanScene, every wall, door, furniture item and
// hazard marker sits in exactly the same place in 2D and 3D.

import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../services/floor_plan_service.dart';
import '../../services/furniture_catalog.dart';
import 'plan_2d_view.dart' show PlanScene, severityColor;
import 'plan_3d_host_stub.dart'
    if (dart.library.js_interop) 'plan_3d_host_web.dart'
    if (dart.library.io) 'plan_3d_host_io.dart';

class Plan3DView extends StatelessWidget {
  final PlanScene scene;
  const Plan3DView({super.key, required this.scene});

  @override
  Widget build(BuildContext context) =>
      Plan3DHost(sceneJson: jsonEncode(scene3dJson(scene)));
}

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

double _m(double px) => double.parse((px / kPxPerMeter).toStringAsFixed(3));

/// The plan as plain JSON in metres (x right, z down the plan).
Map<String, Object?> scene3dJson(PlanScene s) {
  final byRoom = {for (final r in s.rooms) r.roomId: r};
  final furniture = <Map<String, Object?>>[];
  final furnitureRects = <({Rectangle<double> rect, double h})>[];
  for (final r in s.rooms) {
    for (final f in r.furniture) {
      final def = furnitureDef(f.icon);
      final h = furnitureHeightM(f), elev = furnitureElevationM(f);
      furniture.add({
        'type': def.type,
        'x': _m(r.x + f.relX * r.width),
        'z': _m(r.y + f.relY * r.height),
        'w': f.widthM ?? def.w,
        'd': f.depthM ?? def.d,
        'h': h,
        'elev': elev,
        'label': furnitureName(f),
        'rot': f.rotation,
      });
      furnitureRects.add((rect: FloorPlanService.furnitureRect(r, f), h: elev + h));
    }
  }

  /// Marker height: clear of whatever furniture it sits on.
  double markerTop(PlanPoint p) {
    var top = 1.6;
    for (final f in furnitureRects) {
      if (f.rect.containsPoint(Point(p.x, p.y))) top = max(top, f.h + 0.45);
    }
    return top;
  }

  return {
    'rooms': [
      for (final r in s.rooms)
        {
          'id': r.roomId,
          'name': r.roomType,
          'x': _m(r.x),
          'z': _m(r.y),
          'w': _m(r.width),
          'd': _m(r.height),
          'area': (r.width / kPxPerMeter) * (r.height / kPxPerMeter),
        }
    ],
    'walls': [
      for (final w in s.walls)
        {
          'ax': _m(w.a.x),
          'az': _m(w.a.y),
          'bx': _m(w.b.x),
          'bz': _m(w.b.y),
          't': _m(w.thickness),
          'edge': _m(w.edge),
          'openings': [
            for (final o in w.openings)
              {
                's': _m(o.start),
                'e': _m(o.end),
                'door': o.isDoor,
                'ext': o.exterior,
                'leaf': o.leaf,
                'sx': o.swing.x,
                'sz': o.swing.y,
              }
          ],
        }
    ],
    'furniture': furniture,
    'hazards': [
      for (final h in s.hazards)
        {
          'x': _m(h.at.x),
          'z': _m(h.at.y),
          'top': markerTop(h.at),
          'color': _hex(severityColor(h.hazard.severity)),
          'severity': h.hazard.severity.name.toUpperCase(),
          'title': h.hazard.type,
          'desc': h.hazard.description,
          'rec': h.hazard.recommendation,
          'room': byRoom[h.roomId]?.roomType ?? '',
          'anchor': h.hazard.manuallyPlaced ? null : h.hazard.anchor,
        }
    ],
    'appliances': [
      for (final a in s.appliances)
        {
          'x': _m(a.at.x),
          'z': _m(a.at.y),
          'title': '${a.appliance.brand} ${a.appliance.model}',
          'sub': '${a.appliance.category} · ${a.appliance.roomLabel}',
        }
    ],
    'route': [
      for (final path in s.route?.paths ?? const <List<PlanPoint>>[])
        [
          for (final p in path) [_m(p.x), _m(p.y)]
        ]
    ],
    'exit': s.route?.outside == null
        ? null
        : [_m(s.route!.outside!.x), _m(s.route!.outside!.y)],
  };
}
