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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Inspection History',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            FilledButton.icon(
              onPressed: () => context.go('/inspector'),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('New Inspection'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: inspections.isEmpty
              ? const Center(
                  child: EmptyState(
                    icon: Icons.inbox_rounded,
                    title: 'No previous inspection exists',
                    message:
                        'Perform a new inspection from the AI Safety Inspector '
                        'to build up your household\'s inspection history.',
                  ),
                )
              : ListView.separated(
                  itemCount: inspections.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final i = inspections[index];
                    final score = appState.scoreOf(i.inspectionId);
                    final hazards = appState.hazardsOf(i.inspectionId);
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () =>
                          context.go('/inspector/history/${i.inspectionId}'),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                              color: Colors.black.withValues(alpha: 0.06)),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: i.imageBase64.isEmpty
                                  ? Container(
                                      width: 64,
                                      height: 64,
                                      color: AppColors.offWhite,
                                      child: const Icon(Icons.photo_rounded,
                                          color: AppColors.textMuted),
                                    )
                                  : Image.memory(
                                      base64Decode(i.imageBase64),
                                      width: 64,
                                      height: 64,
                                      fit: BoxFit.cover,
                                      errorBuilder: (context, error, stack) => Container(
                                        width: 64,
                                        height: 64,
                                        color: AppColors.offWhite,
                                        child: const Icon(Icons.broken_image_rounded,
                                            color: AppColors.textMuted),
                                      ),
                                    ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(i.roomLabel,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14)),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${DateFormat('d MMM yyyy, HH:mm').format(i.date)} · ${hazards.length} hazard(s)',
                                    style: const TextStyle(
                                        fontSize: 12, color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                            if (score != null)
                              RiskPill(riskLevel: score.riskLevel, score: score.score),
                            const SizedBox(width: 2),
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
