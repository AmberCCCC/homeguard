// Tests for the Groq backend (lib/services/groq_vision_service.dart):
// request format, box conversion, rate-limit retries and failures.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/services/groq_vision_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A minimal JPEG header (800 x 600).
final _jpeg = Uint8List.fromList([
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, ...List.filled(14, 0), //
  0xFF, 0xC0, 0x00, 0x11, 0x08, 0x02, 0x58, 0x03, 0x20, 0x03, ...List.filled(9, 0),
]);

http.Response _completion(Object answer, {String finish = 'stop'}) => http.Response(
    jsonEncode({
      'choices': [
        {
          'finish_reason': finish,
          'message': {'role': 'assistant', 'content': jsonEncode(answer)},
        }
      ],
    }),
    200);

Map<String, Object?> _hazard({String kind = 'visible', Map<String, int>? box}) => {
      'type': 'Fridge beside the oven',
      'severity': 'moderate',
      'description': 'd',
      'recommendation': 'r',
      'box': box ?? {'x0': 600, 'y0': 200, 'x1': 800, 'y1': 900},
      'relX': 0.8,
      'relY': 0.2,
      'anchor': 'fridge',
      'category': 'appliance_heat',
      'kind': kind,
    };

void main() {
  test('sends the photo with a strict schema and converts boxes to photo fractions', () async {
    late Map<String, dynamic> sent;
    late Map<String, String> headers;
    final client = MockClient((req) async {
      sent = jsonDecode(req.body) as Map<String, dynamic>;
      headers = req.headers;
      return _completion({
        'appliances': [],
        'hazards': [_hazard(), _hazard(kind: 'missing_equipment', box: {'x0': 0, 'y0': 0, 'x1': 0, 'y1': 0})],
      });
    });
    final svc = GroqVisionService('gsk_test', client: client);
    final result = await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: _jpeg);

    expect(headers['authorization'], 'Bearer gsk_test');
    expect(sent['model'], 'qwen/qwen3.8-27b');
    expect(sent['response_format']['type'], 'json_schema');
    expect(sent['response_format']['json_schema']['strict'], isTrue);
    expect(sent['reasoning_format'], 'parsed');
    final image = (sent['messages'] as List).first['content'][1]['image_url']['url'] as String;
    expect(image, startsWith('data:image/jpeg;base64,'));

    expect(svc.lastSource, 'groq');
    expect(result.first.imageBox, [0.6, 0.2, 0.8, 0.9]);
    expect(result.first.category, 'appliance_heat');
    expect(result.last.imageBox, isNull); // missing equipment has no place in the photo
  });

  test('waits and retries when rate-limited', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return calls == 1
          ? http.Response(jsonEncode({'error': {'message': 'Rate limit reached'}}), 429)
          : _completion({'appliances': [], 'hazards': [_hazard()]});
    });
    final svc = GroqVisionService('k', client: client, retryDelay: Duration.zero);
    final result = await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: _jpeg);
    expect(calls, 2);
    expect(svc.lastSource, 'groq');
    expect(result, hasLength(1));
  });

  test('falls back to the offline engine and says why when the key is bad', () async {
    final client = MockClient((_) async =>
        http.Response(jsonEncode({'error': {'message': 'Invalid API Key'}}), 401));
    final svc = GroqVisionService('bad', client: client);
    final result = await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: _jpeg);
    expect(svc.lastSource, 'offline-demo');
    expect(svc.lastFailure, contains('Invalid API Key'));
    expect(result.every((h) => h.imageBox == null), isTrue);
  });

  test('a cut-off answer is not treated as a result', () async {
    final client = MockClient((_) async => _completion({}, finish: 'length'));
    final svc = GroqVisionService('k', client: client);
    await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: _jpeg);
    expect(svc.lastSource, 'offline-demo');
    expect(svc.lastFailure, contains('cut off'));
  });
}
