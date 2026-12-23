// Export PDF Safety Report (Use Case 4.3.14).
//
// Pulls together the household's Safety Score, inspection history,
// detected hazards, alerts, appliance passport and floor plan into a single
// shareable PDF, matching "the homeowner selects the export option" ->
// "the system retrieves the relevant safety information" -> "the system
// generates the PDF report" flow from the use case description.

import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/models.dart';
import 'safety_scoring_service.dart';

class PdfReportService {
  static final _navy = PdfColor.fromInt(0xFF0B1E3D);
  static final _gold = PdfColor.fromInt(0xFFE4B23A);
  static final _grey = PdfColor.fromInt(0xFF6B7280);

  /// Builds the report and opens the share sheet. Returns the PDF bytes;
  /// [share] false only builds them (used by tests).
  static Future<Uint8List> generateAndShare({
    required HgUser user,
    required int householdScore,
    required String riskLevel,
    required List<Inspection> inspections,
    required Map<String, List<Hazard>> hazardsByInspection,
    required Map<String, SafetyScoreRecord> scoreByInspection,
    required List<Appliance> appliances,
    required List<Room> rooms,
    // Which sections to include (the user picks these before exporting).
    bool includeInspections = true,
    bool includeHazards = true,
    bool includeAppliances = true,
    bool includeFloorPlan = true,
    // Alerts raised in the chosen period (already filtered by the caller):
    // a summary, then the full list.
    List<HgAlert> alerts = const [],
    bool includeAlerts = true,
    // Shown under the title, e.g. "Period: last 30 days".
    String? periodLabel,
    // The 2D floor plan drawn as a picture (with hazards, appliances and
    // the escape route), or null when the household has no plan yet.
    Uint8List? floorPlanPng,
    bool share = true,
  }) async {
    // The app's own font (Manrope): the PDF's built-in Helvetica has no
    // Unicode, so dashes, dots and curly quotes in alert and hazard text
    // would come out blank or garbled.
    final doc = pw.Document(
      theme: pw.ThemeData.withFont(
        base: pw.Font.ttf(await rootBundle.load('assets/fonts/Manrope-Regular.ttf')),
        bold: pw.Font.ttf(await rootBundle.load('assets/fonts/Manrope-Bold.ttf')),
      ),
    );
    final dateFmt = DateFormat('d MMM yyyy, HH:mm');

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        header: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: PdfColors.grey300)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Home Safety Inspection System - Safety Report',
                  style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold, color: _navy, fontSize: 12)),
              pw.Text(dateFmt.format(DateTime.now()),
                  style: pw.TextStyle(color: _grey, fontSize: 9)),
            ],
          ),
        ),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: pw.TextStyle(color: _grey, fontSize: 9)),
        ),
        build: (ctx) => [
          pw.SizedBox(height: 12),
          pw.Text('Household Safety Report',
              style: pw.TextStyle(
                  fontSize: 22, fontWeight: pw.FontWeight.bold, color: _navy)),
          pw.SizedBox(height: 4),
          pw.Text('Prepared for ${user.name} (${user.email})',
              style: pw.TextStyle(color: _grey, fontSize: 10)),
          if (periodLabel != null) ...[
            pw.SizedBox(height: 2),
            pw.Text('Period: $periodLabel',
                style: pw.TextStyle(color: _grey, fontSize: 10)),
          ],
          pw.SizedBox(height: 18),
          _scoreBanner(householdScore, riskLevel),
          if (includeHazards) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('What to Fix First'),
            pw.SizedBox(height: 8),
            ..._fixFirst(inspections, hazardsByInspection, scoreByInspection, householdScore),
          ],
          if (includeInspections) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('Room Scores'),
            pw.SizedBox(height: 8),
            _roomScores(inspections, hazardsByInspection, scoreByInspection),
          ],
          if (includeInspections) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('Inspection History'),
            pw.SizedBox(height: 8),
            _inspectionTable(inspections, scoreByInspection, hazardsByInspection),
          ],
          if (includeHazards) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('Detected Hazards & Recommendations'),
            pw.SizedBox(height: 8),
            ..._hazardDetails(inspections, hazardsByInspection),
          ],
          if (includeAlerts) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('Alerts'),
            pw.SizedBox(height: 8),
            ..._alertSection(alerts),
          ],
          if (includeAppliances) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('Appliance Passport'),
            pw.SizedBox(height: 8),
            _applianceTable(appliances),
          ],
          if (includeFloorPlan) ...[
            pw.SizedBox(height: 20),
            _sectionTitle('Floor Plan Overview'),
            pw.SizedBox(height: 8),
            if (floorPlanPng != null) ...[
              pw.Center(
                child: pw.Image(pw.MemoryImage(floorPlanPng),
                    height: 380, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                  'Markers: hazards are coloured by severity (red Critical, orange High, '
                  'yellow Moderate, green Low); yellow squares are appliances; the blue '
                  'line is the escape route to the exit.',
                  style: pw.TextStyle(color: _grey, fontSize: 8.5)),
              pw.SizedBox(height: 8),
            ],
            _roomList(rooms),
          ],
        ],
      ),
    );

    final bytes = await doc.save();
    if (!share) return bytes;
    await Printing.sharePdf(
      bytes: bytes,
      filename:
          'HomeSafetyInspectionSystem_SafetyReport_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf',
    );
    return bytes;
  }

  // ------------------------------------------------------------ Alerts section
  /// Summary (totals by severity and by source, how many are unread), then
  /// every alert in the period, newest first.
  static List<pw.Widget> _alertSection(List<HgAlert> alerts) {
    if (alerts.isEmpty) {
      return [
        pw.Text('No alerts were raised in this period.',
            style: pw.TextStyle(color: _grey, fontSize: 10)),
      ];
    }
    final sorted = [...alerts]..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    final bySeverity = <HazardSeverity, int>{};
    final bySource = <String, int>{};
    for (final a in sorted) {
      bySeverity[a.severity] = (bySeverity[a.severity] ?? 0) + 1;
      bySource[a.source] = (bySource[a.source] ?? 0) + 1;
    }
    final unread = sorted.where((a) => !a.read).length;
    final sources = bySource.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final dateFmt = DateFormat('d MMM yyyy, HH:mm');
    final important = sorted
        .where((a) => a.severity == HazardSeverity.high || a.severity == HazardSeverity.critical)
        .take(20)
        .toList();

    pw.Widget stat(String label, String value) => pw.Expanded(
          child: pw.Container(
            padding: const pw.EdgeInsets.all(8),
            margin: const pw.EdgeInsets.only(right: 6),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.circular(6),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(value,
                    style: pw.TextStyle(
                        fontSize: 16, fontWeight: pw.FontWeight.bold, color: _navy)),
                pw.Text(label, style: pw.TextStyle(fontSize: 8.5, color: _grey)),
              ],
            ),
          ),
        );

    return [
      _subLabel('Summary'),
      pw.SizedBox(height: 6),
      pw.Row(children: [
        stat('Total alerts', '${sorted.length}'),
        for (final s in HazardSeverity.values.reversed)
          stat(s.label, '${bySeverity[s] ?? 0}'),
        stat('Unread', '$unread'),
      ]),
      pw.SizedBox(height: 6),
      pw.Text(
          'By source: ${sources.map((e) => '${e.key} (${e.value})').join(', ')}.',
          style: const pw.TextStyle(fontSize: 9.5)),
      pw.SizedBox(height: 10),
      _subLabel('High and Critical Alerts (latest ${important.length})'),
      pw.SizedBox(height: 6),
      if (important.isEmpty)
        pw.Text('No high or critical alerts in this period.',
            style: pw.TextStyle(color: _grey, fontSize: 10))
      else
      pw.TableHelper.fromTextArray(
        headerDecoration: pw.BoxDecoration(color: PdfColors.grey200),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5),
        cellStyle: const pw.TextStyle(fontSize: 8.5),
        cellAlignment: pw.Alignment.centerLeft,
        columnWidths: {
          0: const pw.FixedColumnWidth(82),
          1: const pw.FixedColumnWidth(88),
          2: const pw.FixedColumnWidth(52),
          3: const pw.FlexColumnWidth(),
        },
        headers: ['Date', 'Source', 'Severity', 'Message'],
        data: [
          for (final a in important)
            [dateFmt.format(a.timestamp), a.source, a.severity.label, a.message],
        ],
      ),
      pw.SizedBox(height: 4),
      pw.Text(
          'The report lists only the latest 20 high and critical alerts; all '
          '${sorted.length} alerts are in the app\'s Alerts page.',
          style: pw.TextStyle(color: _grey, fontSize: 8.5)),
    ];
  }

  /// Latest inspection of each room, newest first.
  static List<Inspection> _latestPerRoom(List<Inspection> inspections) {
    final byDate = [...inspections]..sort((a, b) => b.date.compareTo(a.date));
    final seen = <String>{};
    return [for (final i in byDate) if (seen.add(i.roomLabel)) i];
  }

  // ------------------------------------------------------------ Fix first
  /// The open hazards that cost the most points, and how much fixing them
  /// would raise the household score (same rule as the dashboard briefing).
  static List<pw.Widget> _fixFirst(
    List<Inspection> inspections,
    Map<String, List<Hazard>> hazardsByInspection,
    Map<String, SafetyScoreRecord> scoreByInspection,
    int householdScore,
  ) {
    final latest = _latestPerRoom(inspections)
        .where((i) => scoreByInspection[i.inspectionId] != null)
        .toList();
    final open = [
      for (final i in latest)
        for (final h in (hazardsByInspection[i.inspectionId] ?? const <Hazard>[])
            .where((h) => !h.isFixed))
          (h: h, room: i.roomLabel, inspectionId: i.inspectionId),
    ]..sort((a, b) => b.h.severity.scoreDeduction.compareTo(a.h.severity.scoreDeduction));
    if (open.isEmpty) {
      return [
        pw.Text('No open hazards: every hazard found has been marked as fixed.',
            style: pw.TextStyle(color: _grey, fontSize: 10)),
      ];
    }
    final fixes = open.take(3).toList();
    final projected = SafetyScoringEngine.householdScore([
      for (final i in latest)
        (scoreByInspection[i.inspectionId]!.score +
                fixes
                    .where((f) => f.inspectionId == i.inspectionId)
                    .fold<int>(0, (sum, f) => sum + f.h.severity.scoreDeduction))
            .clamp(0, 100),
    ]);
    return [
      pw.TableHelper.fromTextArray(
        headerDecoration: pw.BoxDecoration(color: PdfColors.grey200),
        headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5),
        cellStyle: const pw.TextStyle(fontSize: 9),
        cellAlignment: pw.Alignment.centerLeft,
        columnWidths: {
          0: const pw.FixedColumnWidth(20),
          1: const pw.FlexColumnWidth(2),
          2: const pw.FixedColumnWidth(70),
          3: const pw.FixedColumnWidth(55),
          4: const pw.FlexColumnWidth(3),
        },
        headers: ['#', 'Hazard', 'Room', 'Severity', 'How to fix'],
        data: [
          for (var k = 0; k < fixes.length; k++)
            [
              '${k + 1}',
              fixes[k].h.type,
              fixes[k].room,
              '${fixes[k].h.severity.label} (-${fixes[k].h.severity.scoreDeduction})',
              fixes[k].h.recommendation,
            ],
        ],
      ),
      pw.SizedBox(height: 6),
      pw.Text(
          projected > householdScore
              ? 'Fixing ${fixes.length == 1 ? 'this hazard' : 'these ${fixes.length} hazards'} '
                  'would raise the household Safety Score from $householdScore to $projected.'
              : 'Open hazards: ${open.length}.',
          style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: _navy)),
    ];
  }

  // ------------------------------------------------------------ Room scores
  static pw.Widget _roomScores(
    List<Inspection> inspections,
    Map<String, List<Hazard>> hazardsByInspection,
    Map<String, SafetyScoreRecord> scoreByInspection,
  ) {
    final latest = _latestPerRoom(inspections);
    if (latest.isEmpty) {
      return pw.Text('No rooms have been inspected yet.',
          style: pw.TextStyle(color: _grey, fontSize: 10));
    }
    final fmt = DateFormat('d MMM yyyy');
    return pw.TableHelper.fromTextArray(
      headerDecoration: pw.BoxDecoration(color: PdfColors.grey200),
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5),
      cellStyle: const pw.TextStyle(fontSize: 9),
      cellAlignment: pw.Alignment.centerLeft,
      headers: ['Room', 'Last inspected', 'Score', 'Risk level', 'Open hazards'],
      data: [
        for (final i in latest)
          [
            i.roomLabel,
            fmt.format(i.date),
            scoreByInspection[i.inspectionId]?.score.toString() ?? '-',
            scoreByInspection[i.inspectionId]?.riskLevel ?? '-',
            '${(hazardsByInspection[i.inspectionId] ?? const <Hazard>[]).where((h) => !h.isFixed).length}',
          ],
      ],
    );
  }

  static pw.Widget _subLabel(String text) => pw.Text(text,
      style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold, color: _navy));

  static pw.Widget _sectionTitle(String title) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 4),
        decoration: pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: _gold, width: 2)),
        ),
        child: pw.Text(title,
            style: pw.TextStyle(
                fontSize: 14, fontWeight: pw.FontWeight.bold, color: _navy)),
      );

  static pw.Widget _scoreBanner(int score, String riskLevel) => pw.Container(
        padding: const pw.EdgeInsets.all(16),
        decoration: pw.BoxDecoration(
          color: _navy,
          borderRadius: pw.BorderRadius.circular(8),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Household Safety Score',
                    style:
                        pw.TextStyle(color: PdfColors.white, fontSize: 11)),
                pw.SizedBox(height: 4),
                pw.Text('Risk level: $riskLevel',
                    style: pw.TextStyle(color: _gold, fontSize: 11)),
              ],
            ),
            pw.Text('$score',
                style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 34,
                    fontWeight: pw.FontWeight.bold)),
          ],
        ),
      );

  static pw.Widget _inspectionTable(
    List<Inspection> inspections,
    Map<String, SafetyScoreRecord> scoreByInspection,
    Map<String, List<Hazard>> hazardsByInspection,
  ) {
    if (inspections.isEmpty) {
      return pw.Text('No inspections have been completed yet.',
          style: pw.TextStyle(color: _grey, fontSize: 10));
    }
    final dateFmt = DateFormat('d MMM yyyy');
    return pw.TableHelper.fromTextArray(
      headerDecoration: pw.BoxDecoration(color: PdfColors.grey200),
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
      cellStyle: const pw.TextStyle(fontSize: 9),
      cellAlignment: pw.Alignment.centerLeft,
      headers: ['Date', 'Room', 'Score', 'Risk Level', 'Hazards'],
      data: inspections
          .map((i) => [
                dateFmt.format(i.date),
                i.roomLabel,
                '${scoreByInspection[i.inspectionId]?.score ?? '-'}',
                scoreByInspection[i.inspectionId]?.riskLevel ?? '-',
                '${hazardsByInspection[i.inspectionId]?.length ?? 0}',
              ])
          .toList(),
    );
  }

  static List<pw.Widget> _hazardDetails(
    List<Inspection> inspections,
    Map<String, List<Hazard>> hazardsByInspection,
  ) {
    final widgets = <pw.Widget>[];
    for (final insp in inspections) {
      final hazards = hazardsByInspection[insp.inspectionId] ?? [];
      if (hazards.isEmpty) continue;
      widgets.add(pw.Padding(
        padding: const pw.EdgeInsets.only(top: 6, bottom: 2),
        child: pw.Text(
          '${insp.roomLabel} - ${DateFormat('d MMM yyyy').format(insp.date)}',
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10.5),
        ),
      ));
      for (final h in hazards) {
        widgets.add(pw.Padding(
          padding: const pw.EdgeInsets.only(left: 8, bottom: 4),
          child: pw.Bullet(
            text:
                h.isFixed
                    ? '${h.type} (${h.severity.label}) - FIXED on ${DateFormat('d MMM yyyy').format(h.fixedAt!)}: ${h.description}'
                    : '${h.type} (${h.severity.label}): ${h.description} - Recommendation: ${h.recommendation}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        ));
      }
    }
    if (widgets.isEmpty) {
      widgets.add(pw.Text('No hazards have been detected.',
          style: pw.TextStyle(color: _grey, fontSize: 10)));
    }
    return widgets;
  }

  static pw.Widget _applianceTable(List<Appliance> appliances) {
    if (appliances.isEmpty) {
      return pw.Text('No appliances registered yet.',
          style: pw.TextStyle(color: _grey, fontSize: 10));
    }
    final dateFmt = DateFormat('d MMM yyyy');
    return pw.TableHelper.fromTextArray(
      headerDecoration: pw.BoxDecoration(color: PdfColors.grey200),
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
      cellStyle: const pw.TextStyle(fontSize: 9),
      headers: ['Appliance', 'Room', 'Purchased', 'Lifecycle', 'Risk'],
      data: appliances
          .map((a) => [
                '${a.brand} ${a.model}',
                a.roomLabel,
                dateFmt.format(a.purchaseDate),
                '${(a.lifecycleRemainingFraction * 100).round()}% remaining',
                a.riskLevel,
              ])
          .toList(),
    );
  }

  static pw.Widget _roomList(List<Room> rooms) {
    if (rooms.isEmpty) {
      return pw.Text('No floor plan has been generated yet.',
          style: pw.TextStyle(color: _grey, fontSize: 10));
    }
    return pw.Wrap(
      spacing: 6,
      runSpacing: 6,
      children: rooms
          .map((r) => pw.Container(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey400),
                  borderRadius: pw.BorderRadius.circular(4),
                ),
                child: pw.Text(r.roomType, style: const pw.TextStyle(fontSize: 9)),
              ))
          .toList(),
    );
  }
}
