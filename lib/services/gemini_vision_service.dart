// Google Gemini backend for the AI Engine (Section 2.3.3), as an
// alternative to Claude Vision with a free tier. Implements the same
// AIVisionService interface, so the AI Safety Inspector, Appliance
// Passport and floor-plan generator work unchanged.
//
// Uses the Gemini Interactions API with a JSON schema for every answer.
// Hazard locations use Gemini's native box format, box_2d =
// [ymin, xmin, ymax, xmax] on a 0-1000 scale of the image, which the
// model is trained to produce for object localization.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'ai_vision_service.dart';
import 'furniture_catalog.dart';
import 'image_header.dart';

class GeminiVisionService implements AIVisionService {
  final String apiKey;
  final MockAIVisionService _fallback = MockAIVisionService();
  final http.Client _http;
  static const _endpoint = 'https://generativelanguage.googleapis.com/v1beta/interactions';

  /// Tried in order: when a model is overloaded or rate-limited (common
  /// on the free tier), the next one takes over.
  static const models = ['gemini-3.8-flash', 'gemini-3.6-flash', 'gemini-3.5-flash-lite'];
  static const _busy = {429, 500, 503, 529};

  /// Pause before retrying a busy model once (tests use zero).
  final Duration retryDelay;

  @override
  String lastSource = 'gemini';

  @override
  String? lastFailure;

  /// The model that produced the last successful answer.
  String? lastModel;

  GeminiVisionService(this.apiKey,
      {http.Client? client, this.retryDelay = const Duration(seconds: 2)})
      : _http = client ?? http.Client();

  /// Sends [imageBytes] + [prompt]; returns Gemini's JSON answer matching
  /// [schema], or null (with [lastFailure] set) on any error.
  Future<Map<String, dynamic>?> _call(
      String prompt, Uint8List imageBytes, Map<String, Object?> schema) async {
    try {
      final header = readImageHeader(imageBytes);
      Future<http.Response> send(String model) => _http
          .post(
            Uri.parse(_endpoint),
            headers: {
              'content-type': 'application/json',
              'x-goog-api-key': apiKey,
            },
            body: jsonEncode({
              'model': model,
              // One-off request: nothing to continue later, so don't keep
              // the photo stored on Google's side.
              'store': false,
              'input': [
                {
                  'type': 'image',
                  'data': base64Encode(imageBytes),
                  'mime_type': header?.mediaType ?? 'image/jpeg',
                },
                {'type': 'text', 'text': prompt},
              ],
              'response_format': {
                'type': 'text',
                'mime_type': 'application/json',
                'schema': schema,
              },
              // Locating hazards precisely is worth the extra thinking on
              // the main model; fallbacks keep their defaults.
              if (model == models.first) 'generation_config': {'thinking_level': 'high'},
            }),
          )
          .timeout(const Duration(seconds: 120));

      // Each model gets one retry if busy, then the next model is tried.
      // Demand comes in waves, so if every model was busy, wait a little
      // and go through the list once more.
      late http.Response resp;
      var allBusy = false;
      final busyModels = <String>{};
      for (var round = 0; round < 2; round++) {
        if (round > 0) await Future<void>.delayed(retryDelay * 3);
        allBusy = true;
        for (final model in models) {
          resp = await send(model);
          if (_busy.contains(resp.statusCode)) {
            await Future<void>.delayed(retryDelay);
            resp = await send(model);
          }
          if (!_busy.contains(resp.statusCode)) {
            lastModel = model;
            allBusy = false;
            break;
          }
          busyModels.add(model);
        }
        if (!allBusy) break;
      }
      if (resp.statusCode != 200) {
        lastFailure = allBusy
            ? 'All Gemini models are busy right now (${busyModels.join(', ')}). '
                'This is temporary on Google\'s side: please try again in a '
                'minute. (${_errorMessage(resp.body)})'
            : 'Gemini API error ${resp.statusCode}: ${_errorMessage(resp.body)}';
        return null;
      }
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      if (decoded['status'] != 'completed') {
        final errors = (decoded['errors'] as List?)
            ?.whereType<Map>()
            .map((e) => e['message'])
            .join('; ');
        lastFailure = 'Gemini did not finish (${decoded['status']})'
            '${errors == null || errors.isEmpty ? '' : ': $errors'}';
        return null;
      }
      final text = (decoded['steps'] as List)
          .whereType<Map>()
          .where((s) => s['type'] == 'model_output')
          .expand((s) => (s['content'] as List).whereType<Map>())
          .firstWhere((c) => c['type'] == 'text')['text'] as String;
      lastFailure = null;
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (e) {
      lastFailure = 'Could not reach Gemini: $e';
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
    final prompt = hazardInspectionPrompt(
      roomType,
      'a tight bounding box around the hazard in the photo, as '
      '[ymin, xmin, ymax, xmax] normalized to 0-1000.',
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
          'description': {
            'type': 'string',
            'description': 'What is visible and why it is unsafe',
          },
          'recommendation': {'type': 'string'},
          'box_2d': {
            'type': 'array',
            'items': {'type': 'integer'},
            'minItems': 4,
            'maxItems': 4,
          },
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
      final hazards = (result['hazards'] as List).whereType<Map>().map((e) {
        final b = (e['box_2d'] as List).map((v) => ((v as num) / 1000).clamp(0.0, 1.0)).toList();
        final y0 = b[0], x0 = b[1], y1 = b[2], x1 = b[3];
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
      lastSource = 'gemini';
      return hazards;
    } catch (e) {
      lastFailure = 'Unexpected answer from Gemini: $e';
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
            'type': {
              'type': 'string',
              'enum': kFurnitureCatalog.map((d) => d.type).toList(),
            },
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
      return RoomLayoutResult(
        widthM: dim(result['widthM']),
        depthM: dim(result['depthM']),
        furniture: (result['furniture'] as List)
            .whereType<Map>()
            .map((e) => DetectedFurniture(
                  type: e['type'] as String,
                  relX: (e['relX'] as num).toDouble().clamp(0.0, 1.0),
                  relY: (e['relY'] as num).toDouble().clamp(0.0, 1.0),
                  rotation: (e['rotation'] as num).toInt() % 360,
                ))
            .toList(),
      );
    } catch (_) {
      return _fallback.analyseRoomLayout(roomType: roomType, imageBytes: imageBytes);
    }
  }
}
