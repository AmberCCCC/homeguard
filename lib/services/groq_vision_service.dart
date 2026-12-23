// Groq backend for the AI Engine (Section 2.3.3): very fast inference of
// open vision models, as an alternative to Gemini and Claude. Implements
// the same AIVisionService interface, so the AI Safety Inspector,
// Appliance Passport and floor-plan generator work unchanged.
//
// Uses Groq's OpenAI-compatible chat completions API with strict JSON
// schema output. Groq doesn't document a native box format, so hazard
// boxes are requested as x0/y0/x1/y1 on a 0-1000 scale of the image.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'ai_vision_service.dart';
import 'furniture_catalog.dart';
import 'hazard_categories.dart';
import 'image_header.dart';
import 'room_layout_detection.dart';

class GroqVisionService implements AIVisionService {
  @override
  String get engineId => 'groq';

  final String apiKey;
  final MockAIVisionService _fallback = MockAIVisionService();
  final http.Client _http;
  static const _endpoint = 'https://api.groq.com/openai/v1/chat/completions';

  /// Groq's vision model available to every account.
  static const defaultModel = 'qwen/qwen3.8-27b';
  static const _busy = {429, 500, 502, 503};

  final String model;

  /// Pause before retrying when Groq gives no retry-after (tests use zero).
  final Duration retryDelay;

  @override
  String lastSource = 'groq';

  @override
  String? get lastModel => lastSource == 'groq' ? model : null;

  @override
  String? lastFailure;

  GroqVisionService(this.apiKey,
      {http.Client? client,
      this.model = defaultModel,
      this.retryDelay = const Duration(seconds: 3)})
      : _http = client ?? http.Client();

  /// Sends [imageBytes] + [prompt]; returns the JSON answer matching
  /// [schema], or null (with [lastFailure] set) on any error.
  Future<Map<String, dynamic>?> _call(
      String prompt, Uint8List imageBytes, Map<String, Object?> schema) async {
    try {
      final header = readImageHeader(imageBytes);
      Future<http.Response> send() => _http
          .post(
            Uri.parse(_endpoint),
            headers: {
              'content-type': 'application/json',
              'authorization': 'Bearer $apiKey',
            },
            body: jsonEncode({
              'model': model,
              'messages': [
                {
                  'role': 'user',
                  'content': [
                    {'type': 'text', 'text': prompt},
                    {
                      'type': 'image_url',
                      'image_url': {
                        'url': 'data:${header?.mediaType ?? 'image/jpeg'};base64,'
                            '${base64Encode(imageBytes)}',
                      },
                    },
                  ],
                }
              ],
              'response_format': {
                'type': 'json_schema',
                'json_schema': {'name': 'answer', 'strict': true, 'schema': schema},
              },
              // No separate reasoning tokens: Groq's free tier allows only
              // about 1,000 output tokens per minute, and reasoning counts
              // towards it (the appliance inventory in the answer still
              // makes the model look before it judges).
              'reasoning_effort': 'default',
              // Keep any reasoning out of the answer text.
              'reasoning_format': 'parsed',
              'max_completion_tokens': 4000,
            }),
          )
          .timeout(const Duration(seconds: 120));

      // Rate limits are tight on the free tier: wait as long as Groq asks
      // (up to 30 s) and retry twice.
      var resp = await send();
      for (var attempt = 0; attempt < 2 && _busy.contains(resp.statusCode); attempt++) {
        final retryAfter = double.tryParse(resp.headers['retry-after'] ?? '');
        final wait = retryAfter == null
            ? retryDelay * (attempt + 1)
            : Duration(milliseconds: (retryAfter.clamp(0, 30) * 1000).round());
        await Future<void>.delayed(wait);
        resp = await send();
      }
      if (resp.statusCode != 200) {
        lastFailure = resp.statusCode == 429
            ? 'Groq rate limit reached (free tier): please wait a minute and try '
                'again. (${_errorMessage(resp.body)})'
            : 'Groq API error ${resp.statusCode}: ${_errorMessage(resp.body)}';
        return null;
      }
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final choice = (decoded['choices'] as List).first as Map;
      if (choice['finish_reason'] == 'length') {
        lastFailure = 'Groq\'s answer was cut off (too long).';
        return null;
      }
      var text = ((choice['message'] as Map)['content'] as String?) ?? '';
      // Defensive: drop any reasoning left inline.
      text = text.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
      lastFailure = null;
      return jsonDecode(text) as Map<String, dynamic>;
    } catch (e) {
      lastFailure = 'Could not reach Groq: $e';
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
      'a tight bounding box around the hazard in the photo: x0,y0 = top-left '
      'and x1,y1 = bottom-right corner, each normalized to 0-1000 of the '
      'image width (x) and height (y).',
    );
    final coord = {'type': 'integer'};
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
          'type': {
            'type': 'string',
            'description': 'Plain-English hazard name for the homeowner, e.g. '
                '"Fridge next to the oven" (not a category id)',
          },
          'severity': {
            'type': 'string',
            'enum': ['low', 'moderate', 'high', 'critical'],
          },
          'description': {
            'type': 'string',
            'description': 'What is visible and why it is unsafe',
          },
          'recommendation': {'type': 'string'},
          'box': _object({'x0': coord, 'y0': coord, 'x1': coord, 'y1': coord}),
          'relX': {'type': 'number'},
          'relY': {'type': 'number'},
          'anchor': {
            'type': 'string',
            'enum': [...kAllHazardAnchors, 'other'],
          },
          'category': {
            'type': 'string',
            'enum': kHazardCategories.keys.toList(),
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
        final b = e['box'] as Map;
        double f(Object? v) => ((v as num) / 1000).clamp(0.0, 1.0).toDouble();
        return DetectedHazard(
          type: e['type'] as String,
          severity: e['severity'] as String,
          description: e['description'] as String,
          recommendation: e['recommendation'] as String,
          relX: (e['relX'] as num).toDouble().clamp(0.0, 1.0),
          relY: (e['relY'] as num).toDouble().clamp(0.0, 1.0),
          anchor: kAllHazardAnchors.contains(e['anchor']) ? e['anchor'] as String : null,
          imageBox: locatedHazardBox(e['kind'], [f(b['x0']), f(b['y0']), f(b['x1']), f(b['y1'])]),
          category: normalizeHazardCategory(e['category'] as String?, e['type'] as String),
        );
      }).toList();
      lastSource = 'groq';
      return hazards;
    } catch (e) {
      lastFailure = 'Unexpected answer from Groq: $e';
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
    final result = await _call(
      roomLayoutPrompt(roomType, kLayoutBoxObjectInstruction),
      imageBytes,
      roomLayoutSchema(kLayoutBoxObjectSchema),
    );
    if (result != null) {
      try {
        return parseRoomLayout(result);
      } catch (e) {
        lastFailure = 'Unexpected room layout answer: $e';
      }
    }
    final offline = await _fallback.analyseRoomLayout(roomType: roomType, imageBytes: imageBytes);
    return offline.withFailure(lastFailure ?? 'unknown error');
  }
}
