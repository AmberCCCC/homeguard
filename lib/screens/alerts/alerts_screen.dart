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

class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});

  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

bool _isUrgent(HgAlert a) =>
    a.severity == HazardSeverity.critical || a.severity == HazardSeverity.high;

class _AlertsScreenState extends State<AlertsScreen> {
  /// all | unread | urgent
  String _filter = 'all';

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final all = appState.alerts;
    final alerts = switch (_filter) {
      'unread' => all.where((a) => !a.read).toList(),
      'urgent' => all.where(_isUrgent).toList(),
      _ => all,
    };

    Widget chip(String key, String label, int count) => ChoiceChip(
          label: Text('$label · $count'),
          selected: _filter == key,
          showCheckmark: false,
          onSelected: (_) => setState(() => _filter = key),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Eyebrow('Notification centre'),
                  const SizedBox(height: 4),
                  Text('Alerts', style: AppFonts.displayStyle(22)),
                ],
              ),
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
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          chip('all', 'All', all.length),
          chip('unread', 'Unread', all.where((a) => !a.read).length),
          chip('urgent', 'High & critical', all.where(_isUrgent).length),
        ]),
        const SizedBox(height: 14),
        Expanded(
          child: alerts.isEmpty
              ? const Center(
                  child: SingleChildScrollView(
                    child: EmptyState(
                      icon: Icons.notifications_off_outlined,
                      title: 'No alerts',
                      message: "You're all caught up — no safety alerts right now.",
                    ),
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
    final unread = !alert.read;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => context.read<AppState>().markAlertRead(alert.alertId),
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: unread
                  ? const [AppColors.raised, Color(0xFF1F2229)]
                  : const [AppColors.cardHi, AppColors.card],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: unread ? color.withValues(alpha: 0.35) : AppColors.line),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: unread ? 1 : 0.4),
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(14)),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                            border: Border.all(color: color.withValues(alpha: 0.3)),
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
                                    child: Text(alert.source.toUpperCase(),
                                        overflow: TextOverflow.ellipsis,
                                        style: AppFonts.label(size: 10, color: color)),
                                  ),
                                  Text(
                                    DateFormat('d MMM, HH:mm').format(alert.timestamp),
                                    style: AppFonts.label(size: 9.5),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              Text(alert.message,
                                  style: TextStyle(
                                      fontSize: 13,
                                      height: 1.45,
                                      color: unread ? AppColors.ink : AppColors.ink2,
                                      fontWeight: unread ? FontWeight.w600 : FontWeight.w500)),
                            ],
                          ),
                        ),
                        if (alert.alertId.startsWith('reminder-'))
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: OutlinedButton(
                              onPressed: () {
                                context.read<AppState>().markReminderServiced(
                                    reminderId: alert.alertId
                                        .substring('reminder-'.length));
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'Marked as serviced. The next reminder is scheduled.')),
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                foregroundColor: color,
                                side: BorderSide(color: color.withValues(alpha: 0.5)),
                                padding: const EdgeInsets.symmetric(horizontal: 12),
                                minimumSize: const Size(0, 34),
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text('Done', style: TextStyle(fontSize: 12)),
                            ),
                          )
                        else if (unread)
                          Container(
                            margin: const EdgeInsets.only(left: 8, top: 4),
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                                color: AppColors.critical, shape: BoxShape.circle),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
