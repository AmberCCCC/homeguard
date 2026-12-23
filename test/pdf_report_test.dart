// PDF Safety Report (Use Case 4.3.14): the report builds with the Alerts
// section (summary + full list) and without one.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/services/pdf_report_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // rootBundle (PDF fonts)
  final user = HgUser(
    userId: 'u1',
    name: 'Amber',
    email: 'owner@example.com',
    role: UserRole.homeowner,
    householdId: 'u1',
  );

  HgAlert alert(String id, String source, HazardSeverity s, int daysAgo, {bool read = false}) =>
      HgAlert(
        alertId: id,
        householdId: 'u1',
        source: source,
        message: 'Test alert $id — from $source · “quoted” …',
        severity: s,
        timestamp: DateTime.now().subtract(Duration(days: daysAgo)),
        read: read,
      );

  Future<List<int>> build({List<HgAlert> alerts = const [], bool includeAlerts = true}) =>
      PdfReportService.generateAndShare(
        user: user,
        householdScore: 82,
        riskLevel: 'Low',
        inspections: const [],
        hazardsByInspection: const {},
        scoreByInspection: const {},
        appliances: const [],
        rooms: const [],
        alerts: alerts,
        includeAlerts: includeAlerts,
        periodLabel: 'Last 30 days',
        share: false,
      );

  test('builds a report with an alert summary and list', () async {
    final alerts = [
      alert('a1', 'Sound Guardian', HazardSeverity.critical, 1),
      alert('a2', 'Sound Guardian', HazardSeverity.moderate, 3, read: true),
      alert('a3', 'AI Safety Inspector', HazardSeverity.high, 5),
      // Many alerts must flow onto further pages without errors.
      for (var i = 0; i < 80; i++)
        alert('m$i', 'Appliance Passport', HazardSeverity.low, i % 30),
    ];
    final bytes = await build(alerts: alerts);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');

    // Optional: write the file out to look at it (PDF_OUT=path).
    final out = Platform.environment['PDF_OUT'];
    if (out != null) File(out).writeAsBytesSync(bytes);
  });

  test('builds with no alerts in the period, and with the section off', () async {
    expect((await build()).length, greaterThan(1000));
    expect((await build(includeAlerts: false)).length, greaterThan(1000));
  });
}
