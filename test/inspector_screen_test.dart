// Regression test: the AI Safety Inspector screen must lay out without
// overflowing once a result (photo with hazard boxes + hazard list) is
// shown, at both desktop and phone widths.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/screens/inspector/ai_safety_inspector_screen.dart';
import 'package:homeguard_ai/services/firestore_service.dart';
import 'package:homeguard_ai/widgets/image_picker_box.dart';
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
  Future<List<Inspection>> loadInspections(String householdId) async => [];
  @override
  Future<List<Hazard>> loadHazards(String householdId) async => [];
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

// A photo with real detail (edges and varied brightness) so it passes the
// image-quality check in the AI Safety Inspector.
Future<Uint8List> _photo() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, 800, 800), Paint()..color = Colors.white);
  const colors = [
    Colors.red, Colors.green, Colors.blue, Colors.orange, Colors.black, Colors.purple
  ];
  for (var i = 0; i < 60; i++) {
    c.drawRect(
        Rect.fromLTWH((i * 37 % 740).toDouble(), (i * 53 % 740).toDouble(), 48, 48),
        Paint()..color = colors[i % colors.length]);
  }
  for (var i = 0; i < 24; i++) {
    c.drawLine(Offset((i * 41 % 800).toDouble(), 0),
        Offset((i * 29 % 800).toDouble(), 800),
        Paint()
          ..color = Colors.black
          ..strokeWidth = 2);
  }
  final img = await rec.endRecording().toImage(800, 800);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

// A near-black, featureless photo: too dark / blank to analyse.
Future<Uint8List> _blankPhoto() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(
      const Rect.fromLTWH(0, 0, 800, 800), Paint()..color = const Color(0xFF050505));
  final img = await rec.endRecording().toImage(800, 800);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final size in [const Size(1300, 760), const Size(400, 860)]) {
    testWidgets('inspection result fits at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final app = AppState(auth: _FakeAuth(), firestoreService: _FakeDb(), builtInAiKey: '');
      await tester.runAsync(app.bootstrap);
      final photo = (await tester.runAsync(_photo))!;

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
      await tester.pump(const Duration(seconds: 2)); // offline engine delay
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(find.text('Complete'), findsOneWidget);
      expect(find.text('Mark / adjust positions'), findsOneWidget);

      // Turn on marking and scroll through the whole result.
      await tester.ensureVisible(find.text('Mark / adjust positions'));
      await tester.tap(find.text('Mark / adjust positions'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('New Inspection'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a too-dark / blank photo is rejected and asks for a retake',
      (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final app = AppState(auth: _FakeAuth(), firestoreService: _FakeDb(), builtInAiKey: '');
    await tester.runAsync(app.bootstrap);
    final bad = (await tester.runAsync(_blankPhoto))!;

    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: const MaterialApp(
        home: Scaffold(body: Padding(padding: EdgeInsets.all(16), child: AiSafetyInspectorScreen())),
      ),
    ));
    tester.widget<ImagePickerBox>(find.byType(ImagePickerBox)).onPicked(bad);
    await tester.pump();

    await tester.ensureVisible(find.text('Analyse Image'));
    await tester.tap(find.text('Analyse Image'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pumpAndSettle();

    // The retake message is shown and no inspection result is produced.
    expect(find.text('Please retake the photo'), findsOneWidget);
    expect(find.text('Complete'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
