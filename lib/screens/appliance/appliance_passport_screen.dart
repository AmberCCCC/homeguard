// Manage Appliance Passport / Set Maintenance Reminder
// (Use Cases 4.3.5 and 4.3.6).

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/responsive.dart';

class AppliancePassportScreen extends StatefulWidget {
  const AppliancePassportScreen({super.key});

  @override
  State<AppliancePassportScreen> createState() => _AppliancePassportScreenState();
}

class _AppliancePassportScreenState extends State<AppliancePassportScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final appliances = appState.appliances;
    final query = _query.trim().toLowerCase();
    final filtered = query.isEmpty
        ? appliances
        : appliances.where((a) {
            final haystack =
                '${a.brand} ${a.model} ${a.category} ${a.roomLabel}'.toLowerCase();
            return haystack.contains(query);
          }).toList();

    // A plain Column + Expanded here depends on this screen's ancestor
    // chain handing it bounded height; that's not guaranteed everywhere
    // AppShell hosts a screen (it broke in practice: GridView's sliver
    // viewport threw "incoming height constraints are unbounded", which
    // rendered as a silent blank area instead of the appliance grid).
    // Scrolling the whole page instead, with the grid shrink-wrapped to
    // its own content height, never depends on that assumption.
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Appliance Passport',
                        style: TextStyle(fontFamily: AppFonts.display, fontSize: 21, fontWeight: FontWeight.w600)),
                    Text(
                      'Register appliances, track estimated lifecycle status and '
                      'manage maintenance reminders.',
                      style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              if (appState.canEditHousehold)
              FilledButton.icon(
                onPressed: () => context.go('/appliances/add'),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Appliance'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (appliances.isNotEmpty)
            TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search by brand, model, category or room…',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() {
                          _searchCtrl.clear();
                          _query = '';
                        }),
                      ),
              ),
            ),
          const SizedBox(height: 14),
          if (appliances.isEmpty)
            const Center(
              child: EmptyState(
                icon: Icons.kitchen_outlined,
                title: 'No appliances registered',
                message:
                    'Photograph an appliance nameplate to register it and '
                    'start tracking its maintenance lifecycle.',
              ),
            )
          else if (filtered.isEmpty)
            const Center(
              child: EmptyState(
                icon: Icons.search_off_rounded,
                title: 'No matching appliances',
                message: 'Try a different brand, model, category or room.',
              ),
            )
          else
            // Cards size to their content (a fixed-height grid clipped
            // them on phones).
            ResponsiveCardRows(
              minItemWidth: 300,
              gap: 14,
              children: [for (final a in filtered) _ApplianceCard(appliance: a)],
            ),
        ],
      ),
    );
  }
}

class _ApplianceCard extends StatelessWidget {
  final Appliance appliance;
  const _ApplianceCard({required this.appliance});

  @override
  Widget build(BuildContext context) {
    final appState = context.read<AppState>();
    final reminder = appState.reminderOf(appliance.applianceId);
    final remaining = (appliance.lifecycleRemainingFraction * 100).round();

    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconTile(
                  icon: Icons.kitchen_rounded,
                  color: AppColors.forSeverityLabel(appliance.riskLevel),
                  size: 40),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${appliance.brand} ${appliance.model}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    Text('${appliance.category} · ${appliance.roomLabel}',
                        style: const TextStyle(
                            fontSize: 11.5, color: AppColors.textMuted)),
                  ],
                ),
              ),
              if (appState.canEditHousehold)
              IconButton(
                onPressed: () =>
                    context.go('/appliances/edit/${appliance.applianceId}'),
                icon: const Icon(Icons.edit_outlined, size: 18),
                tooltip: 'Edit appliance',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Text('Lifecycle status',
                    style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ),
              SeverityChip(severity: appliance.riskLevel),
            ],
          ),
          const SizedBox(height: 6),
          _LifecycleBar(
            value: appliance.lifecycleRemainingFraction,
            color: AppColors.forSeverityLabel(appliance.riskLevel),
          ),
          const SizedBox(height: 4),
          Text('$remaining% estimated remaining lifespan',
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          const SizedBox(height: 12),
          Row(
            children: [
              const Expanded(
                child: Text('Maintenance reminder',
                    style: TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ),
              Text(
                reminder == null
                    ? 'Not set'
                    : 'Due ${DateFormat('d MMM yyyy').format(reminder.dueDate)}',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          // Not a Spacer(): SectionCard wraps its child in a Column that
          // gives this child unbounded height (standard Flex behaviour
          // for non-flex children), so any Expanded/Spacer in here
          // throws "RenderFlex... incoming height constraints are
          // unbounded" the moment real content reaches this point.
          if (appState.canEditHousehold) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _showReminderSheet(context, appliance),
                  style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 10)),
                  child: const Text('Set Reminder', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _confirmRemove(context, appliance),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.critical,
                    side: const BorderSide(color: AppColors.critical),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  child: const Text('Remove', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
          ],
        ],
      ),
    );
  }

  void _showReminderSheet(BuildContext context, Appliance appliance) {
    final appState = context.read<AppState>();
    var selected = appState.reminderOf(appliance.applianceId)?.dueDate ??
        DateTime.now().add(const Duration(days: 180));
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Maintenance reminder — ${appliance.brand} ${appliance.model}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: selected,
                    firstDate: DateTime.now(),
                    lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
                  );
                  if (picked != null) setState(() => selected = picked);
                },
                icon: const Icon(Icons.event_rounded),
                label: Text(DateFormat('EEEE, d MMM yyyy').format(selected)),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () async {
                    await appState.setReminder(
                        applianceId: appliance.applianceId, dueDate: selected);
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Save Reminder'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmRemove(BuildContext context, Appliance appliance) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove appliance?'),
        content: Text(
            'This will remove ${appliance.brand} ${appliance.model} and its reminder.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.critical),
            onPressed: () {
              context.read<AppState>().removeAppliance(appliance.applianceId);
              Navigator.pop(context);
            },
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
}

/// Lifecycle remaining as 20 segments, lit in the risk colour.
class _LifecycleBar extends StatelessWidget {
  final double value;
  final Color color;
  const _LifecycleBar({required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    const n = 20;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) {
        final lit = (v * n).round();
        return Row(
          children: [
            for (var i = 0; i < n; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              Expanded(
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    color: i < lit ? color : Colors.white.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
