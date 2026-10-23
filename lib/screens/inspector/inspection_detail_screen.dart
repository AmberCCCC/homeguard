// View Safety Score & Hazard List (Use Case 4.3.3).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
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

  Future<void> _reanalyse(AppState appState) async {
    setState(() => _reanalysing = true);
    try {
      await appState.reanalyseInspection(inspectionId);
      if (!mounted) return;
      setState(() {
        _selectedHazardId = null;
        _marking = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Re-analysed with ${appState.liveAiProviderName}.')));
    } catch (e) {
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('The photo was not analysed'),
          content: Text('$e\n\nNothing was changed. Check the API key in '
              'Settings and your internet connection, or wait a minute if '
              'the free tier is busy.'),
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
          Row(
            children: [
              IconButton(
                onPressed: () => context.go('/inspector/history'),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(
                child: Text('${inspection.roomLabel} Inspection',
                    style:
                        const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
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
                      color: AppColors.offWhite,
                      child: const Icon(Icons.photo_rounded, size: 40),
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
                  if (photoBytes != null) ...[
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
                    anyUnlocated: hazards.any((h) => h.imageBox == null),
                    editable: _marking,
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
                        Text('${score.score}',
                            style: TextStyle(
                                fontSize: 36,
                                fontWeight: FontWeight.bold,
                                color: AppColors.forRiskLevel(score.riskLevel))),
                        const SizedBox(width: 12),
                        Column(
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
                      ],
                    ),
                  const Divider(height: 24),
                  const Text('Score breakdown',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                  const SizedBox(height: 6),
                  ...(score?.breakdown ?? []).map((b) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text('• $b',
                            style: const TextStyle(
                                fontSize: 12.5, color: AppColors.textMuted)),
                      )),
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
            title: 'Detected Hazards (${hazards.length})',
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
