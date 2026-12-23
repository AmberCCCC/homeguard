// View Inspection History (Use Case 4.3.4).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class InspectionHistoryScreen extends StatelessWidget {
  const InspectionHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final inspections = appState.inspections;

    final phone = MediaQuery.sizeOf(context).width < 600;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Eyebrow('Timeline'),
                  const SizedBox(height: 4),
                  Text('Inspection History',
                      overflow: TextOverflow.ellipsis,
                      style: AppFonts.displayStyle(phone ? 19 : 22)),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: () => context.go('/inspector'),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(phone ? 'New' : 'New Inspection'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: inspections.isEmpty
              ? const Center(
                  child: SingleChildScrollView(
                    child: EmptyState(
                      icon: Icons.inbox_rounded,
                      title: 'No previous inspection exists',
                      message: 'Perform a new inspection from the AI Safety Inspector '
                          "to build up your household's inspection history.",
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: inspections.length,
                  itemBuilder: (context, index) {
                    final i = inspections[index];
                    final score = appState.scoreOf(i.inspectionId);
                    final hazards = appState.hazardsOf(i.inspectionId);
                    final c = score == null
                        ? AppColors.textMuted
                        : AppColors.forRiskLevel(score.riskLevel);
                    final thumb = ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: i.imageBase64.isEmpty
                          ? Container(
                              width: 64,
                              height: 64,
                              color: AppColors.inset,
                              child: const Icon(Icons.photo_rounded, color: AppColors.textMuted),
                            )
                          : Image.memory(
                              base64Decode(i.imageBase64),
                              width: 64,
                              height: 64,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              errorBuilder: (context, error, stack) => Container(
                                width: 64,
                                height: 64,
                                color: AppColors.inset,
                                child: const Icon(Icons.broken_image_rounded,
                                    color: AppColors.textMuted),
                              ),
                            ),
                    );
                    final card = InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => context.go('/inspector/history/${i.inspectionId}'),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: cardDecoration(radius: 14),
                        child: Row(
                          children: [
                            thumb,
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(i.roomLabel,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700, fontSize: 14)),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${DateFormat('d MMM yyyy, HH:mm').format(i.date)} · ${hazards.length} hazard(s)${hazards.any((h) => h.isFixed) ? ' · ${hazards.where((h) => h.isFixed).length} fixed' : ''}',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                                  ),
                                  if (phone && score != null) ...[
                                    const SizedBox(height: 6),
                                    RiskPill(riskLevel: score.riskLevel, score: score.score),
                                  ],
                                ],
                              ),
                            ),
                            if (!phone && score != null)
                              RiskPill(riskLevel: score.riskLevel, score: score.score),
                            const SizedBox(width: 2),
                            if (appState.canEditHousehold)
                            IconButton(
                              icon: const Icon(Icons.delete_outline_rounded,
                                  size: 19, color: AppColors.textMuted),
                              tooltip: 'Delete inspection',
                              onPressed: () => _confirmDelete(context, i.inspectionId),
                            ),
                          ],
                        ),
                      ),
                    );
                    // timeline rail: a dot in the risk colour, joined by a line
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: phone ? 16 : 28,
                            child: Column(children: [
                              Expanded(
                                child: Container(
                                    width: 1.5,
                                    color: index == 0 ? Colors.transparent : AppColors.line2),
                              ),
                              Container(
                                width: 11,
                                height: 11,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: AppColors.background,
                                  border: Border.all(color: c, width: 2.5),
                                ),
                              ),
                              Expanded(
                                child: Container(
                                    width: 1.5,
                                    color: index == inspections.length - 1
                                        ? Colors.transparent
                                        : AppColors.line2),
                              ),
                            ]),
                          ),
                          SizedBox(width: phone ? 6 : 10),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: card,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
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
    }
  }
}
