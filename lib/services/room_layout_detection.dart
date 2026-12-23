// Room-photo -> floor-plan detection, shared by every live AI backend
// (Gemini, Groq, Claude): the prompt, the answer format, and the
// geometry that turns what the AI saw into positions on the plan.
//
// Accuracy comes from asking the model for judgements it is good at,
// rather than raw plan coordinates:
//   - what each object is, where it is in the photo (a bounding box), and
//     its real size;
//   - which wall it stands against and how far along that wall it is
//     (most furniture is against a wall);
//   - for free-standing objects, how far from the camera it is -- its
//     left/right position then follows from where it appears in the photo.
// Worktops and wardrobes are reported as one run of their real length,
// and wall-mounted things (wall cabinets, cooker hood, wall TV) with their
// height above the floor, so nothing in the photo is left out.

import 'dart:math';

import 'ai_vision_service.dart';
import 'furniture_catalog.dart';

/// Horizontal field of view assumed for a phone's main camera.
const double kAssumedCameraFovDeg = 70;

const kLayoutWalls = ['far', 'left', 'right', 'near', 'none'];
const kLayoutFacings = ['camera', 'away', 'left', 'right'];

String roomLayoutPrompt(String roomType, String boxInstruction) {
  final types = kFurnitureCatalog
      .where((d) => d.type != 'other')
      .map((d) => '${d.type} (${d.name})')
      .join(', ');
  return '''
You are mapping a room for a 2D floor plan from this photo of a $roomType.
Imagine the plan seen from above with the camera standing at the NEAR wall
(the bottom edge of the plan) looking towards the FAR wall (the top edge);
the LEFT and RIGHT walls are on the left and right of the photo.

1. Estimate the room's floor size in metres: "width_m" (left wall to right
   wall) and "depth_m" (camera / near wall to far wall). Use the objects you
   recognise as scale references (a door is about 0.9 m wide, a kitchen
   worktop 0.6 m deep and 0.9 m high, a double bed about 1.6 x 2.0 m).
   "camera_x": where along the near wall the photo was taken from, 0 = left
   corner, 0.5 = middle, 1 = right corner.

2. List EVERY piece of furniture, appliance and household object you can
   see -- including wall cabinets, cooker hoods, shelves, wall-mounted TVs,
   air conditioners, small appliances on the worktop, rugs, plants, bins and
   power strips. One entry per physical object; a continuous worktop or a
   row of wardrobes is ONE entry with its full real length as width_m.
   For each object:
   - "name": what it is, in plain English (e.g. "Washing machine").
   - "type": the closest of these catalog types, or "other" if none fits:
     $types.
   - "box": $boxInstruction
   - "width_m", "depth_m", "height_m": its real size in metres (width along
     its front, depth from back to front).
   - "elevation_m": height of its underside above the floor (0 for things
     standing on the floor; e.g. about 1.45 for wall cabinets).
   - "wall": the wall its back is against: "far", "left", "right", "near",
     or "none" if it stands free in the room.
   - "along": for an object against a wall, where its centre is along that
     wall as a fraction 0-1: for the far and near walls 0 = left end and
     1 = right end; for the left and right walls 0 = far end and 1 = near
     (camera) end. Use 0.5 for free-standing objects.
   - "distance_m": for a free-standing object, how far forward from the
     camera its centre is, along the floor, in metres (0 for objects
     against a wall).
   - "facing": for a free-standing object, which way its front faces:
     "camera", "away", "left" or "right" (use "camera" for objects against
     a wall).''';
}

/// The answer format. [boxSchema] is the backend's own box format.
Map<String, Object?> roomLayoutSchema(Map<String, Object?> boxSchema) {
  Map<String, Object?> obj(Map<String, Object?> props) => {
        'type': 'object',
        'additionalProperties': false,
        'required': props.keys.toList(),
        'properties': props,
      };
  const number = {'type': 'number'};
  return obj({
    'width_m': number,
    'depth_m': number,
    'camera_x': number,
    'objects': {
      'type': 'array',
      'items': obj({
        'name': {'type': 'string'},
        'type': {
          'type': 'string',
          'enum': kFurnitureCatalog.map((d) => d.type).toList(),
        },
        'box': boxSchema,
        'width_m': number,
        'depth_m': number,
        'height_m': number,
        'elevation_m': number,
        'wall': {'type': 'string', 'enum': kLayoutWalls},
        'along': number,
        'distance_m': number,
        'facing': {'type': 'string', 'enum': kLayoutFacings},
      }),
    },
  });
}

/// Box as an object of x0/y0/x1/y1 on a 0-1000 scale (Groq, Claude).
const Map<String, Object?> kLayoutBoxObjectSchema = {
  'type': 'object',
  'additionalProperties': false,
  'required': ['x0', 'y0', 'x1', 'y1'],
  'properties': {
    'x0': {'type': 'integer'},
    'y0': {'type': 'integer'},
    'x1': {'type': 'integer'},
    'y1': {'type': 'integer'},
  },
};

const String kLayoutBoxObjectInstruction =
    'its bounding box in the photo: x0,y0 = top-left and x1,y1 = bottom-right '
    'corner, each normalized to 0-1000 of the image width (x) and height (y).';

/// Reads a box in either format -- Gemini's [ymin, xmin, ymax, xmax] list
/// or an {x0, y0, x1, y1} object, both on a 0-1000 scale -- as
/// [x0, y0, x1, y1] fractions of the photo.
List<double>? readLayoutBox(Object? box) {
  double f(Object? v) => ((v as num).toDouble() / 1000).clamp(0.0, 1.0);
  List<double>? norm(double x0, double y0, double x1, double y1) {
    final b = [min(x0, x1), min(y0, y1), max(x0, x1), max(y0, y1)];
    return b[2] - b[0] < 0.003 || b[3] - b[1] < 0.003 ? null : b;
  }

  if (box is List && box.length == 4) return norm(f(box[1]), f(box[0]), f(box[3]), f(box[2]));
  if (box is Map) return norm(f(box['x0']), f(box['y0']), f(box['x1']), f(box['y1']));
  return null;
}

/// Turns the AI's answer into a [RoomLayoutResult] with plan positions.
RoomLayoutResult parseRoomLayout(Map<String, dynamic> j) {
  double num_(Object? v, double fallback) => (v as num?)?.toDouble() ?? fallback;
  final w = num_(j['width_m'], 0).clamp(1.5, 12.0).toDouble();
  final d = num_(j['depth_m'], 0).clamp(1.5, 12.0).toDouble();
  final camX = num_(j['camera_x'], 0.5).clamp(0.0, 1.0).toDouble();
  final known = kFurnitureCatalog.map((d) => d.type).toSet();

  final furniture = <DetectedFurniture>[];
  for (final o in (j['objects'] as List? ?? const []).whereType<Map>()) {
    final type = known.contains(o['type']) ? o['type'] as String : 'other';
    final def = furnitureDef(type);
    var ow = num_(o['width_m'], def.w).clamp(0.05, 8.0).toDouble();
    var od = num_(o['depth_m'], def.d).clamp(0.02, 4.0).toDouble();
    // Things that are wider than deep (wardrobes, worktop runs, sofas) are
    // sometimes reported with width and depth swapped. Beds and other
    // naturally deep items are left alone.
    if (def.w >= def.d && od > ow && (def.w >= def.d * 1.5 || od > 1.0)) {
      (ow, od) = (od, ow);
    }
    final wall = kLayoutWalls.contains(o['wall']) ? o['wall'] as String : 'none';
    final along = num_(o['along'], 0.5).clamp(0.0, 1.0).toDouble();
    final box = readLayoutBox(o['box']);

    final placed = placeDetectedObject(
      roomW: w,
      roomD: d,
      cameraX: camX,
      wall: wall,
      along: along,
      distanceM: num_(o['distance_m'], d / 2),
      facing: o['facing'] as String? ?? 'camera',
      boxCentreX: box == null ? 0.5 : (box[0] + box[2]) / 2,
      itemDepthM: od,
    );
    furniture.add(DetectedFurniture(
      type: type,
      relX: placed.relX,
      relY: placed.relY,
      rotation: placed.rotation,
      label: (o['name'] as String?)?.trim(),
      imageBox: box,
      widthM: ow,
      depthM: od,
      heightM: num_(o['height_m'], def.h).clamp(0.01, 3.0).toDouble(),
      elevationM: num_(o['elevation_m'], def.elevation).clamp(0.0, 2.6).toDouble(),
      againstWall: wall != 'none',
    ));
  }
  return RoomLayoutResult(
    widthM: w,
    depthM: d,
    furniture: furniture,
    aiDetected: true,
  );
}

/// Where an object goes on the plan of a [roomW] x [roomD] m room, as
/// fractions of the room plus its rotation (0 = back to the far/top wall,
/// 90 = right, 180 = near/bottom, 270 = left).
({double relX, double relY, int rotation}) placeDetectedObject({
  required double roomW,
  required double roomD,
  required double cameraX,
  required String wall,
  required double along,
  required double distanceM,
  required String facing,
  required double boxCentreX,
  required double itemDepthM,
}) {
  double x, y;
  int rot;
  switch (wall) {
    case 'far':
      x = along * roomW;
      y = itemDepthM / 2;
      rot = 0;
    case 'near':
      x = along * roomW;
      y = roomD - itemDepthM / 2;
      rot = 180;
    case 'left':
      x = itemDepthM / 2;
      y = along * roomD;
      rot = 270;
    case 'right':
      x = roomW - itemDepthM / 2;
      y = along * roomD;
      rot = 90;
    default:
      // Free-standing: straight-line distance ahead of the camera, and the
      // sideways offset from where it appears in the photo.
      final dist = distanceM.clamp(0.3, roomD).toDouble();
      final angle = (boxCentreX - 0.5) * kAssumedCameraFovDeg * pi / 180;
      x = cameraX * roomW + dist * tan(angle);
      y = roomD - dist;
      rot = switch (facing) { 'away' => 180, 'left' => 90, 'right' => 270, _ => 0 };
  }
  return (
    relX: (x / roomW).clamp(0.0, 1.0).toDouble(),
    relY: (y / roomD).clamp(0.0, 1.0).toDouble(),
    rotation: rot,
  );
}
