// Widget test for the Floor Plan screen: loads a generated house with
// hazards through fake Firebase services, then exercises selection, edit
// mode and the 2D/3D switch at desktop and phone widths, failing on any
// layout or hit-test exception.

import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/screens/floorplan/fire_drill_view.dart';
import 'package:homeguard_ai/screens/floorplan/floor_plan_screen.dart';
import 'package:homeguard_ai/services/firestore_service.dart';
import 'package:homeguard_ai/services/floor_plan_service.dart';
import 'package:provider/provider.dart';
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
  final List<Room> rooms;
  final FloorPlan plan;
  final List<Hazard> hazards;
  final List<Inspection> inspections;
  _FakeDb(this.rooms, this.plan, this.hazards, this.inspections);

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

  // Every save/delete just succeeds.
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

Future<AppState> _appState() async {
  final layout = FloorPlanService.generateLayout(planId: 'p', householdId: 'u1', rooms: [
    for (final t in ['Living Room', 'Kitchen', 'Bedroom', 'Bathroom'])
      FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
  ]);
  final plan = FloorPlan(planId: 'p', householdId: 'u1', doors: layout.doors);
  final kitchen = layout.rooms.firstWhere((r) => r.roomType == 'Kitchen');
  final hazards = [
    Hazard(
        hazardId: 'h1', inspectionId: 'i1', householdId: 'u1', roomId: kitchen.roomId,
        type: 'LPG cylinder improperly stored next to a heat source',
        severity: HazardSeverity.critical, description: 'Too close to the hob.',
        recommendation: 'Store upright, away from heat.', anchor: 'stove'),
    Hazard(
        hazardId: 'h2', inspectionId: 'i1', householdId: 'u1', roomId: kitchen.roomId,
        type: 'Overloaded electrical socket', severity: HazardSeverity.moderate,
        description: 'Many plugs.', recommendation: 'Spread the load.', anchor: 'counter',
        manuallyPlaced: true, relX: 0.3, relY: 0.3),
  ];
  final inspections = [
    Inspection(
        inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1',
        roomLabel: 'Kitchen', roomId: kitchen.roomId, imageBase64: ''),
  ];
  final app = AppState(
      auth: _FakeAuth(), firestoreService: _FakeDb(layout.rooms, plan, hazards, inspections));
  await app.bootstrap();
  return app;
}

Future<void> _pump(WidgetTester tester, AppState app, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider.value(
    value: app,
    child: const MaterialApp(home: Scaffold(body: Padding(
      padding: EdgeInsets.all(16),
      child: FloorPlanScreen(),
    ))),
  ));
  await tester.pumpAndSettle();
}

/// Taps the plan at a canvas point by mapping through the viewer.
Future<void> _tapCanvas(WidgetTester tester, double x, double y) async {
  final viewer = find.byType(InteractiveViewer);
  await tester.ensureVisible(viewer);
  await tester.pumpAndSettle();
  final controller = tester.widget<InteractiveViewer>(viewer).transformationController!;
  final m = controller.value;
  final s = m.getMaxScaleOnAxis();
  final t = m.getTranslation();
  final origin = tester.getTopLeft(viewer);
  await tester.tapAt(origin + Offset(t.x + x * s, t.y + y * s));
  await tester.pumpAndSettle();
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in [const Size(1440, 1000), const Size(400, 860)]) {
    testWidgets('floor plan screen works at ${size.width.toInt()} px wide', (tester) async {
      final app = await tester.runAsync(_appState);
      await _pump(tester, app!, size);
      expect(find.text('AI Floor Plan & Escape Planner'), findsOneWidget);

      final room = app.currentRooms.firstWhere((r) => r.roomType == 'Kitchen');
      final hz = app.hazardPositionsForRoom(room);

      // Select a room, a piece of furniture and both hazards, in view
      // and in edit mode.
      for (final edit in [false, true]) {
        if (edit) {
          await _tapText(tester, 'Edit floor plan layout');
        }
        await _tapCanvas(tester, room.x + 6, room.y + room.height - 6);
        final f = room.furniture.first;
        await _tapCanvas(tester, room.x + f.relX * room.width, room.y + f.relY * room.height);
        for (final p in hz.values) {
          await _tapCanvas(tester, room.x + p.x * room.width, room.y + p.y * room.height);
          if (find.text('Close').evaluate().isNotEmpty) {
            await _tapText(tester, 'Close');
          }
        }
        if (edit) {
          await _tapText(tester, 'Done editing layout');
        }
      }

      await _tapText(tester, '3D');
      await _tapText(tester, '2D Plan');
      expect(tester.takeException(), isNull);
    });
  }

  // The app used to treat a room it guessed as the exit, so it showed an exit
  // nobody had marked and hid that room's "Set as exit" button.
  testWidgets('a plan without an exit says so, and any room can be set as exit', (tester) async {
    final app = (await tester.runAsync(_appState))!;
    app.currentFloorPlan!
      ..doors.removeWhere((d) => d.roomBId == null)
      ..exitRoomId = null;
    await _pump(tester, app, const Size(1440, 1000));
    expect(app.hasDefinedExit, isFalse);
    expect(find.text('Not marked'), findsOneWidget);

    final guessed = app.currentRooms.firstWhere((r) => r.roomId == app.effectiveExitRoomId);
    await _tapText(tester, 'Edit floor plan layout');
    await _tapCanvas(tester, guessed.x + 6, guessed.y + guessed.height - 6);
    expect(find.text('Escape route ends here'), findsNothing);
    await _tapText(tester, 'Set as exit');
    expect(app.hasDefinedExit, isTrue);
    expect(find.text('Not marked'), findsNothing);
    expect(find.text('Escape route ends here'), findsOneWidget);
  });

  // The map used to get only the height left over by the status bar and the
  // controls, which is zero in a short window, so it vanished.
  for (final size in const [
    Size(526, 459), // short browser window
    Size(360, 640), // small phone
    Size(740, 360), // phone in landscape
    Size(1440, 900), // desktop
  ]) {
    testWidgets('fire drill map stays visible at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = await _appState();
      await tester.pumpWidget(MaterialApp(home: FireDrillScreen(appState: state)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(InteractiveViewer)).height, greaterThanOrEqualTo(200));
      // The controls must still be reachable.
      await tester.ensureVisible(find.text('Play'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Play'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Pause'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(1280, 800), Size(360, 640)]) {
    testWidgets('generate dialog reuses inspected rooms at ${size.width.toInt()} px wide',
        (tester) async {
      // 1x1 PNG
      const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
      Inspection insp(String id, String label, int day, [String photo = png]) => Inspection(
          inspectionId: id, householdId: 'u1', createdByUserId: 'u1',
          roomLabel: label, imageBase64: photo, date: DateTime(2026, 12, day));
      final layout = FloorPlanService.generateLayout(planId: 'p', householdId: 'u1', rooms: [
        FloorPlanGeneratorInput(roomType: 'Kitchen', imageBytes: base64Decode(png)),
      ]);
      final app = AppState(
          auth: _FakeAuth(),
          firestoreService: _FakeDb(
              layout.rooms, FloorPlan(planId: 'p', householdId: 'u1', doors: layout.doors), [], [
            insp('old', 'Kitchen', 1),
            insp('new', 'Kitchen', 5),
            insp('study', 'Study', 3),
            insp('nophoto', 'Garage', 4, ''),
          ]));
      await app.bootstrap();
      await _pump(tester, app, size);

      final open = find.textContaining(RegExp('Generate|Regenerate')).first;
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('From inspections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From inspections'));
      await tester.pumpAndSettle();

      // Latest inspection per room, and only those with a photo.
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      expect(find.textContaining('5 Dec 2026'), findsOneWidget);
      expect(find.textContaining('1 Dec 2026'), findsNothing);
      expect(find.text('Garage'), findsNothing);

      // Leave the kitchen out, add the study with its own name.
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Kitchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add 1 room(s)'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Study'), findsOneWidget);

      // The study is no longer offered; adding the rest disables the button.
      await tester.ensureVisible(find.text('From inspections'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From inspections'));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsOneWidget);
      await tester.tap(find.text('Add 1 room(s)'));
      await tester.pumpAndSettle();
      final button = tester.widget<OutlinedButton>(
          find.ancestor(of: find.text('From inspections'), matching: find.byWidgetPredicate((w) => w is OutlinedButton)));
      expect(button.onPressed, isNull);
      expect(tester.takeException(), isNull);
    });
  }
}
