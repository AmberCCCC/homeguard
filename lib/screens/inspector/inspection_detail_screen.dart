// View Safety Score & Hazard List (Use Case 4.3.3).

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/ai_vision_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/safety_score_gauge.dart';
import '../../widgets/hazard_photo_view.dart';

class InspectionDetailScreen extends StatefulWidget {
  final String inspectionId;
  const InspectionDetailScreen({super.key, required this.inspectionId});

  @override
  State<InspectionDetailScreen> createState() => _InspectionDetailScreenState();
}

class _InspectionDetailScreenState extends State<InspectionDetailScreen> {
  String? _selectedHazardId;
  bool _marking = false;
  bool _reanalysing = false;

  Future<void> _reanalyse(AppState appState, {bool mainModelOnly = false}) async {
    setState(() => _reanalysing = true);
    try {
      await appState.reanalyseInspection(inspectionId, mainModelOnly: mainModelOnly);
      if (!mounted) return;
      setState(() {
        _selectedHazardId = null;
        _marking = false;
      });
      final i = appState.inspections
          .where((x) => x.inspectionId == inspectionId)
          .firstOrNull;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Re-analysed by ${aiModelName(i?.analysedBy, i?.analysedModel)}.')));
    } catch (e) {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(mainModelOnly
              ? 'The main model is still busy'
              : 'The photo was not analysed'),
          content: Text(mainModelOnly
              ? 'Nothing was changed. Please try again in a few minutes.\n\n$e'
              : '$e\n\nNothing was changed. Check your internet connection, '
                  'or wait a minute if the AI service is busy.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _reanalysing = false);
    }
  }

  String get inspectionId => widget.inspectionId;

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final inspection =
        appState.inspections.where((i) => i.inspectionId == inspectionId).firstOrNull;

    if (inspection == null) {
      return const EmptyState(
        icon: Icons.error_outline_rounded,
        title: 'Inspection not found',
        message: 'An inspection must be completed first.',
      );
    }

    final hazards = appState.hazardsOf(inspectionId);
    final score = appState.scoreOf(inspectionId);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // (Back navigation is provided by the app shell.)
          Row(
            children: [
              Expanded(
                child: Text('${inspection.roomLabel} Inspection',
                    style:
                        const TextStyle(fontFamily: AppFonts.display, fontSize: 21, fontWeight: FontWeight.w600)),
              ),
              if (appState.canEditHousehold)
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded,
                    color: AppColors.critical),
                tooltip: 'Delete inspection',
                onPressed: () => _confirmDelete(context, inspectionId),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth >= 900;
            final photoBytes = inspection.imageBase64.isEmpty
                ? null
                : base64Decode(inspection.imageBase64);
            final imageCard = SectionCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (photoBytes == null)
                    Container(
                      height: 260,
                      color: AppColors.inset,
                      child: const Icon(Icons.photo_rounded, size: 40, color: AppColors.muted2),
                    )
                  else
                    HazardPhotoView(
                      bytes: photoBytes,
                      hazards: hazards,
                      selectedId: _selectedHazardId,
                      onSelect: (id) => setState(() => _selectedHazardId = id),
                      onBoxChanged: _marking
                          ? (id, box) => appState.updateHazardImageBox(id, box)
                          : null,
                    ),
                  if (photoBytes != null && appState.canEditHousehold) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (appState.hasLiveAiKey && !_marking)
                          OutlinedButton.icon(
                            onPressed: _reanalysing ? null : () => _reanalyse(appState),
                            icon: _reanalysing
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.auto_awesome_outlined, size: 16),
                            label: Text(_reanalysing
                                ? 'Analysing…'
                                : 'Re-analyse with ${appState.liveAiProviderName}'),
                          ),
                        if (hazards.isNotEmpty)
                          _marking
                          ? FilledButton.icon(
                              onPressed: () => setState(() => _marking = false),
                              icon: const Icon(Icons.check_rounded, size: 16),
                              label: const Text('Done marking'),
                            )
                          : OutlinedButton.icon(
                              onPressed: () => setState(() {
                                _marking = true;
                                _selectedHazardId ??= hazards
                                        .where((h) => h.imageBox == null)
                                        .firstOrNull
                                        ?.hazardId ??
                                    hazards.first.hazardId;
                              }),
                              icon: const Icon(Icons.edit_location_alt_outlined, size: 16),
                              label: const Text('Mark / adjust positions'),
                            ),
                      ],
                    ),
                  ],
                  HazardSourceNote(
                    analysedBy: inspection.analysedBy,
                    model: inspection.analysedModel,
                    anyUnlocated: hazards.any((h) => h.imageBox == null),
                    editable: _marking,
                    backup: appState.isBackupAnalysis(inspection),
                    mainModelName:
                        aiModelName(appState.liveAiProvider, appState.mainAiModel),
                    reanalysing: _reanalysing,
                    onReanalyse: appState.canEditHousehold
                        ? () => _reanalyse(appState, mainModelOnly: true)
                        : null,
                  ),
                ],
              ),
            );

            final infoCard = SectionCard(
              title: 'Safety Score',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (score != null)
                    Row(
                      children: [
                        SafetyScoreGauge(score: score.score, size: 96),
                        const SizedBox(width: 14),
                        // Flexible so the date wraps on narrow screens
                        // instead of overflowing.
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              RiskPill(riskLevel: score.riskLevel),
                              const SizedBox(height: 4),
                              Text(
                                DateFormat('EEEE, d MMM yyyy · HH:mm')
                                    .format(inspection.date),
                                style: const TextStyle(
                                    fontSize: 11.5, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  const Divider(height: 24),
                  Text('SCORE BREAKDOWN · FROM 100', style: AppFonts.label()),
                  const SizedBox(height: 10),
                  _ScoreWaterfall(breakdown: score?.breakdown ?? const [], finalScore: score?.score),
                ],
              ),
            );

            if (!wide) {
              return Column(
                children: [
                  imageCard,
                  const SizedBox(height: 16),
                  infoCard,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 5, child: imageCard),
                const SizedBox(width: 16),
                Expanded(flex: 5, child: infoCard),
              ],
            );
          }),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Detected Hazards (${hazards.length})'
                '${hazards.any((h) => h.isFixed) ? ' · ${hazards.where((h) => h.isFixed).length} fixed' : ''}',
            child: hazards.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No hazards were detected in this room.',
                        style: TextStyle(color: AppColors.textMuted)),
                  )
                : Column(
                    children: [
                      for (var i = 0; i < hazards.length; i++)
                        HazardListItem(
                          number: i + 1,
                          hazard: hazards[i],
                          selected: hazards[i].hazardId == _selectedHazardId,
                          onTap: () => setState(() => _selectedHazardId =
                              _selectedHazardId == hazards[i].hazardId && !_marking
                                  ? null
                                  : hazards[i].hazardId),
                          onSetFixed: appState.canEditHousehold
                              ? (f) => appState.setHazardFixed(hazards[i].hazardId, f)
                              : null,
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String inspectionId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete inspection?'),
        content: const Text(
            'This removes the inspection, its detected hazards and its safety '
            'score — including any hazard markers shown for it on the floor '
            'plan. This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.critical),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await context.read<AppState>().deleteInspection(inspectionId);
      if (context.mounted) context.go('/inspector/history');
    }
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}

/// The score as a waterfall: 100 at the top, one bar per deduction showing
/// where it took the score, ending at the final Safety Score.
class _ScoreWaterfall extends StatelessWidget {
  final List<String> breakdown;
  final int? finalScore;
  const _ScoreWaterfall({required this.breakdown, required this.finalScore});

  static final _re = RegExp(r'^-(\d+) pts\s*[—-]\s*(.*?)(?:\s*\((\w+) severity\))?$');

  @override
  Widget build(BuildContext context) {
    final steps = <({int pts, String label, String? sev, String raw})>[];
    for (final b in breakdown) {
      final m = _re.firstMatch(b.trim());
      steps.add(m == null
          ? (pts: 0, label: b, sev: null, raw: b)
          : (pts: int.parse(m.group(1)!), label: m.group(2)!, sev: m.group(3), raw: b));
    }
    var running = 100;
    Widget row(String label, int from, int to, Color color, String value, {bool total = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
            flex: 5,
            child: Text(label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    color: total ? AppColors.ink : AppColors.ink2,
                    fontWeight: total ? FontWeight.w700 : FontWeight.w500)),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 4,
            child: LayoutBuilder(builder: (context, c) {
              final lo = to.clamp(0, 100), hi = from.clamp(0, 100);
              return Container(
                height: 12,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(3),
                ),
                child: Stack(children: [
                  Positioned(
                    left: c.maxWidth * lo / 100,
                    width: math.max(2.0, c.maxWidth * (hi - lo) / 100),
                    top: 0,
                    bottom: 0,
                    child: Container(
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: total ? 0.9 : 0.75),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ]),
              );
            }),
          ),
          SizedBox(
            width: 46,
            child: Text(value,
                textAlign: TextAlign.right,
                style: AppFonts.label(size: 11, color: total ? AppColors.ink : color)),
          ),
        ]),
      );
    }

    final rows = <Widget>[row('Starting score', 100, 0, AppColors.textMuted, '100', total: true)];
    for (final st in steps) {
      final from = running;
      running = math.max(0, running - st.pts);
      rows.add(Tooltip(
        message: st.raw,
        child: row(st.label, from, running,
            st.sev == null ? AppColors.textMuted : AppColors.forSeverityLabel(st.sev!), '−${st.pts}'),
      ));
    }
    final end = finalScore ?? running;
    rows.add(const Divider(height: 14));
    rows.add(row('Safety Score', end, 0, AppColors.forScore(end), '$end', total: true));
    if (steps.isEmpty) {
      rows.insert(1, const Padding(
        padding: EdgeInsets.symmetric(vertical: 4),
        child: Text('No deductions — no hazards were found.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}
