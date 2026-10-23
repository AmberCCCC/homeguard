// Tests for locating hazards on the inspection photo: reading the image
// header, the Claude Vision request/response (pixel boxes -> fractions of
// the photo), and the HazardPhotoView overlay (boxes line up with the
// photo; tap to select; tap/drag to mark a position).

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/services/ai_vision_service.dart';
import 'package:homeguard_ai/services/gemini_vision_service.dart';
import 'package:homeguard_ai/services/image_header.dart';
import 'package:homeguard_ai/widgets/hazard_photo_view.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A minimal JPEG header: SOI, an APP0 segment, then SOF0 with the size.
Uint8List fakeJpeg(int w, int h) => Uint8List.fromList([
      0xFF, 0xD8, //
      0xFF, 0xE0, 0x00, 0x10, ...List.filled(14, 0),
      0xFF, 0xC0, 0x00, 0x11, 0x08, h >> 8, h & 0xFF, w >> 8, w & 0xFF, 0x03,
      ...List.filled(9, 0),
    ]);

Future<Uint8List> realPng(int w, int h) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..color = const Color(0xFF888888));
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

Hazard hazard(String id, {List<double>? box}) => Hazard(
      hazardId: id,
      inspectionId: 'i',
      householdId: 'h',
      type: 'Hazard $id',
      severity: HazardSeverity.high,
      description: 'd',
      recommendation: 'r',
      imageBox: box,
    );

void main() {
  group('readImageHeader', () {
    test('reads JPEG size and type', () {
      final h = readImageHeader(fakeJpeg(1024, 768))!;
      expect([h.width, h.height, h.mediaType], [1024, 768, 'image/jpeg']);
    });

    testWidgets('reads PNG size and type', (tester) async {
      final png = (await tester.runAsync(() => realPng(400, 300)))!;
      final h = readImageHeader(png)!;
      expect([h.width, h.height, h.mediaType], [400, 300, 'image/png']);
    });

    test('returns null for non-images', () {
      expect(readImageHeader(Uint8List.fromList(List.filled(40, 7))), isNull);
    });
  });

  group('ClaudeVisionService.analyseRoomImage', () {
    test('asks for pixel boxes and converts them to fractions of the photo', () async {
      late Map<String, dynamic> sent;
      late Map<String, String> headers;
      final client = MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        headers = req.headers;
        final answer = {
          'hazards': [
            {
              'type': 'LPG cylinder next to hob',
              'severity': 'critical',
              'description': 'Gas cylinder beside the stove.',
              'recommendation': 'Move it away from heat.',
              'box': {'x0': 512, 'y0': 384, 'x1': 768, 'y1': 576},
              'relX': 0.4,
              'relY': 0.2,
              'anchor': 'stove',
            }
          ]
        };
        return http.Response(
            jsonEncode({
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'thinking', 'thinking': ''},
                {'type': 'text', 'text': jsonEncode(answer)},
              ],
            }),
            200);
      });

      final svc = ClaudeVisionService('key', client: client);
      final result = await svc.analyseRoomImage(
          roomType: 'Kitchen', imageBytes: fakeJpeg(1024, 768));

      expect(sent['model'], 'claude-opus-5-5');
      expect(sent['output_config']['format']['type'], 'json_schema');
      final image = (sent['messages'] as List).first['content'][0];
      expect(image['source']['media_type'], 'image/jpeg');
      final prompt = (sent['messages'] as List).first['content'][1]['text'] as String;
      expect(prompt, contains('1024 x 768 pixels'));
      expect(headers['anthropic-dangerous-direct-browser-access'], 'true');

      expect(svc.lastSource, 'claude');
      expect(result.single.imageBox, [0.5, 0.5, 0.75, 0.75]);
      expect(result.single.anchor, 'stove');
    });

    test('falls back to the offline engine, says so, and gives no positions', () async {
      final client = MockClient((_) async => http.Response(
          jsonEncode({'type': 'error', 'error': {'type': 'authentication_error', 'message': 'invalid x-api-key'}}),
          401));
      final svc = ClaudeVisionService('bad', client: client);
      final result = await svc.analyseRoomImage(
          roomType: 'Kitchen', imageBytes: fakeJpeg(800, 600));
      expect(svc.lastSource, 'offline-demo');
      expect(svc.lastFailure, contains('invalid x-api-key'));
      expect(result, isNotEmpty);
      expect(result.every((h) => h.imageBox == null), isTrue);
    });

    test('a refusal is not treated as a result', () async {
      final client = MockClient((_) async => http.Response(
          jsonEncode({'stop_reason': 'refusal', 'content': []}), 200));
      final svc = ClaudeVisionService('k', client: client);
      await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: fakeJpeg(800, 600));
      expect(svc.lastSource, 'offline-demo');
      expect(svc.lastFailure, contains('declined'));
    });
  });

  group('GeminiVisionService.analyseRoomImage', () {
    http.Response interaction(Map<String, Object?> answer, {String status = 'completed'}) =>
        http.Response(
            jsonEncode({
              'id': 'int_1',
              'object': 'interaction',
              'status': status,
              'steps': [
                {
                  'type': 'model_output',
                  'content': [
                    {'type': 'text', 'text': jsonEncode(answer)}
                  ],
                }
              ],
            }),
            200);

    test('sends the photo with a schema and converts box_2d to photo fractions', () async {
      late Map<String, dynamic> sent;
      late Map<String, String> headers;
      final client = MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        headers = req.headers;
        return interaction({
          'hazards': [
            {
              'type': 'Overloaded socket',
              'severity': 'moderate',
              'description': 'Four plugs in one adaptor.',
              'recommendation': 'Spread the load.',
              // [ymin, xmin, ymax, xmax] on a 0-1000 scale
              'box_2d': [500, 250, 750, 400],
              'relX': 0.3,
              'relY': 0.1,
              'anchor': 'counter',
            }
          ]
        });
      });
      final svc = GeminiVisionService('AIza-test', client: client);
      final result =
          await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: fakeJpeg(1024, 768));

      expect(sent['model'], 'gemini-3.8-flash');
      expect(headers['x-goog-api-key'], 'AIza-test');
      expect((sent['input'] as List).first['mime_type'], 'image/jpeg');
      expect(sent['response_format']['mime_type'], 'application/json');
      expect(svc.lastSource, 'gemini');
      expect(result.single.imageBox, [0.25, 0.5, 0.4, 0.75]);
      expect(result.single.anchor, 'counter');
    });

    test('asks for a preventive inspection; missing safety equipment has no box', () async {
      late String prompt;
      late Map schemaProps;
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Map;
        final input = body['input'] as List;
        prompt = input.last['text'] as String;
        schemaProps = body['response_format']['schema']['properties'] as Map;
        return interaction({
          'hazards': [
            {
              'type': 'Knife rack within reach',
              'severity': 'low',
              'description': 'd',
              'recommendation': 'r',
              'box_2d': [600, 140, 680, 220],
              'relX': 0.2,
              'relY': 0.1,
              'anchor': 'counter',
              'kind': 'visible',
            },
            {
              'type': 'No smoke alarm visible',
              'severity': 'low',
              'description': 'd',
              'recommendation': 'r',
              'box_2d': [0, 0, 0, 0],
              'relX': 0.5,
              'relY': 0.5,
              'anchor': 'ceiling',
              'kind': 'missing_equipment',
            },
          ]
        });
      });
      final svc = GeminiVisionService('k', client: client);
      final result =
          await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: fakeJpeg(800, 600));

      expect(prompt, contains('preventive'));
      expect(prompt, contains('gas hob')); // the kitchen checklist
      // Appliance checks: heat build-up between appliances, water nearby.
      expect(prompt, contains('fridge beside the oven'));
      expect(prompt, contains('within about 60 cm of a sink'));
      // The appliance inventory comes before the hazards in the answer.
      expect(schemaProps.keys.toList(), ['appliances', 'hazards']);
      expect(result.first.imageBox, isNotNull);
      expect(result.last.imageBox, isNull);
    });

    test('falls back to the offline engine and reports why', () async {
      final client = MockClient((_) async => http.Response(
          jsonEncode({
            'error': {'code': 400, 'message': 'API key not valid.', 'status': 'INVALID_ARGUMENT'}
          }),
          400));
      final svc = GeminiVisionService('bad', client: client);
      final result =
          await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: fakeJpeg(800, 600));
      expect(svc.lastSource, 'offline-demo');
      expect(svc.lastFailure, contains('API key not valid'));
      expect(result.every((h) => h.imageBox == null), isTrue);
    });

    test('falls over to the next model when one is overloaded', () async {
      final tried = <String>[];
      final client = MockClient((req) async {
        final model = (jsonDecode(req.body) as Map)['model'] as String;
        tried.add(model);
        if (model == 'gemini-3.8-flash') {
          return http.Response(
              jsonEncode({'error': {'message': 'gemini-3.8-flash is currently experiencing high demand'}}),
              503);
        }
        return interaction({'hazards': []});
      });
      final svc = GeminiVisionService('k', client: client, retryDelay: Duration.zero);
      final result =
          await svc.analyseRoomImage(roomType: 'Bedroom', imageBytes: fakeJpeg(800, 600));
      expect(tried, ['gemini-3.8-flash', 'gemini-3.8-flash', 'gemini-3.6-flash']);
      expect(svc.lastSource, 'gemini');
      expect(svc.lastModel, 'gemini-3.6-flash');
      expect(result, isEmpty);
    });

    test('says clearly when every model is busy', () async {
      final client = MockClient((_) async => http.Response(
          jsonEncode({'error': {'message': 'high demand'}}), 503));
      final svc = GeminiVisionService('k', client: client, retryDelay: Duration.zero);
      await svc.analyseRoomImage(roomType: 'Bedroom', imageBytes: fakeJpeg(800, 600));
      expect(svc.lastSource, 'offline-demo');
      expect(svc.lastFailure, contains('All Gemini models are busy'));
    });

    test('an unfinished interaction is not treated as a result', () async {
      final client = MockClient((_) async => interaction({}, status: 'failed'));
      final svc = GeminiVisionService('k', client: client);
      await svc.analyseRoomImage(roomType: 'Kitchen', imageBytes: fakeJpeg(800, 600));
      expect(svc.lastSource, 'offline-demo');
      expect(svc.lastFailure, contains('failed'));
    });
  });

  group('HazardPhotoView', () {
    Future<Uint8List> pumpView(WidgetTester tester, List<Hazard> hazards,
        {String? selected,
        ValueChanged<String?>? onSelect,
        void Function(String, List<double>)? onBox}) async {
      final png = (await tester.runAsync(() => realPng(400, 300)))!;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: HazardPhotoView(
                bytes: png,
                hazards: hazards,
                selectedId: selected,
                onSelect: onSelect,
                onBoxChanged: onBox,
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return png;
    }

    testWidgets('shows the whole photo at its own aspect ratio', (tester) async {
      await pumpView(tester, [hazard('a', box: [0.1, 0.1, 0.3, 0.3])]);
      final size = tester.getSize(find.byType(GestureDetector).first);
      expect(size.width / size.height, closeTo(4 / 3, 0.01));
    });

    testWidgets('tapping inside a box selects that hazard', (tester) async {
      String? picked;
      await pumpView(
        tester,
        [hazard('a', box: [0.0, 0.0, 0.5, 0.5]), hazard('b', box: [0.6, 0.6, 0.9, 0.9])],
        onSelect: (id) => picked = id,
      );
      final origin = tester.getTopLeft(find.byType(GestureDetector).first);
      await tester.tapAt(origin + const Offset(0.75 * 400, 0.75 * 300));
      expect(picked, 'b');
    });

    testWidgets('marking: tapping the photo places the selected hazard there', (tester) async {
      List<double>? box;
      await pumpView(tester, [hazard('a')],
          selected: 'a', onBox: (id, b) => box = b);
      final origin = tester.getTopLeft(find.byType(GestureDetector).first);
      await tester.tapAt(origin + const Offset(200, 150));
      expect(box, isNotNull);
      expect((box![0] + box![2]) / 2, closeTo(0.5, 0.01));
      expect((box![1] + box![3]) / 2, closeTo(0.5, 0.01));
    });

    testWidgets('marking: dragging the selected box moves it', (tester) async {
      List<double>? box;
      await pumpView(tester, [hazard('a', box: [0.1, 0.1, 0.3, 0.3])],
          selected: 'a', onBox: (id, b) => box = b);
      final origin = tester.getTopLeft(find.byType(GestureDetector).first);
      await tester.dragFrom(origin + const Offset(0.15 * 400, 0.15 * 300), const Offset(100, 60));
      await tester.pumpAndSettle();
      expect(box, isNotNull);
      expect(box![0], closeTo(0.1 + 100 / 400, 0.03));
      expect(box![1], closeTo(0.1 + 60 / 300, 0.03));
      expect(box![2] - box![0], closeTo(0.2, 0.001));
    });
  });
}
