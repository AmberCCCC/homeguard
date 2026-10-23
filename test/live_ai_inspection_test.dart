// With a live AI key set, a failed AI call must never be saved as an
// inspection made of the offline engine's invented hazards; re-analysing
// an old offline inspection replaces its hazards with the live result.

import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/services/firestore_service.dart';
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

Future<AppState> _app(_FakeDb db, http.Client client) async {
  final app = AppState(auth: _FakeAuth(), firestoreService: db, aiHttpClient: client);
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
}
