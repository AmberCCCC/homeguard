// The floor plan shows each room's hazards from that room's latest
// inspection in Inspection History -- including inspections taken before
// the plan was generated (no link, or a link to a room of an older plan)
// -- pinned on the object each hazard is next to.

import 'dart:math';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/services/firestore_service.dart';
import 'package:homeguard_ai/services/floor_plan_service.dart';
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
  final FloorPlan plan;
  final List<Room> rooms;
  final List<Inspection> inspections;
  final List<Hazard> hazards;
  _FakeDb(this.plan, this.rooms, this.inspections, this.hazards);

  @override
  Future<HgUser?> loadUser(String userId) async => HgUser(
      userId: 'u1', name: 'Test', email: 't@x.com', role: UserRole.homeowner, householdId: 'u1');
  @override
  Future<FamilyGroup?> loadFamilyGroupByOwner(String ownerId) async => null;
  @override
  Future<List<String>> loadJoinedHouseholdIds(String memberUserId) async => [];
  @override
  Future<List<FloorPlan>> loadFloorPlans(String householdId) async => [plan];
  @override
  Future<List<Room>> loadRooms(String householdId) async => rooms;
  @override
  Future<List<EscapePlan>> loadEscapePlans(String householdId) async => [];
  @override
  Future<List<Inspection>> loadInspections(String householdId) async => inspections;
  @override
  Future<List<Hazard>> loadHazards(String householdId) async => hazards;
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

Inspection _inspection(String id, String label, DateTime date, {String? roomId}) => Inspection(
    inspectionId: id, householdId: 'u1', createdByUserId: 'u1', roomLabel: label,
    roomId: roomId, imageBase64: '', date: date, analysedBy: 'gemini');

Hazard _hazard(String id, String inspectionId, String type, String? anchor, {String? roomId}) =>
    Hazard(
        hazardId: id, inspectionId: inspectionId, householdId: 'u1', roomId: roomId,
        type: type, severity: HazardSeverity.moderate, description: '', recommendation: '',
        anchor: anchor, relX: 0.5, relY: 0.5);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<AppState> app() async {
    final layout = FloorPlanService.generateLayout(planId: 'p', householdId: 'u1', rooms: [
      for (final t in ['Bedroom', 'Kitchen', 'Living Room', 'Bathroom'])
        FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
    ]);
    final bedroom = layout.rooms.firstWhere((r) => r.roomType == 'Bedroom');
    final inspections = [
      // Older kitchen inspection (taken before any plan existed).
      _inspection('k-old', 'Kitchen', DateTime(2026, 10, 20)),
      // Latest kitchen inspection, re-analysed: still linked to a room of
      // an older, since-regenerated plan.
      _inspection('k-new', 'Kitchen', DateTime(2026, 10, 23), roomId: 'old-plan-room'),
      // Bedroom inspection linked to the current plan's bedroom.
      _inspection('b-1', 'Bedroom', DateTime(2026, 10, 22), roomId: bedroom.roomId),
    ];
    final hazards = [
      _hazard('h-old', 'k-old', 'LPG cylinder improperly stored', 'stove'),
      _hazard('h-fridge', 'k-new', 'Refrigerator next to heat source', 'fridge',
          roomId: 'old-plan-room'),
      _hazard('h-blind', 'k-new', 'Gas hob near window blinds', 'window', roomId: 'old-plan-room'),
      _hazard('h-bed', 'b-1', 'Overloaded power strip', 'nightstand', roomId: bedroom.roomId),
    ];
    final a = AppState(
        auth: _FakeAuth(),
        firestoreService: _FakeDb(FloorPlan(planId: 'p', householdId: 'u1', doors: layout.doors),
            layout.rooms, inspections, hazards),
        builtInAiKey: '');
    await a.bootstrap();
    return a;
  }

  test("each room shows exactly its latest inspection's hazards", () async {
    final a = await app();
    Room room(String t) => a.currentRooms.firstWhere((r) => r.roomType == t);

    expect(a.hazardsForRoom(room('Kitchen').roomId).map((h) => h.hazardId).toSet(),
        {'h-fridge', 'h-blind'});
    expect(a.hazardsForRoom(room('Bedroom').roomId).map((h) => h.hazardId), ['h-bed']);
    expect(a.hazardsForRoom(room('Living Room').roomId), isEmpty);
    expect(a.hazardsForRoom(room('Bathroom').roomId), isEmpty);
  });

  test('markers are pinned on the object each hazard is next to', () async {
    final a = await app();
    final kitchen = a.currentRooms.firstWhere((r) => r.roomType == 'Kitchen');
    final pos = a.hazardPositionsForRoom(kitchen);
    Point<double> at(String id) => Point(
        kitchen.x + pos[id]!.x * kitchen.width, kitchen.y + pos[id]!.y * kitchen.height);

    // On the fridge.
    final fridge = kitchen.furniture.firstWhere((f) => f.icon == 'fridge');
    expect(FloorPlanService.furnitureRect(kitchen, fridge).containsPoint(at('h-fridge')), isTrue);

    // By one of the kitchen's windows (within 0.6 m of it).
    final windows = FloorPlanService.buildWalls(a.currentRooms, a.currentFloorPlan!.doors)
        .where((w) => w.roomId == kitchen.roomId)
        .expand((w) => w.openings.where((o) => !o.isDoor).map((o) => w.vertical
            ? Point(w.edge, (o.start + o.end) / 2)
            : Point((o.start + o.end) / 2, w.edge)))
        .toList();
    expect(windows, isNotEmpty);
    final nearest = windows.map((p) => p.distanceTo(at('h-blind'))).reduce(min);
    expect(nearest, lessThan(0.6 * kPxPerMeter));
  });
}
