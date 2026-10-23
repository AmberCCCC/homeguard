// View Safety Dashboard (Use Case 4.3.13).

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/safety_score_gauge.dart';

class SafetyDashboardScreen extends StatelessWidget {
  const SafetyDashboardScreen({super.key});

  String _greeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 18) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final user = appState.currentUser!;
    final inspections = appState.inspections;
    final appliances = appState.appliances;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StatusBanner(greeting: _greeting(), name: user.name),
          if (appState.availableHouseholds.length > 1) ...[
            const SizedBox(height: 14),
            const _HouseholdSwitcher(),
          ],
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth >= 760 ? 4 : 2;
            final items = [
              StatCard(
                icon: Icons.fact_check_rounded,
                value: '${inspections.length}',
                label: 'Inspections',
              ),
              StatCard(
                icon: Icons.kitchen_rounded,
                value: '${appliances.length}',
                label: 'Appliances',
                accent: AppColors.gold,
              ),
              StatCard(
                icon: Icons.warning_amber_rounded,
                value: '${appState.unreadAlertCount}',
                label: 'Active Alerts',
                accent: AppColors.critical,
              ),
              StatCard(
                icon: Icons.groups_rounded,
                value: '${appState.familyMembers.length}',
                label: 'Family Members',
                accent: const Color(0xFF4F9E6B),
              ),
            ];
            return GridView.count(
              crossAxisCount: cols,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: 2.6,
              children: items,
            );
          }),
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth >= 900;
            final quickActions = SectionCard(
              title: 'Quick Actions',
              child: Column(
                children: [
                  _QuickActionTile(
                    icon: Icons.photo_camera_rounded,
                    title: 'Inspect a Room',
                    subtitle: 'Capture a photo and analyse hazards',
                    onTap: () => context.go('/inspector'),
                  ),
                  const SizedBox(height: 10),
                  _QuickActionTile(
                    icon: Icons.add_box_rounded,
                    title: 'Add Appliance',
                    subtitle: 'Register a household appliance',
                    onTap: () => context.go('/appliances/add'),
                  ),
                  const SizedBox(height: 10),
                  _QuickActionTile(
                    icon: Icons.map_rounded,
                    title: 'Floor Plan & Escape Route',
                    subtitle: 'Generate or edit your floor plan',
                    onTap: () => context.go('/floorplan'),
                  ),
                ],
              ),
            );
            final recentInspections = SectionCard(
              title: 'Recent Inspections',
              trailing: TextButton(
                onPressed: () => context.go('/inspector/history'),
                child: const Text('View all'),
              ),
              child: inspections.isEmpty
                  ? const EmptyState(
                      icon: Icons.fact_check_outlined,
                      title: 'No inspections yet',
                      message:
                          'Run your first AI Safety Inspection to see results here.',
                    )
                  : Column(
                      children: inspections.take(4).map((i) {
                        final score = appState.scoreOf(i.inspectionId);
                        return _InspectionRow(inspection: i, score: score);
                      }).toList(),
                    ),
            );
            final applianceStatus = SectionCard(
              title: 'Appliance Status',
              trailing: TextButton(
                onPressed: () => context.go('/appliances'),
                child: const Text('Manage'),
              ),
              child: appliances.isEmpty
                  ? const EmptyState(
                      icon: Icons.kitchen_outlined,
                      title: 'No appliances registered',
                      message:
                          'Add an appliance to start tracking its maintenance.',
                    )
                  : Column(
                      children: appliances
                          .take(4)
                          .map((a) => _ApplianceRow(appliance: a))
                          .toList(),
                    ),
            );

            if (!wide) {
              return Column(
                children: [
                  quickActions,
                  const SizedBox(height: 16),
                  recentInspections,
                  const SizedBox(height: 16),
                  applianceStatus,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: quickActions),
                const SizedBox(width: 16),
                Expanded(child: recentInspections),
                const SizedBox(width: 16),
                Expanded(child: applianceStatus),
              ],
            );
          }),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// Lets the homeowner switch which household's data every screen shows
/// (Use Case 4.3.15) -- their own, or one they've joined via an accepted
/// Family Group invite. Switching never changes their own household,
/// it only changes which one is currently loaded for viewing.
class _HouseholdSwitcher extends StatelessWidget {
  const _HouseholdSwitcher();

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final options = appState.availableHouseholds;
    final active = appState.householdId;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black.withValues(alpha: 0.06)),
      ),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz_rounded, size: 18, color: AppColors.navy),
          const SizedBox(width: 8),
          const Text('Viewing:',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: active,
                isDense: true,
                isExpanded: true,
                items: options
                    .map((o) => DropdownMenuItem(
                          value: o.householdId,
                          child: Text(
                            o.isOwn ? '${o.label} (you)' : o.label,
                            style: const TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) appState.switchHousehold(v);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  final String greeting;
  final String name;
  const _StatusBanner({required this.greeting, required this.name});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.navy, AppColors.navyLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: LayoutBuilder(builder: (context, c) {
        final narrow = c.maxWidth < 560;
        final text = Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('HOUSEHOLD SAFETY STATUS',
                  style: TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.8)),
              const SizedBox(height: 6),
              Text('$greeting, $name.',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text(
                'Keep your home proactive. Review the latest Safety Score, '
                'inspections, appliance status and safety alerts from one place.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: () => context.go('/inspector'),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New Inspection'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.go('/floorplan'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                    ),
                    icon: const Icon(Icons.map_outlined, size: 18),
                    label: const Text('View Floor Plan'),
                  ),
                ],
              ),
            ],
          ),
        );
        final gauge = SafetyScoreGauge(score: appState.householdSafetyScore);

        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              text,
              const SizedBox(height: 16),
              Center(child: gauge),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            text,
            const SizedBox(width: 20),
            gauge,
          ],
        );
      }),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _QuickActionTile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.offWhite,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.gold.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 18, color: AppColors.navy),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, fontSize: 13)),
                    Text(subtitle,
                        style: const TextStyle(
                            fontSize: 11.5, color: AppColors.textMuted)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: AppColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _InspectionRow extends StatelessWidget {
  final Inspection inspection;
  final SafetyScoreRecord? score;
  const _InspectionRow({required this.inspection, required this.score});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => context.go('/inspector/history/${inspection.inspectionId}'),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(inspection.roomLabel,
                      style:
                          const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  Text(DateFormat('d MMM yyyy').format(inspection.date),
                      style: const TextStyle(
                          fontSize: 11.5, color: AppColors.textMuted)),
                ],
              ),
            ),
            if (score != null)
              RiskPill(riskLevel: score!.riskLevel, score: score!.score),
          ],
        ),
      ),
    );
  }
}

class _ApplianceRow extends StatelessWidget {
  final Appliance appliance;
  const _ApplianceRow({required this.appliance});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${appliance.brand} ${appliance.model}',
                    style:
                        const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                Text('${appliance.category} · ${appliance.roomLabel}',
                    style:
                        const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
              ],
            ),
          ),
          SeverityChip(severity: appliance.riskLevel),
        ],
      ),
    );
  }
}
