// Export PDF Safety Report (Use Case 4.3.14).
//
// Pulls together the household's Safety Score, inspection history,
// detected hazards, appliance passport and floor plan into a single
// shareable PDF, matching "the homeowner selects the export option" ->
// "the system retrieves the relevant safety information" -> "the system
// generates the PDF report" flow from the use case description.

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/models.dart';

class PdfReportService {
  static final _navy = PdfColor.fromInt(0xFF0B1E3D);
  static final _gold = PdfColor.fromInt(0xFFE4B23A);
  static final _grey = PdfColor.fromInt(0xFF6B7280);

  static Future<void> generateAndShare({
    required HgUser user,
    required int householdScore,
    required String riskLevel,
    required List<Inspection> inspections,
    required Map<String, List<Hazard>> hazardsByInspection,
    required Map<String, SafetyScoreRecord> scoreByInspection,
    required List<Appliance> appliances,
    required List<Room> rooms,
  }) async {
    final doc = pw.Document();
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
              pw.Text('HomeGuard AI - Safety Report',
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
          pw.SizedBox(height: 18),
          _scoreBanner(householdScore, riskLevel),
          pw.SizedBox(height: 20),
          _sectionTitle('Inspection History'),
          pw.SizedBox(height: 8),
          _inspectionTable(inspections, scoreByInspection, hazardsByInspection),
          pw.SizedBox(height: 20),
          _sectionTitle('Detected Hazards & Recommendations'),
          pw.SizedBox(height: 8),
          ..._hazardDetails(inspections, hazardsByInspection),
          pw.SizedBox(height: 20),
          _sectionTitle('Appliance Passport'),
          pw.SizedBox(height: 8),
          _applianceTable(appliances),
          pw.SizedBox(height: 20),
          _sectionTitle('Floor Plan Overview'),
          pw.SizedBox(height: 8),
          _roomList(rooms),
        ],
      ),
    );

    await Printing.sharePdf(
      bytes: await doc.save(),
      filename:
          'HomeGuardAI_SafetyReport_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf',
    );
  }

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
                '${h.type} (${h.severity.label}): ${h.description} - Recommendation: ${h.recommendation}',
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
