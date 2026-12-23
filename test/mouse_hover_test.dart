// Regression test: moving a mouse over the Inspection History detail page
// (photo with hazard boxes) and the Floor Plan page (hazard markers) must
// not throw. A layout error on either page surfaces as "Cannot hit test a
// render box with no size" during mouse tracking, followed by endless
// mouse_tracker assertions.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/screens/floorplan/floor_plan_screen.dart';
import 'package:homeguard_ai/screens/inspector/ai_safety_inspector_screen.dart';
import 'package:homeguard_ai/screens/settings/settings_screen.dart';
import 'package:homeguard_ai/widgets/image_picker_box.dart';
import 'package:homeguard_ai/screens/inspector/inspection_detail_screen.dart';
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
  final FloorPlan plan;
  final List<Room> rooms;
  final List<Inspection> inspections;
  final List<Hazard> hazards;
  final List<SafetyScoreRecord> scores;
  _FakeDb(this.plan, this.rooms, this.inspections, this.hazards, this.scores);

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
  Future<List<SafetyScoreRecord>> loadSafetyScores(String householdId) async => scores;
  @override
  Future<List<Appliance>> loadAppliances(String householdId) async => [];
  @override
  Future<List<Reminder>> loadReminders(String householdId) async => [];
  @override
  Future<List<HgAlert>> loadAlerts(String householdId) async => [];
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

// A photo with real detail so it passes the inspector's image-quality check.
Future<Uint8List> _photo() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, 800, 1000), Paint()..color = Colors.white);
  const colors = [
    Colors.red, Colors.green, Colors.blue, Colors.orange, Colors.black, Colors.purple
  ];
  for (var i = 0; i < 60; i++) {
    c.drawRect(
        Rect.fromLTWH((i * 37 % 740).toDouble(), (i * 61 % 940).toDouble(), 48, 48),
        Paint()..color = colors[i % colors.length]);
  }
  for (var i = 0; i < 24; i++) {
    c.drawLine(Offset((i * 41 % 800).toDouble(), 0),
        Offset((i * 29 % 800).toDouble(), 1000),
        Paint()
          ..color = Colors.black
          ..strokeWidth = 2);
  }
  final img = await rec.endRecording().toImage(800, 1000);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<AppState> _app(Uint8List photo, {String builtInAiKey = 'AIza-test'}) async {
  final layout = FloorPlanService.generateLayout(planId: 'p', householdId: 'u1', rooms: [
    for (final t in ['Bedroom', 'Kitchen', 'Living Room', 'Bathroom'])
      FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
  ]);
  final kitchen = layout.rooms.firstWhere((r) => r.roomType == 'Kitchen');
  Hazard hz(String id, String type, String sev, String anchor, List<double>? box) => Hazard(
      hazardId: id, inspectionId: 'i1', householdId: 'u1', roomId: kitchen.roomId,
      type: type, severity: hazardSeverityFromString(sev),
      description: 'A fairly long description of what is visible in the photo and why it is unsafe.',
      recommendation: 'A practical recommendation for the homeowner to reduce the risk.',
      anchor: anchor, imageBox: box);
  final a = AppState(
    auth: _FakeAuth(),
    firestoreService: _FakeDb(
      FloorPlan(planId: 'p', householdId: 'u1', doors: layout.doors),
      layout.rooms,
      [
        Inspection(
            inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1', roomLabel: 'Kitchen',
            roomId: kitchen.roomId, imageBase64: base64Encode(photo), analysedBy: 'gemini'),
      ],
      [
        hz('h1', 'Adjacent Heat-Producing Appliances next to the fridge', 'moderate', 'fridge',
            [0.6, 0.1, 0.9, 0.7]),
        hz('h2', 'Combustible Window Coverings Near Heat Source', 'moderate', 'window',
            [0.0, 0.2, 0.2, 0.5]),
        hz('h3', 'Missing Smoke Alarm', 'low', 'ceiling', null),
      ],
      [
        SafetyScoreRecord(
            scoreId: 's1', inspectionId: 'i1', householdId: 'u1', score: 78, riskLevel: 'Good',
            breakdown: ['-9 pts — Adjacent Heat-Producing Appliances (Moderate severity)']),
      ],
    ),
    builtInAiKey: builtInAiKey,
    backupGroqKey: '',
  );
  await a.bootstrap();
  return a;
}

Future<void> _sweepMouse(WidgetTester tester, Size size) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  for (var y = 10.0; y < size.height; y += 37) {
    for (var x = 10.0; x < size.width; x += 53) {
      await mouse.moveTo(Offset(x, y));
    }
    await tester.pump();
  }
  await mouse.removePointer();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in [const Size(1440, 900), const Size(1100, 800), const Size(400, 860)]) {
    testWidgets('mouse over inspection detail at ${size.width.toInt()} wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final photo = (await tester.runAsync(_photo))!;
      final app = (await tester.runAsync(() => _app(photo)))!;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(
          home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: InspectionDetailScreen(inspectionId: 'i1'))),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await _sweepMouse(tester, size);

      // Marking mode too.
      await tester.ensureVisible(find.text('Mark / adjust positions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mark / adjust positions'));
      await tester.pumpAndSettle();
      await _sweepMouse(tester, size);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mouse over floor plan with hazards at ${size.width.toInt()} wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final photo = (await tester.runAsync(_photo))!;
      final app = (await tester.runAsync(() => _app(photo)))!;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(
          home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: FloorPlanScreen())),
        ),
      ));
      await tester.pumpAndSettle();
      await _sweepMouse(tester, size);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mouse over inspector result at ${size.width.toInt()} wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final photo = (await tester.runAsync(_photo))!;
      // Offline engine, so the analysis runs without network.
      final app = (await tester.runAsync(() => _app(photo, builtInAiKey: '')))!;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(
          home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: AiSafetyInspectorScreen())),
        ),
      ));
      tester.widget<ImagePickerBox>(find.byType(ImagePickerBox)).onPicked(photo);
      await tester.pump();
      await tester.ensureVisible(find.text('Analyse Image'));
      await tester.tap(find.text('Analyse Image'));
      await tester.pump();
      // Let the image-quality decode (real async) finish first.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      expect(find.text('Complete'), findsOneWidget);
      await _sweepMouse(tester, size);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mouse over settings at ${size.width.toInt()} wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final photo = (await tester.runAsync(_photo))!;
      final app = (await tester.runAsync(() => _app(photo)))!;
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: const MaterialApp(
          home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: SettingsScreen())),
        ),
      ));
      await tester.pumpAndSettle();
      await _sweepMouse(tester, size);
      expect(tester.takeException(), isNull);
    });
  }
}
