// AI Safety Inspector vision backend (Section 2.3.3 / Use Case 4.3.16).
//
// The report specifies the Claude Vision API as the image-analysis engine
// for both room-hazard detection and appliance-nameplate recognition.
// This file defines a small abstraction so the rest of the app never
// cares which backend produced a result:
//
//   AIVisionService (interface)
//     |-- MockAIVisionService   -- works fully offline, no API key needed.
//     |-- ClaudeVisionService   -- calls the real Anthropic Messages API
//                                  when the user supplies their own key
//                                  in Settings, matching Section 2.3.3.
//
// AppState picks ClaudeVisionService automatically once a key is saved,
// and falls back to the mock backend if the live call fails (no network,
// invalid key, etc.) so a room inspection never dead-ends -- recording
// that it did (AIVisionService.lastSource), so results from the offline
// engine are labelled as such.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'furniture_catalog.dart';
import 'image_header.dart';

class DetectedHazard {
  final String type;
  final String severity; // low | moderate | high | critical
  final String description;
  final String recommendation;
  final double relX;
  final double relY;

  /// What the hazard is next to (one of kAllHazardAnchors), used to pin
  /// its floor-plan marker onto that object. Null if unknown.
  final String? anchor;

  /// Where the hazard is in the photo: [x0, y0, x1, y1] as fractions of
  /// the image width/height. Null when the engine can't see the photo.
  final List<double>? imageBox;

  DetectedHazard({
    required this.type,
    required this.severity,
    required this.description,
    required this.recommendation,
    this.relX = 0.5,
    this.relY = 0.5,
    this.anchor,
    this.imageBox,
  });
}

/// One piece of furniture the AI found in a room photo, positioned on a
/// top-down plan of that room: the camera stands at the bottom edge
/// looking towards the top edge, relX runs left->right and relY runs
/// far wall (0) -> camera (1). [rotation] follows FurniturePlacement:
/// 0 = back to the top wall, 90 = right, 180 = bottom, 270 = left.
class DetectedFurniture {
  final String type;
  final double relX;
  final double relY;
  final int rotation;

  DetectedFurniture({
    required this.type,
    required this.relX,
    required this.relY,
    this.rotation = 0,
  });
}

/// The AI's reading of a room photo for the floor-plan generator (Use
/// Case 4.3.8): estimated floor size and the furniture it can see. An
/// empty [furniture] list means "nothing reliable detected" and the
/// generator falls back to a standard layout for that room type.
class RoomLayoutResult {
  final double? widthM;
  final double? depthM;
  final List<DetectedFurniture> furniture;

  RoomLayoutResult({this.widthM, this.depthM, this.furniture = const []});
}

class NameplateResult {
  final String? brand;
  final String? model;
  final String? category;
  final bool recognised;

  NameplateResult({
    this.brand,
    this.model,
    this.category,
    required this.recognised,
  });
}

abstract class AIVisionService {
  /// Which engine produced the last analyseRoomImage result: 'claude',
  /// 'gemini' or 'offline-demo'.
  String get lastSource;

  /// Why the last call fell back to the offline engine, if it did.
  String? get lastFailure;

  Future<List<DetectedHazard>> analyseRoomImage({
    required String roomType,
    required Uint8List imageBytes,
  });

  Future<NameplateResult> analyseApplianceNameplate({
    required Uint8List imageBytes,
  });

  Future<RoomLayoutResult> analyseRoomLayout({
    required String roomType,
    required Uint8List imageBytes,
  });
}

/// Catalogue of hazards the mock inspector can "see", grouped by room
/// type. These are drawn directly from the hazard examples named in the
/// report (Sections 1.1 and 1.3): overloaded extensions / sockets,
/// damaged or exposed wiring, unattended cooking appliances and
/// improperly stored LPG cylinders.
class _HazardTemplate {
  final String type;
  final String severity;
  final String description;
  final String recommendation;
  final String anchor;
  const _HazardTemplate(this.type, this.severity, this.description,
      this.recommendation, this.anchor);
}

const Map<String, List<_HazardTemplate>> _catalogue = {
  'Kitchen': [
    _HazardTemplate(
      'Unattended cooking appliance',
      'high',
      'A stove/hob appears to be switched on with no one present in frame.',
      'Never leave cooking unattended; turn off the stove when stepping away.',
      'stove',
    ),
    _HazardTemplate(
      'LPG cylinder improperly stored',
      'critical',
      'Gas cylinder is positioned too close to a heat source / is not upright.',
      'Store LPG cylinders upright, away from heat, with a secured regulator.',
      'stove',
    ),
    _HazardTemplate(
      'Overloaded electrical socket',
      'moderate',
      'Multiple kitchen appliances plugged into a single extension socket.',
      'Distribute high-wattage appliances across separate circuits.',
      'counter',
    ),
    _HazardTemplate(
      'Grease build-up near heat source',
      'low',
      'Visible grease accumulation on the extractor hood / stovetop area.',
      'Clean cooking surfaces regularly to reduce fire fuel load.',
      'stove',
    ),
  ],
  'Living Room': [
    _HazardTemplate(
      'Overloaded extension cord',
      'moderate',
      'An extension cord is powering several devices beyond its rating.',
      'Use a surge-protected power strip and avoid daisy-chaining extensions.',
      'tv',
    ),
    _HazardTemplate(
      'Trailing cable / trip hazard',
      'low',
      'Cables run across a walkway rather than along the wall skirting.',
      'Route cables along walls or use cable clips to secure them.',
      'sofa',
    ),
    _HazardTemplate(
      'Blocked escape path',
      'high',
      'Furniture appears to partially block the route to the main door.',
      'Keep exit pathways clear of furniture and loose items.',
      'door',
    ),
  ],
  'Bedroom': [
    _HazardTemplate(
      'Damaged wiring',
      'high',
      'Exposed or frayed wiring observed near a bedside outlet.',
      'Have a qualified electrician replace damaged wiring immediately.',
      'nightstand',
    ),
    _HazardTemplate(
      'Overloaded extension socket',
      'moderate',
      'Several chargers and appliances are sharing one extension socket.',
      'Unplug devices that are not in use and avoid overloading sockets.',
      'desk',
    ),
    _HazardTemplate(
      'No visible smoke alarm',
      'moderate',
      'No smoke alarm is visible on the ceiling in this room.',
      'Install an interconnected smoke alarm and test it monthly.',
      'ceiling',
    ),
  ],
  'Bathroom': [
    _HazardTemplate(
      'Exposed wiring near wet area',
      'critical',
      'An electrical fixture/wiring is exposed close to the sink/shower area.',
      'Keep electrical fittings away from water and use RCD-protected circuits.',
      'sink',
    ),
    _HazardTemplate(
      'Water on electrical socket area',
      'high',
      'Socket/outlet is positioned where splashing water is likely.',
      'Relocate sockets away from wet zones or fit a waterproof cover.',
      'bathtub',
    ),
  ],
  'Other': [
    _HazardTemplate(
      'Overloaded electrical extension',
      'moderate',
      'An extension socket is powering more devices than recommended.',
      'Reduce the number of high-wattage devices on a single extension.',
      'desk',
    ),
    _HazardTemplate(
      'Clutter near electrical panel',
      'low',
      'Storage items are stacked close to the electrical distribution board.',
      'Keep at least 1 metre of clear space around the electrical panel.',
      'wall',
    ),
  ],
};

/// Fully offline hazard-detection simulator. Results are seeded from the
/// image file path so re-analysing the same photo is repeatable, which
/// keeps demo behaviour predictable while still looking data-driven.
/// Derives a stable integer seed from image bytes (sampling a handful of
/// points rather than hashing the whole buffer, which is plenty for a
/// deterministic-looking demo without being slow on large photos).
int _seedFromBytes(Uint8List bytes, [int salt = 0]) {
  if (bytes.isEmpty) return salt;
  var hash = salt;
  final step = max(1, bytes.length ~/ 64);
  for (var i = 0; i < bytes.length; i += step) {
    hash = (hash * 31 + bytes[i]) & 0x7fffffff;
  }
  hash = (hash * 31 + bytes.length) & 0x7fffffff;
  return hash;
}

/// Offline stand-in for the AI Engine. It cannot actually see the photo:
/// it picks plausible hazards for the room type, so it never reports
/// where they are in the image (DetectedHazard.imageBox stays null).
class MockAIVisionService implements AIVisionService {
  @override
  String get lastSource => 'offline-demo';

  @override
  String? get lastFailure => null;

  @override
  Future<List<DetectedHazard>> analyseRoomImage({
    required String roomType,
    required Uint8List imageBytes,
  }) async {
    await Future.delayed(const Duration(milliseconds: 900));
    final templates = _catalogue[roomType] ?? _catalogue['Other']!;
    final seed = _seedFromBytes(imageBytes, roomType.hashCode);
    final rnd = Random(seed);

    final shuffled = [...templates]..shuffle(Random(seed));
    final hazardCount = 1 + rnd.nextInt(min(3, shuffled.length));
    final picked = shuffled.take(hazardCount);

    return picked
        .map((t) => DetectedHazard(
              type: t.type,
              severity: t.severity,
              description: t.description,
              recommendation: t.recommendation,
              relX: 0.15 + rnd.nextDouble() * 0.7,
              relY: 0.15 + rnd.nextDouble() * 0.7,
              anchor: t.anchor,
            ))
        .toList();
  }

  /// Offline stand-in for room-layout detection: estimates the room size
  /// (typical dimensions for the room type, varied slightly per photo so
  /// different rooms don't all come out identical) and reports no
  /// furniture, so FloorPlanService furnishes the room with its standard
  /// wall-aligned layout for that room type.
  @override
  Future<RoomLayoutResult> analyseRoomLayout({
    required String roomType,
    required Uint8List imageBytes,
  }) async {
    await Future.delayed(const Duration(milliseconds: 500));
    final rnd = Random(_seedFromBytes(imageBytes, 4242 + roomType.hashCode));
    final base = kTypicalRoomSizeM[roomType] ?? kTypicalRoomSizeM['Other']!;
    double vary(double v) =>
        (v * (0.92 + rnd.nextDouble() * 0.16) * 10).roundToDouble() / 10;
    return RoomLayoutResult(widthM: vary(base.w), depthM: vary(base.d));
  }

  @override
  Future<NameplateResult> analyseApplianceNameplate({
    required Uint8List imageBytes,
  }) async {
    await Future.delayed(const Duration(milliseconds: 700));
    final seed = _seedFromBytes(imageBytes, 777);
    final rnd = Random(seed);
    const brands = ['Panasonic', 'Philips', 'Samsung', 'LG', 'Midea', 'Pensonic'];
    const categories = [
      'Refrigerator',
      'Air Fryer',
      'Washing Machine',
      'Air Conditioner',
      'Water Heater',
      'Microwave Oven'
    ];
    // Occasionally simulate an unreadable nameplate so the Alternative
    // Flow of Use Case 4.3.5 (manual entry) is reachable in the demo.
    if (rnd.nextDouble() < 0.15) {
      return NameplateResult(recognised: false);
    }
    final brand = brands[rnd.nextInt(brands.length)];
    final category = categories[rnd.nextInt(categories.length)];
    final model =
        '${category.substring(0, 2).toUpperCase()}-${1000 + rnd.nextInt(8999)}';
    return NameplateResult(
      brand: brand,
      model: model,
      category: category,
      recognised: true,
    );
  }
}

/// [x0, y0, x1, y1] as a normalised box, or null for a finding with no
/// place in the photo (missing safety equipment, or an empty box).
List<double>? locatedHazardBox(Object? kind, List<double> b) {
  if (kind == 'missing_equipment') return null;
  final box = [min(b[0], b[2]), min(b[1], b[3]), max(b[0], b[2]), max(b[1], b[3])];
  if (box[2] - box[0] < 0.005 || box[3] - box[1] < 0.005) return null;
  return box;
}

/// Room-specific risk checklist for the AI Safety Inspector prompt.
const Map<String, String> _inspectionChecklist = {
  'Kitchen': 'gas hob / stove (flames, pots and pan handles, oil, items or '
      'curtains near the flame, gas hose and cylinder), cooker hood grease, '
      'sockets and appliances near the sink or hob, cables and adaptors, '
      'knives and sharp tools within reach, hot water and kettles, '
      'chemicals and cleaning products, wet or slippery floor, heavy items '
      'stored high, fire extinguisher / fire blanket, smoke or heat alarm',
  'Bedroom': 'chargers, power strips and adaptors (overloading, daisy-'
      'chaining, cables under bedding or rugs), damaged cords, heaters and '
      'lamps near fabric, candles, clutter blocking the door or window, '
      'unanchored tall furniture (wardrobe, shelves) that could tip, trip '
      'hazards, window safety, smoke alarm',
  'Living Room': 'power strips, TV and electronics cables (overloading, '
      'trailing cables, cables under rugs), unanchored TV or tall furniture '
      'that could tip, candles and heaters near fabric, sharp table '
      'corners, loose rugs and trip hazards, clutter blocking exits, glass '
      'tables, window and balcony safety, smoke alarm',
  'Bathroom': 'sockets, hair dryers and other electrics near water, '
      'slippery floor, bath or shower without anti-slip mat or grab bar, '
      'water heater, medicines and chemicals within reach, ventilation and '
      'mould, glass shower screens',
  'Other': 'electrical sockets, extension cords and cables, storage stability '
      'and items stored high, clutter and blocked exits, trip hazards, '
      'flammable materials near heat, ventilation, smoke alarm',
};

/// The AI Safety Inspector's instructions, shared by every live vision
/// backend. The inspector is preventive: it reports risk factors before
/// they cause harm, not only hazards that are already causing a problem,
/// so an ordinary lived-in room almost always yields a few findings.
/// [boxInstruction] describes the backend's own bounding-box format.
String hazardInspectionPrompt(String roomType, String boxInstruction) {
  final checklist = _inspectionChecklist[roomType] ?? _inspectionChecklist['Other']!;
  return '''
You are the AI Safety Inspector of a preventive home-safety app. Inspect this
photo of a $roomType the way a professional home-safety inspector would:
identify every potential hazard and risk factor, so the household can fix it
before it causes a fire, electric shock, burn, cut, fall or poisoning. Being
preventive means reporting risks, not only things that are already going
wrong: e.g. pots on a lit-able gas hob next to a window blind, a knife rack
within a child's reach, a socket close to the sink, an unanchored tall unit.

Go through this checklist for a $roomType and check each item against the
photo: $checklist.

Appliances and electrics need particular care. First fill in "appliances":
every electrical or gas appliance and every socket, power strip or adaptor
you can see (fridge, oven, microwave, hob, kettle, toaster, dishwasher,
washing machine, dryer, water heater, TV, heater, lamp, charger, ...), each
with what is directly next to, above or below it. Then check EVERY one of
them for:
- Heat build-up: heat-producing appliances side by side, stacked or built
  in together (e.g. fridge beside the oven or hob, microwave on or above
  the oven, oven and microwave in one tall unit), or appliances boxed into
  cabinets without ventilation gaps -- risk of overheating and fire, and a
  fridge next to a heat source overheats its compressor.
- Water: an appliance, socket or cable within about 60 cm of a sink, tap,
  bath, shower or other water source, or below a tap where water can drip
  or splash -- risk of electric shock or short circuit.
- Overloading: several appliances on one socket, adaptor or extension
  cord, or high-power appliances (kettle, heater, microwave) sharing one.
- Cables: cords running over the hob or other heat, near water, pinched
  behind appliances, or damaged.
Report each such risk as a separate finding marking the appliance concerned
(severity usually "moderate"; "high" if water or heat is in direct contact).

Rules:
- Every finding must be grounded in something you can actually see in the
  photo ("kind": "visible") -- do not invent objects. Mark exactly that
  object or area with "box".
- You may also report safety equipment that this room should have but that
  is not visible anywhere in the photo, such as a smoke alarm or a fire
  extinguisher ("kind": "missing_equipment"). These have no location: use an
  all-zero box. The photo may not show the whole room, so rate these "low"
  or at most "moderate".
- Severity: "low" = minor risk factor or good-practice improvement;
  "moderate" = could plausibly cause an injury or small fire; "high" =
  likely to cause injury, fire or shock; "critical" = immediate danger.
  Do not inflate severities -- most findings in a tidy room are low or
  moderate.
- Typical rooms have several findings. Only return an empty list if the
  room genuinely has no risk factors at all.
- Write "description" about what you see in this photo, and give a
  practical "recommendation".

For each finding:
- "box": $boxInstruction
- "relX"/"relY": where it is on a TOP-DOWN floor plan of the room, with the
  camera at the bottom edge looking towards the top edge: relX runs left (0)
  to right (1), relY from the far wall (0) to the camera (1).
- "anchor": the object it is on or next to.''';
}

/// Live backend that calls the Anthropic Claude Vision API, per Section
/// 2.3.3. Used automatically once the user stores an API key in
/// Settings. Falls back to [MockAIVisionService] on any failure so a
/// missing/invalid key or offline device never blocks an inspection --
/// [lastSource] / [lastFailure] record when that happened, so the app can
/// say so instead of passing simulated results off as real ones.
class ClaudeVisionService implements AIVisionService {
  final String apiKey;
  final MockAIVisionService _fallback = MockAIVisionService();
  static const _endpoint = 'https://api.anthropic.com/v1/messages';
  static const _model = 'claude-opus-5-5';

  @override
  String lastSource = 'claude';

  @override
  String? lastFailure;

  final http.Client _http;

  ClaudeVisionService(this.apiKey, {http.Client? client})
      : _http = client ?? http.Client();

  /// Sends [imageBytes] + [prompt] and returns Claude's answer, which
  /// structured outputs guarantee is JSON matching [schema]. Null (with
  /// [lastFailure] set) on any error.
  Future<Map<String, dynamic>?> _call(
      String prompt, Uint8List imageBytes, Map<String, Object?> schema) async {
    try {
      final header = readImageHeader(imageBytes);
      Future<http.Response> send() => _http
          .post(
            Uri.parse(_endpoint),
            headers: {
              'content-type': 'application/json',
              'x-api-key': apiKey,
              'anthropic-version': '2026-10-21',
              // If a safety classifier declines, re-run the request on
              // Anthropic's recommended fallback model instead of failing.
              'anthropic-beta': 'server-side-fallback-2026-07-01',
              // The web build calls the API straight from the browser with
              // the user's own key (entered in Settings); without this
              // header the browser's CORS check blocks every request.
              'anthropic-dangerous-direct-browser-access': 'true',
            },
            body: jsonEncode({
              'model': _model,
              'max_tokens': 16000,
              'fallbacks': 'default',
              'output_config': {
                // Locating hazards precisely is worth the extra thinking.
                'effort': 'high',
                'format': {'type': 'json_schema', 'schema': schema},
              },
              'messages': [
                {
                  'role': 'user',
                  'content': [
                    {
                      'type': 'image',
                      'source': {
                        'type': 'base64',
                        'media_type': header?.mediaType ?? 'image/jpeg',
                        'data': base64Encode(imageBytes),
                      }
                    },
                    {'type': 'text', 'text': prompt},
                  ],
                }
              ],
            }),
          )
          .timeout(const Duration(seconds: 120));
      // Rate-limit / overloaded answers are common on free tiers and
      // usually clear within seconds: retry twice before giving up.
      var resp = await send();
      for (final wait in const [3, 8]) {
        if (!const {429, 500, 503, 529}.contains(resp.statusCode)) break;
        await Future<void>.delayed(Duration(seconds: wait));
        resp = await send();
      }
      if (resp.statusCode != 200) {
        lastFailure = 'Claude API error ${resp.statusCode}: ${_errorMessage(resp.body)}';
        return null;
      }
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final stop = decoded['stop_reason'];
      if (stop == 'refusal') {
        lastFailure = 'Claude declined to analyse this photo.';
        return null;
      }
      if (stop == 'max_tokens') {
        lastFailure = 'Claude\'s answer was cut off (max_tokens).';
        return null;
      }
      // Thinking blocks may come first; the JSON answer is the text block.
      final text = (decoded['content'] as List)
          .whereType<Map>()
          .firstWhere((b) => b['type'] == 'text')['text'] as String;
      lastFailure = null;
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (e) {
      lastFailure = 'Could not reach Claude Vision: $e';
      return null;
    }
  }

  static String _errorMessage(String body) {
    try {
      return ((jsonDecode(body) as Map)['error'] as Map)['message'] as String;
    } catch (_) {
      return body.length > 200 ? body.substring(0, 200) : body;
    }
  }

  static Map<String, Object?> _object(Map<String, Object?> props) => {
        'type': 'object',
        'additionalProperties': false,
        'required': props.keys.toList(),
        'properties': props,
      };

  @override
  Future<List<DetectedHazard>> analyseRoomImage({
    required String roomType,
    required Uint8List imageBytes,
  }) async {
    final header = readImageHeader(imageBytes);
    final size = header == null
        ? 'Give box coordinates on a 0-1000 scale of the image width and height'
        : 'The image is ${header.width} x ${header.height} pixels; give box '
            'coordinates in pixels of this image';
    final prompt = hazardInspectionPrompt(
      roomType,
      'a tight bounding box around the hazard (x0,y0 = top-left, x1,y1 = '
      'bottom-right). $size, origin at the top-left corner.',
    );
    final schema = _object({
      'appliances': {
        'type': 'array',
        'description': 'Inventory of every appliance, socket and power strip '
            'seen, filled in before the hazards',
        'items': _object({
          'name': {'type': 'string'},
          'next_to': {
            'type': 'string',
            'description': 'What is directly beside, above or below it, '
                'with rough distances, especially heat and water sources',
          },
        }),
      },
      'hazards': {
        'type': 'array',
        'items': _object({
          'type': {'type': 'string', 'description': 'Short hazard name'},
          'severity': {
            'type': 'string',
            'enum': ['low', 'moderate', 'high', 'critical'],
          },
          'description': {'type': 'string', 'description': 'What is visible and why it is unsafe'},
          'recommendation': {'type': 'string'},
          'box': _object({
            'x0': {'type': 'number'},
            'y0': {'type': 'number'},
            'x1': {'type': 'number'},
            'y1': {'type': 'number'},
          }),
          'relX': {'type': 'number'},
          'relY': {'type': 'number'},
          'anchor': {
            'type': 'string',
            'enum': [...kAllHazardAnchors, 'other'],
          },
          'kind': {
            'type': 'string',
            'enum': ['visible', 'missing_equipment'],
          },
        }),
      },
    });

    final result = await _call(prompt, imageBytes, schema);
    if (result == null) return _fallbackHazards(roomType, imageBytes);
    try {
      final w = (header?.width ?? 1000).toDouble();
      final h = (header?.height ?? 1000).toDouble();
      final hazards = (result['hazards'] as List).whereType<Map>().map((e) {
        final b = e['box'] as Map;
        double fx(Object? v) => ((v as num).toDouble() / w).clamp(0.0, 1.0);
        double fy(Object? v) => ((v as num).toDouble() / h).clamp(0.0, 1.0);
        final x0 = fx(b['x0']), x1 = fx(b['x1']), y0 = fy(b['y0']), y1 = fy(b['y1']);
        return DetectedHazard(
          type: e['type'] as String,
          severity: e['severity'] as String,
          description: e['description'] as String,
          recommendation: e['recommendation'] as String,
          relX: (e['relX'] as num).toDouble().clamp(0.0, 1.0),
          relY: (e['relY'] as num).toDouble().clamp(0.0, 1.0),
          anchor: kAllHazardAnchors.contains(e['anchor']) ? e['anchor'] as String : null,
          imageBox: locatedHazardBox(e['kind'], [x0, y0, x1, y1]),
        );
      }).toList();
      lastSource = 'claude';
      return hazards;
    } catch (e) {
      lastFailure = 'Unexpected answer from Claude: $e';
      return _fallbackHazards(roomType, imageBytes);
    }
  }

  Future<List<DetectedHazard>> _fallbackHazards(String roomType, Uint8List bytes) {
    lastSource = 'offline-demo';
    return _fallback.analyseRoomImage(roomType: roomType, imageBytes: bytes);
  }

  @override
  Future<NameplateResult> analyseApplianceNameplate({
    required Uint8List imageBytes,
  }) async {
    const prompt = '''
This is a photo of an appliance nameplate/label. Extract the brand, model
number and appliance category. Use an empty string for anything you cannot
read, and set "recognised" to false if the label is unreadable.''';
    final result = await _call(
      prompt,
      imageBytes,
      _object({
        'brand': {'type': 'string'},
        'model': {'type': 'string'},
        'category': {'type': 'string'},
        'recognised': {'type': 'boolean'},
      }),
    );
    if (result == null) {
      return _fallback.analyseApplianceNameplate(imageBytes: imageBytes);
    }
    String? field(String k) {
      final v = (result[k] as String?)?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    return NameplateResult(
      brand: field('brand'),
      model: field('model'),
      category: field('category'),
      recognised: result['recognised'] as bool? ?? true,
    );
  }

  @override
  Future<RoomLayoutResult> analyseRoomLayout({
    required String roomType,
    required Uint8List imageBytes,
  }) async {
    final types = kFurnitureCatalog.map((d) => d.type).toList();
    final prompt = '''
You are mapping a room for a 2D floor plan. This photo shows a $roomType.
1. Estimate the room's floor size in metres: widthM (left-right as seen
   from the camera) and depthM (from the camera to the far wall).
2. Find every major piece of furniture / fixture visible and place it on a
   TOP-DOWN plan of the room, where the camera stands at the bottom edge
   looking towards the top edge. relX runs left (0) to right (1); relY runs
   from the far wall (0) to the camera (1). Give each item's CENTRE.
   "rotation" says which wall the item's back faces: 0 = far (top) wall,
   90 = right wall, 180 = near (bottom) wall, 270 = left wall.''';
    final result = await _call(
      prompt,
      imageBytes,
      _object({
        'widthM': {'type': 'number'},
        'depthM': {'type': 'number'},
        'furniture': {
          'type': 'array',
          'items': _object({
            'type': {'type': 'string', 'enum': types},
            'relX': {'type': 'number'},
            'relY': {'type': 'number'},
            'rotation': {
              'type': 'integer',
              'enum': [0, 90, 180, 270],
            },
          }),
        },
      }),
    );
    if (result == null) {
      return _fallback.analyseRoomLayout(roomType: roomType, imageBytes: imageBytes);
    }
    try {
      double dim(Object? v) => (v as num).toDouble().clamp(1.5, 12.0);
      final furniture = (result['furniture'] as List)
          .whereType<Map>()
          .map((e) => DetectedFurniture(
                type: e['type'] as String,
                relX: (e['relX'] as num).toDouble().clamp(0.0, 1.0),
                relY: (e['relY'] as num).toDouble().clamp(0.0, 1.0),
                rotation: (e['rotation'] as num).toInt() % 360,
              ))
          .toList();
      return RoomLayoutResult(
        widthM: dim(result['widthM']),
        depthM: dim(result['depthM']),
        furniture: furniture,
      );
    } catch (_) {
      return _fallback.analyseRoomLayout(roomType: roomType, imageBytes: imageBytes);
    }
  }
}
