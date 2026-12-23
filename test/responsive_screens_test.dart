// Every screen, through the real router and app shell, at phone, tablet
// and desktop sizes: no layout errors (overflows), and on desktop no
// errors while a mouse moves over the page. The app is mobile-first, so
// the phone sizes matter most.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/providers/app_state.dart';
import 'package:homeguard_ai/router/app_router.dart';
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
  final bool signedIn;
  _FakeAuth(this.signedIn);
  @override
  User? get currentUser => signedIn ? _FakeUser() : null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDb implements FirestoreService {
  final Map<String, Object> d;
  _FakeDb(this.d);

  @override
  Future<HgUser?> loadUser(String userId) async => HgUser(
      userId: 'u1', name: 'Alexandra Tan', email: 'alexandra.tan@example.com',
      role: UserRole.homeowner, householdId: 'u1');
  @override
  Future<FamilyGroup?> loadFamilyGroupByOwner(String ownerId) async => null;
  @override
  Future<List<String>> loadJoinedHouseholdIds(String memberUserId) async => [];
  @override
  Future<List<FloorPlan>> loadFloorPlans(String householdId) async => [d['plan'] as FloorPlan];
  @override
  Future<List<Room>> loadRooms(String householdId) async => d['rooms'] as List<Room>;
  @override
  Future<List<EscapePlan>> loadEscapePlans(String householdId) async => [];
  @override
  Future<List<Inspection>> loadInspections(String householdId) async =>
      d['inspections'] as List<Inspection>;
  @override
  Future<List<Hazard>> loadHazards(String householdId) async => d['hazards'] as List<Hazard>;
  @override
  Future<List<SafetyScoreRecord>> loadSafetyScores(String householdId) async =>
      d['scores'] as List<SafetyScoreRecord>;
  @override
  Future<List<Appliance>> loadAppliances(String householdId) async =>
      d['appliances'] as List<Appliance>;
  @override
  Future<List<Reminder>> loadReminders(String householdId) async =>
      d['reminders'] as List<Reminder>;
  @override
  Future<List<HgAlert>> loadAlerts(String householdId) async => d['alerts'] as List<HgAlert>;
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

Future<Uint8List> _photo() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 1024, 768), Paint()..color = Colors.grey);
  final img = await rec.endRecording().toImage(1024, 768);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<AppState> _app({bool signedIn = true}) async {
  final photo = await _photo();
  final layout = FloorPlanService.generateLayout(planId: 'p', householdId: 'u1', rooms: [
    for (final t in ['Bedroom', 'Kitchen', 'Living Room', 'Bathroom'])
      FloorPlanGeneratorInput(roomType: t, imageBytes: Uint8List(0)),
  ]);
  final kitchen = layout.rooms.firstWhere((r) => r.roomType == 'Kitchen');
  Hazard hz(String id, String type, HazardSeverity s, String anchor, List<double>? box) => Hazard(
      hazardId: id, inspectionId: 'i1', householdId: 'u1', roomId: kitchen.roomId, type: type,
      severity: s,
      description: 'The fridge stands directly beside the built-in oven column, so heat from '
          'the oven reaches the fridge compressor.',
      recommendation: 'Leave a gap or fit a heat-insulating panel between the two appliances.',
      anchor: anchor, imageBox: box);
  final appliance = Appliance(
      applianceId: 'a1', householdId: 'u1', roomId: kitchen.roomId, roomLabel: 'Kitchen',
      brand: 'Panasonic', model: 'NR-BX471WGKH Inverter Refrigerator', category: 'Refrigerator',
      purchaseDate: DateTime(2016, 3, 1), estimatedLifespanYears: 10, placedOnFloorPlan: true,
      relX: 0.8, relY: 0.3);
  final a = AppState(
    auth: _FakeAuth(signedIn),
    firestoreService: _FakeDb({
      'plan': FloorPlan(planId: 'p', householdId: 'u1', doors: layout.doors),
      'rooms': layout.rooms,
      'inspections': [
        Inspection(
            inspectionId: 'i1', householdId: 'u1', createdByUserId: 'u1', roomLabel: 'Kitchen',
            roomId: kitchen.roomId, imageBase64: base64Encode(photo), analysedBy: 'gemini'),
      ],
      'hazards': [
        hz('h1', 'Fridge next to the built-in oven column', HazardSeverity.moderate, 'fridge',
            [0.6, 0.1, 0.9, 0.7]),
        hz('h2', 'Window blinds right beside the gas hob', HazardSeverity.high, 'window',
            [0.0, 0.2, 0.2, 0.5]),
        hz('h3', 'No smoke or heat alarm visible', HazardSeverity.low, 'ceiling', null),
      ],
      'scores': [
        SafetyScoreRecord(
            scoreId: 's1', inspectionId: 'i1', householdId: 'u1', score: 71,
            riskLevel: 'Moderate', breakdown: [
          '-9 pts — Fridge next to the built-in oven column (Moderate severity)',
          '-16 pts — Window blinds right beside the gas hob (High severity)',
          '-4 pts — No smoke or heat alarm visible (Low severity)',
        ]),
      ],
      'appliances': [appliance],
      'reminders': [
        Reminder(reminderId: 'r1', applianceId: 'a1', householdId: 'u1',
            dueDate: DateTime.now().add(const Duration(days: 5)), notes: 'Clean the condenser coils'),
      ],
      'alerts': [
        HgAlert(alertId: 'al1', householdId: 'u1', source: 'AI Safety Inspector',
            message: 'Critical hazard detected in Kitchen: Gas hose cracked near the hob.',
            severity: HazardSeverity.critical),
      ],
    }),
    builtInAiKey: '',
    backupGroqKey: '',
  );
  await a.bootstrap();
  return a;
}

const _locations = [
  '/dashboard',
  '/inspector',
  '/inspector/history',
  '/inspector/history/i1',
  '/floorplan',
  '/appliances',
  '/appliances/add',
  '/appliances/edit/a1',
  '/sound',
  '/family',
  '/alerts',
  '/settings',
  '/more',
  '/guide',
];

const _sizes = {
  'small phone 360x760': Size(360, 760),
  'phone 390x844': Size(390, 844),
  'tablet 820x1180': Size(820, 1180),
  'desktop 1440x900': Size(1440, 900),
};

Future<void> _scrollAll(WidgetTester tester) async {
  // Fling every vertical scrollable to the bottom, so lazily built content
  // gets laid out too.
  for (final s in find.byType(Scrollable).evaluate().toList()) {
    final state = (s as StatefulElement).state as ScrollableState;
    if (state.axisDirection != AxisDirection.down) continue;
    final pos = state.position;
    if (!pos.hasContentDimensions || pos.maxScrollExtent <= 0) continue;
    pos.jumpTo(pos.maxScrollExtent);
    await tester.pump();
  }
}

Future<void> _sweepMouse(WidgetTester tester, Size size) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  for (var y = 10.0; y < size.height; y += 45) {
    for (var x = 10.0; x < size.width; x += 70) {
      await mouse.moveTo(Offset(x, y));
    }
  }
  await mouse.removePointer();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final entry in _sizes.entries) {
    testWidgets('every screen lays out on ${entry.key}', (tester) async {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = (await tester.runAsync(_app))!;
      final router = buildRouter(app);
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pumpAndSettle();

      // Collect every layout error (with where it came from) before failing.
      final problems = <String>[];
      final previous = FlutterError.onError;
      String? current;
      FlutterError.onError = (details) {
        final file = RegExp(r'lib/[\w/]+\.dart:\d+').firstMatch(details.toString())?.group(0) ?? '?';
        final msg = details.exceptionAsString().split('\n').first;
        final p = '$current: $msg  @ $file';
        if (!problems.contains(p)) problems.add(p);
      };
      addTearDown(() => FlutterError.onError = previous);

      for (final location in _locations) {
        current = location;
        router.go(location);
        await tester.pumpAndSettle();
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
        await _scrollAll(tester);
        if (entry.value.width >= 1024) await _sweepMouse(tester, entry.value);
      }
      FlutterError.onError = previous;
      expect(problems, isEmpty, reason: '${entry.key}:\n${problems.join('\n')}');
    });
  }

  testWidgets('phone: bottom navigation reaches every section, back goes up', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = (await tester.runAsync(_app))!;
    final router = buildRouter(app);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);

    String where() => router.routerDelegate.currentConfiguration.uri.path;
    for (final (label, path) in [
      ('Inspect', '/inspector'),
      ('Floor Plan', '/floorplan'),
      ('Appliances', '/appliances'),
      ('More', '/more'),
      ('Home', '/dashboard'),
    ]) {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(label)));
      await tester.pumpAndSettle();
      expect(where(), path);
    }

    // More -> Settings, then the app bar's back arrow returns to More.
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('More')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(where(), '/settings');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(where(), '/more');
  });

  testWidgets('login screen lays out on a small phone', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = (await tester.runAsync(() => _app(signedIn: false)))!;
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp.router(routerConfig: buildRouter(app)),
    ));
    await tester.pumpAndSettle();
    await _scrollAll(tester);
    expect(tester.takeException(), isNull);
  });
}

