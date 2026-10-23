// Safety alert inbox feeding the Safety Dashboard's "Active Alerts" stat
// and the Sound Guardian notification flow (Use Case 4.3.7).

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

IconData _iconForSource(String source) {
  switch (source) {
    case 'Sound Guardian':
      return Icons.graphic_eq_rounded;
    case 'Appliance Passport':
      return Icons.kitchen_rounded;
    case 'AI Safety Inspector':
      return Icons.camera_alt_rounded;
    default:
      return Icons.notifications_rounded;
  }
}

class AlertsScreen extends StatelessWidget {
  const AlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final alerts = appState.alerts;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Alerts',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            if (appState.unreadAlertCount > 0)
              TextButton.icon(
                onPressed: () => appState.markAllAlertsRead(),
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: const Text('Mark all read'),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Safety-related notifications from the AI Safety Inspector, Sound '
          'Guardian and Appliance Passport, shared across the Family Group.',
          style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: alerts.isEmpty
              ? const Center(
                  child: EmptyState(
                    icon: Icons.notifications_off_outlined,
                    title: 'No alerts',
                    message: 'You\'re all caught up — no safety alerts right now.',
                  ),
                )
              : ListView.separated(
                  itemCount: alerts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) => _AlertTile(alert: alerts[i]),
                ),
        ),
      ],
    );
  }
}

class _AlertTile extends StatelessWidget {
  final HgAlert alert;
  const _AlertTile({required this.alert});

  @override
  Widget build(BuildContext context) {
    final color = AppColors.forSeverityLabel(alert.severity.label);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.read<AppState>().markAlertRead(alert.alertId),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.black.withValues(alpha: 0.06)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(_iconForSource(alert.source), size: 17, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(alert.source,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold, fontSize: 12.5)),
                        ),
                        Text(
                          DateFormat('d MMM, HH:mm').format(alert.timestamp),
                          style: const TextStyle(
                              fontSize: 11, color: AppColors.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(alert.message, style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              if (!alert.read && !alert.alertId.startsWith('reminder-'))
                Container(
                  margin: const EdgeInsets.only(left: 8, top: 2),
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                      color: AppColors.critical, shape: BoxShape.circle),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
