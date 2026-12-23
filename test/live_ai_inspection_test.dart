// With a live AI key set, a failed AI call must never be saved as an
// inspection made of the offline engine's invented hazards; re-analysing
// an old offline inspection replaces its hazards with the live result.

import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/services/ai_vision_service.dart';
import 'package:homeguard_ai/services/firestore_service.dart';
import 'package:homeguard_ai/services/gemini_vision_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUser implements User {
  @override
  String get uid => 'u1';
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeAuth implements FirebaseAuth {
  @override
  User? get currentUser => _FakeUser();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDb implements FirestoreService {
  final List<Inspection> inspections;
  final List<Hazard> hazards;
  _FakeDb({this.inspections = const [], this.hazards = const []});

  @override
  Future<HgUser?> loadUser(String userId) async => HgUser(
      userId: 'u1', name: 'Test', email: 't@x.com', role: UserRole.homeowner, householdId: 'u1');
  @override
  Future<FamilyGroup?> loadFamilyGroupByOwner(String ownerId) async => null;
  @override
  Future<List<String>> loadJoinedHouseholdIds(String memberUserId) async => [];
  @override
  Future<List<FloorPlan>> loadFloorPlans(String householdId) async => [];
  @override
  Future<List<Room>> loadRooms(String householdId) async => [];
  @override
  Future<List<EscapePlan>> loadEscapePlans(String householdId) async => [];
  @override
  Future<List<Inspection>> loadInspections(String householdId) async => [...inspections];
  @override
  Future<List<Hazard>> loadHazards(String householdId) async => [...hazards];
  @override
  Future<List<SafetyScoreRecord>> loadSafetyScores(String householdId) async => [];
  @override
  Future<List<Appliance>> loadAppliances(String householdId) async => [];
  @override
  Future<List<Reminder>> loadReminders(String householdId) async => [];
  @override
  Future<List<HgAlert>> loadAlerts(String householdId) async => [];
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

/// A minimal JPEG header (800 x 600).
final _jpeg = Uint8List.fromList([
  0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, ...List.filled(14, 0), //
  0xFF, 0xC0, 0x00, 0x11, 0x08, 0x02, 0x58, 0x03, 0x20, 0x03, ...List.filled(9, 0),
]);

http.Response _geminiAnswer() => http.Response(
    jsonEncode({
      'status': 'completed',
      'steps': [
        {
          'type': 'model_output',
          'content': [
            {
              'type': 'text',
              'text': jsonEncode({
                'hazards': [
                  {
                    'type': 'Water dispenser leak near socket',
                    'severity': 'high',
                    'description': 'd',
                    'recommendation': 'r',
                    'box_2d': [400, 820, 560, 940],
                    'relX': 0.9,
                    'relY': 0.3,
                    'anchor': 'fridge',
                  }
                ]
              }),
            }
          ],
        }
      ],
    }),
    200);

Future<AppState> _app(_FakeDb db, http.Client client, {String backupGroqKey = ''}) async {
  final app = AppState(
      auth: _FakeAuth(), firestoreService: db, aiHttpClient: client, backupGroqKey: backupGroqKey);
  await app.bootstrap();
  await app.setAiApiKey('AIza-test-key');
  return app;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a failed live AI call throws and saves nothing', () async {
    final app = await _app(
        _FakeDb(),
        MockClient((_) async => http.Response(
            jsonEncode({'error': {'message': 'API key not valid.'}}), 400)));
    await expectLater(
      app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg),
      throwsA(isA<AiAnalysisException>()
          .having((e) => e.message, 'message', contains('API key not valid'))),
    );
    expect(app.inspections, isEmpty);
  });

  test('a successful live call saves located hazards', () async {
    final app = await _app(_FakeDb(), MockClient((_) async => _geminiAnswer()));
    final inspection = await app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg);
    expect(inspection.analysedBy, 'gemini');
    final hazards = app.hazardsOf(inspection.inspectionId);
    expect(hazards.single.imageBox, [0.82, 0.4, 0.94, 0.56]);
    expect(app.scoreOf(inspection.inspectionId), isNotNull);
  });

  test('re-analysing an offline inspection replaces its hazards', () async {
    final old = Inspection(
        inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1',
        roomLabel: 'Kitchen', imageBase64: base64Encode(_jpeg), analysedBy: 'offline-demo');
    final fake = Hazard(
        hazardId: 'h1', inspectionId: 'i1', householdId: 'u1',
        type: 'LPG cylinder improperly stored', severity: HazardSeverity.critical,
        description: '', recommendation: '');
    final app = await _app(_FakeDb(inspections: [old], hazards: [fake]),
        MockClient((_) async => _geminiAnswer()));

    await app.reanalyseInspection('i1');
    final hazards = app.hazardsOf('i1');
    expect(hazards.map((h) => h.type), ['Water dispenser leak near socket']);
    expect(hazards.single.imageBox, isNotNull);
    expect(app.inspections.single.analysedBy, 'gemini');
  });

  test('when Gemini fails, Groq answers instead and is recorded as the engine', () async {
    final client = MockClient((req) async {
      if (req.url.host.contains('groq')) {
        return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'stop',
                  'message': {
                    'content': jsonEncode({
                      'appliances': [],
                      'hazards': [
                        {
                          'type': 'Socket next to the sink',
                          'severity': 'moderate',
                          'description': 'd',
                          'recommendation': 'r',
                          'box': {'x0': 100, 'y0': 400, 'x1': 200, 'y1': 500},
                          'relX': 0.2,
                          'relY': 0.3,
                          'anchor': 'sink',
                          'category': 'electrical_water',
                          'kind': 'visible',
                        }
                      ],
                    }),
                  },
                }
              ],
            }),
            200);
      }
      // Gemini: rejected outright (not "busy", so no retry delays).
      return http.Response(jsonEncode({'error': {'message': 'quota exceeded'}}), 400);
    });
    final app = await _app(_FakeDb(), client, backupGroqKey: 'gsk_backup');
    final inspection = await app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg);
    expect(inspection.analysedBy, 'groq');
    expect(app.hazardsOf(inspection.inspectionId).single.type, 'Socket next to the sink');
  });

  test('when Gemini and its Groq backup both fail, nothing is saved and both reasons are given', () async {
    final client = MockClient((req) async => req.url.host.contains('groq')
        ? http.Response(jsonEncode({'error': {'message': 'Rate limit reached'}}), 401)
        : http.Response(jsonEncode({'error': {'message': 'quota exceeded'}}), 400));
    final app = await _app(_FakeDb(), client, backupGroqKey: 'gsk_backup');
    await expectLater(
      app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg),
      throwsA(isA<AiAnalysisException>()
          .having((e) => e.message, 'message', allOf(contains('quota exceeded'), contains('Rate limit')))),
    );
    expect(app.inspections, isEmpty);
  });

  test('a failed re-analyse leaves the inspection unchanged', () async {
    final old = Inspection(
        inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1',
        roomLabel: 'Kitchen', imageBase64: base64Encode(_jpeg), analysedBy: 'offline-demo');
    final fake = Hazard(
        hazardId: 'h1', inspectionId: 'i1', householdId: 'u1',
        type: 'LPG', severity: HazardSeverity.critical, description: '', recommendation: '');
    final app = await _app(_FakeDb(inspections: [old], hazards: [fake]),
        MockClient((_) async => http.Response('{"error":{"message":"quota"}}', 400)));
    await expectLater(app.reanalyseInspection('i1'), throwsA(isA<AiAnalysisException>()));
    expect(app.hazardsOf('i1').map((h) => h.hazardId), ['h1']);
  });

  // ---------------------------------------------- backup model + re-analyse
  final mainModel = GeminiVisionService.models.first;
  final backupModel = GeminiVisionService.models.last;
  String modelOf(http.BaseRequest r) => jsonDecode((r as http.Request).body)['model'] as String;
  http.Response busy() => http.Response(
      jsonEncode({'error': {'message': 'currently experiencing high demand'}}), 503);

  test('the answering model is recorded; the main model is not a backup', () async {
    final app = await _app(_FakeDb(), MockClient((_) async => _geminiAnswer()));
    final inspection = await app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg);
    expect(inspection.analysedModel, mainModel);
    expect(app.isBackupAnalysis(inspection), isFalse);
    expect(inspection.toJson()['analysedModel'], mainModel);
  });

  test('a smaller model answering while the main one is busy counts as a backup', () async {
    final app = await _app(_FakeDb(),
        MockClient((r) async => modelOf(r) == backupModel ? _geminiAnswer() : busy()));
    final inspection = await app.runInspection(roomLabel: 'Kitchen', imageBytes: _jpeg);
    expect(inspection.analysedModel, backupModel);
    expect(app.isBackupAnalysis(inspection), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('re-analysing on the main model replaces a backup result', () async {
    final old = Inspection(
        inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1',
        roomLabel: 'Kitchen', imageBase64: base64Encode(_jpeg),
        analysedBy: 'gemini', analysedModel: backupModel);
    final asked = <String>[];
    final app = await _app(_FakeDb(inspections: [old]), MockClient((r) async {
      asked.add(modelOf(r));
      return _geminiAnswer();
    }));
    expect(app.isBackupAnalysis(app.inspections.single), isTrue);
    await app.reanalyseInspection('i1', mainModelOnly: true);
    expect(asked, [mainModel]);
    final now = app.inspections.single;
    expect(now.analysedModel, mainModel);
    expect(app.isBackupAnalysis(now), isFalse);
    expect(app.hazardsOf('i1').single.type, 'Water dispenser leak near socket');
  });

  test('while the main model is still busy, re-analysing changes nothing and uses no backup', () async {
    final old = Inspection(
        inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1',
        roomLabel: 'Kitchen', imageBase64: base64Encode(_jpeg),
        analysedBy: 'gemini', analysedModel: backupModel);
    final fake = Hazard(
        hazardId: 'h1', inspectionId: 'i1', householdId: 'u1',
        type: 'Kettle by the sink', severity: HazardSeverity.moderate, description: '', recommendation: '');
    final asked = <String>{};
    final app = await _app(_FakeDb(inspections: [old], hazards: [fake]), MockClient((r) async {
      if (r.url.host.contains('groq')) fail('the backup must not be used');
      asked.add(modelOf(r));
      return busy();
    }), backupGroqKey: 'gsk_backup');
    await expectLater(app.reanalyseInspection('i1', mainModelOnly: true),
        throwsA(isA<AiAnalysisException>().having((e) => e.message, 'message', contains('still busy'))));
    expect(asked, {mainModel});
    expect(app.inspections.single.analysedModel, backupModel);
    expect(app.hazardsOf('i1').map((h) => h.hazardId), ['h1']);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('model ids read as names', () {
    expect(aiModelName('gemini', 'gemini-3.5-flash-lite'), 'Gemini 3.5 Flash-Lite');
    expect(aiModelName('gemini', 'gemini-3.8-flash'), 'Gemini 3.8 Flash');
    expect(aiModelName('claude', 'claude-opus-5-5'), 'Claude Opus 5.5');
    expect(aiModelName('groq', 'qwen/qwen3.8-27b'), 'Qwen3.8 27B (Groq)');
    expect(aiModelName('gemini', null), 'Google Gemini');
  });
}
