// View Safety Dashboard (Use Case 4.3.13).
//
// Layout: a hero (greeting, household switcher, primary actions), the
// household's 3D digital twin (hover a room for its score, tap it to open
// the room drawer) and the Safety Score ring with its per-room
// composition; then the AI briefing, headline stats, the Safety Score
// timeline, quick actions, recent inspections and appliance status.
// Dashboard cards carry a faint wash of the module colour they lead to.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/floor_plan_service.dart' show kPxPerMeter;
import '../../services/insights_service.dart';
import '../../services/sfx/sfx.dart';
import '../../services/ui_prefs.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/responsive.dart';
import '../../widgets/safety_score_gauge.dart';
import '../../widgets/twin/twin_host.dart';
import '../../widgets/twin/twin_scene.dart';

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
    final phone = screenSizeOf(context) == ScreenSize.phone;
    const gap = SizedBox(height: 18);

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!appState.emailVerified) ...[
            _VerifyEmailBanner(email: user.email),
            const SizedBox(height: 14),
          ],
          // One banner for all waiting invitations; it stays until each
          // is accepted or declined.
          if (appState.invitesForMe.isNotEmpty) ...[
            _InvitationBanner(invites: [
              for (final i in [...appState.invitesForMe]
                ..sort((a, b) => a.member.joinedAt.compareTo(b.member.joinedAt)))
                (name: i.fromName, email: i.fromEmail),
            ]),
            const SizedBox(height: 14),
          ],
          LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth >= 1100;
            final hero = _Hero(greeting: _greeting(), name: user.name, inColumn: wide);
            final twin = const _TwinWindow();
            final ring = const _ScorePanel();
            if (wide) {
              return SizedBox(
                height: 400,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 340, child: hero),
                    const SizedBox(width: 16),
                    Expanded(child: twin),
                    const SizedBox(width: 16),
                    SizedBox(width: 320, child: ring),
                  ],
                ),
              );
            }
            if (c.maxWidth >= 700) {
              return Column(children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: hero),
                      const SizedBox(width: 16),
                      SizedBox(width: 300, child: ring),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(height: 340, child: twin),
              ]);
            }
            return Column(children: [
              hero,
              const SizedBox(height: 14),
              SizedBox(height: phone ? 280 : 320, child: twin),
              const SizedBox(height: 14),
              ring,
            ]);
          }),
          gap,
          const _BriefingCard(),
          gap,
          ResponsiveCardRows(
            minItemWidth: 150,
            children: [
              StatCard(
                icon: Icons.fact_check_rounded,
                value: '${inspections.length}',
                label: 'Inspections',
                accent: ModuleColors.inspector,
                onTap: () => context.go('/inspector/history'),
              ),
              StatCard(
                icon: Icons.kitchen_rounded,
                value: '${appliances.length}',
                label: 'Appliances',
                accent: ModuleColors.appliances,
                onTap: () => context.go('/appliances'),
              ),
              StatCard(
                icon: Icons.warning_amber_rounded,
                value: '${appState.unreadAlertCount}',
                label: 'Active Alerts',
                accent: ModuleColors.alerts,
                onTap: () => context.go('/alerts'),
              ),
              StatCard(
                icon: Icons.groups_rounded,
                value: '${appState.familyMembers.length}',
                label: 'Family Members',
                accent: ModuleColors.family,
                onTap: () => context.go('/family'),
              ),
            ],
          ),
          gap,
          LayoutBuilder(builder: (context, c) {
            final trend = SectionCard(
              title: 'Safety Score Timeline',
              tint: ModuleColors.inspector,
              trailing: Text(
                  'HOUSEHOLD · ${InsightsService.scoreHistory(appState).length} INSPECTIONS',
                  style: AppFonts.label(size: 9)),
              child: const _TrendChart(),
            );
            final quick = SectionCard(
              title: 'Quick Actions',
              child: Column(
                children: [
                  _QuickActionTile(
                    icon: Icons.photo_camera_rounded,
                    title: 'Inspect a Room',
                    subtitle: 'Capture a photo and analyse hazards',
                    color: ModuleColors.inspector,
                    onTap: () => context.go('/inspector'),
                  ),
                  const SizedBox(height: 10),
                  _QuickActionTile(
                    icon: Icons.add_box_rounded,
                    title: 'Add Appliance',
                    subtitle: 'Register a household appliance',
                    color: ModuleColors.appliances,
                    onTap: () => context.go('/appliances/add'),
                  ),
                  const SizedBox(height: 10),
                  _QuickActionTile(
                    icon: Icons.map_rounded,
                    title: 'Floor Plan & Escape Route',
                    subtitle: 'Generate or edit your floor plan',
                    color: ModuleColors.floorplan,
                    onTap: () => context.go('/floorplan'),
                  ),
                ],
              ),
            );
            if (c.maxWidth < 900) {
              return Column(children: [trend, const SizedBox(height: 16), quick]);
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 2, child: trend),
                  const SizedBox(width: 16),
                  Expanded(child: quick),
                ],
              ),
            );
          }),
          gap,
          LayoutBuilder(builder: (context, c) {
            final recentInspections = SectionCard(
              title: 'Recent Inspections',
              tint: ModuleColors.inspector,
              trailing: TextButton(
                onPressed: () => context.go('/inspector/history'),
                child: const Text('View all'),
              ),
              child: inspections.isEmpty
                  ? const EmptyState(
                      icon: Icons.fact_check_outlined,
                      title: 'No inspections yet',
                      message: 'Run your first AI Safety Inspection to see results here.',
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
              tint: ModuleColors.appliances,
              trailing: TextButton(
                onPressed: () => context.go('/appliances'),
                child: const Text('Manage'),
              ),
              child: appliances.isEmpty
                  ? const EmptyState(
                      icon: Icons.kitchen_outlined,
                      title: 'No appliances registered',
                      message: 'Add an appliance to start tracking its maintenance.',
                    )
                  : Column(
                      children: appliances.take(4).map((a) => _ApplianceRow(appliance: a)).toList(),
                    ),
            );
            if (c.maxWidth < 900) {
              return Column(children: [
                recentInspections,
                const SizedBox(height: 16),
                applianceStatus,
              ]);
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: recentInspections),
                  const SizedBox(width: 16),
                  Expanded(child: applianceStatus),
                ],
              ),
            );
          }),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ hero

class _Hero extends StatelessWidget {
  final String greeting;
  final String name;
  /// In the desktop hero column: fixed height, so the content may scroll
  /// and the buttons stack full-width.
  final bool inColumn;
  const _Hero({required this.greeting, required this.name, this.inColumn = false});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final phone = screenSizeOf(context) == ScreenSize.phone;
    final newInspection = FilledButton.icon(
      onPressed: () => context.go('/inspector'),
      icon: const Icon(Icons.add_rounded, size: 18),
      label: const Text('New Inspection'),
    );
    final viewPlan = OutlinedButton.icon(
      onPressed: () => context.go('/floorplan'),
      icon: const Icon(Icons.map_outlined, size: 18),
      label: const Text('View Floor Plan'),
    );
    final content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Eyebrow('Household safety status'),
          if (appState.availableHouseholds.length > 1) ...[
            const SizedBox(height: 12),
            const _HouseholdSwitcher(),
          ],
          const SizedBox(height: 14),
          Text('$greeting,', style: AppFonts.displayStyle(phone ? 24 : 30)),
          Text('$name.',
              style: AppFonts.displayStyle(phone ? 24 : 30, color: AppColors.gold)),
          const SizedBox(height: 10),
          const Text(
            'Keep your home proactive. Review the latest Safety Score, '
            'inspections, appliance status and safety alerts from one place.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 18),
          if (inColumn) ...[
            SizedBox(width: double.infinity, child: newInspection),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: viewPlan),
          ] else
            Wrap(spacing: 10, runSpacing: 10, children: [newInspection, viewPlan]),
        ],
    );
    return Container(
      padding: EdgeInsets.all(phone ? 18 : 24),
      decoration: cardDecoration(tint: AppColors.gold),
      child: inColumn ? SingleChildScrollView(child: content) : content,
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
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.inset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line2),
      ),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz_rounded, size: 18, color: AppColors.gold),
          const SizedBox(width: 8),
          const Text('Viewing:', style: TextStyle(fontSize: 12.5, color: AppColors.textMuted)),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: active,
                isDense: true,
                isExpanded: true,
                dropdownColor: AppColors.cardHi,
                items: options
                    .map((o) => DropdownMenuItem(
                          value: o.householdId,
                          child: Text(
                            o.isOwn ? '${o.label} (you)' : o.label,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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

// ------------------------------------------------------------ 3D twin

class _TwinWindow extends StatelessWidget {
  const _TwinWindow();

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return ListenableBuilder(
      listenable: UiPrefs.instance,
      builder: (context, _) => _build(context, appState, twinSceneJson(appState)),
    );
  }

  Widget _build(BuildContext context, AppState appState, String? scene) {
    final rooms = appState.currentRooms;
    final area = rooms.fold<double>(0, (s, r) => s + r.width * r.height) / (kPxPerMeter * kPxPerMeter);
    final level = appState.householdRiskLevel;
    final score = appState.householdSafetyScore;
    final levelColor = AppColors.forRiskLevel(level);
    return Container(
      decoration: BoxDecoration(
        gradient: const RadialGradient(
          center: Alignment(0, -0.2),
          radius: 1.0,
          colors: [Color(0xFF1E222A), Color(0xFF101216)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line2),
      ),
      clipBehavior: Clip.antiAlias,
      child: scene == null
          ? Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                width: 300,
                child: EmptyState(
                  icon: Icons.view_in_ar_rounded,
                  title: 'Awaiting scan',
                  message: 'Generate a floor plan to build your digital twin.',
                  action: OutlinedButton(
                    onPressed: () => context.go('/floorplan'),
                    child: const Text('Open Floor Plan'),
                  ),
                ),
              ),
              ),
            )
          : Stack(
              children: [
                Positioned.fill(
                  child: TwinHost(
                    sceneJson: scene,
                    onRoomTap: (id) {
                      Sfx.hit();
                      _showRoomDrawer(context, id);
                    },
                  ),
                ),
                Positioned(
                  left: 14,
                  top: 12,
                  child: IgnorePointer(
                    child: _Tag(
                      color: AppColors.cyan,
                      title: 'DIGITAL TWIN · LIVE',
                      sub: '${rooms.length} ROOMS${area > 0 ? ' · ${area.toStringAsFixed(1)} M²' : ''}',
                    ),
                  ),
                ),
                Positioned(
                  right: 14,
                  top: 12,
                  child: IgnorePointer(
                    child: _Tag(
                      color: levelColor,
                      title: 'SHIELD INTEGRITY',
                      sub: '$score% · ${level.toUpperCase()}',
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _Tag extends StatelessWidget {
  final Color color;
  final String title;
  final String sub;
  const _Tag({required this.color, required this.title, required this.sub});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.sidebar.withValues(alpha: 0.75),
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: color, width: 2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: AppFonts.label(size: 9, color: color)),
            const SizedBox(height: 2),
            Text(sub, style: AppFonts.label(size: 9)),
          ],
        ),
      );
}

/// Room drawer opened from the twin: score, open hazards and actions.
void _showRoomDrawer(BuildContext context, String roomId) {
  final appState = context.read<AppState>();
  final room = appState.currentRooms.where((r) => r.roomId == roomId).firstOrNull;
  if (room == null) return;
  final latest = appState.latestInspectionForRoom(roomId);
  final score = latest == null ? null : appState.scoreOf(latest.inspectionId);
  final hazards = appState.hazardsForRoom(roomId);
  final color = score == null ? AppColors.cyan : AppColors.forRiskLevel(score.riskLevel);
  final router = GoRouter.of(context);

  Widget body(BuildContext ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('// ROOM', style: AppFonts.label(color: color)),
                    const SizedBox(height: 4),
                    Text(room.roomType, style: AppFonts.displayStyle(24)),
                  ],
                ),
              ),
              if (score != null)
                SafetyScoreGauge(score: score.score, size: 84)
              else
                const DotChip(text: 'Not inspected', color: AppColors.cyan),
            ]),
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Text(
              hazards.isEmpty ? 'NO OPEN HAZARDS' : '${hazards.length} OPEN HAZARD${hazards.length > 1 ? 'S' : ''}',
              style: AppFonts.label(),
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final h in hazards)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(children: [
                        Container(
                          width: 3,
                          height: 34,
                          color: AppColors.forSeverityLabel(h.severity.label),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(h.type,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        ),
                        const SizedBox(width: 8),
                        SeverityChip(severity: h.severity.label),
                      ]),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  router.go('/inspector');
                },
                icon: const Icon(Icons.photo_camera_rounded, size: 18),
                label: const Text('Inspect this room'),
              ),
              if (latest != null)
                OutlinedButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    router.go('/inspector/history/${latest.inspectionId}');
                  },
                  child: const Text('View inspection'),
                ),
              OutlinedButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  router.go('/floorplan');
                },
                child: const Text('Open floor plan'),
              ),
            ]),
          ],
        ),
      );

  if (screenSizeOf(context) == ScreenSize.phone) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(child: body(ctx)),
    );
  } else {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        alignment: Alignment.centerRight,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(width: 420, child: body(ctx)),
      ),
    );
  }
}

// ------------------------------------------------------------ score ring

class _ScorePanel extends StatelessWidget {
  const _ScorePanel();

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final comp = InsightsService.latestScoresByRoom(appState);
    final level = appState.householdRiskLevel;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: cardDecoration(tint: AppColors.forRiskLevel(level)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SafetyScoreGauge(score: appState.householdSafetyScore, size: 150),
          const SizedBox(height: 8),
          DotChip(text: level, color: AppColors.forRiskLevel(level)),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('SCORE COMPOSITION · LATEST PER ROOM', style: AppFonts.label(size: 9)),
          ),
          const SizedBox(height: 8),
          if (comp.isEmpty)
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('No inspections yet — score starts at 100.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted)),
            )
          else
            Flexible(
              fit: FlexFit.loose,
              child: SingleChildScrollView(
                child: Column(children: [
                  for (final r in comp)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(children: [
                        SizedBox(
                          width: 90,
                          child: Text(r.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
                        ),
                        Expanded(child: _Bar(value: r.score / 100, color: AppColors.forScore(r.score))),
                        SizedBox(
                          width: 32,
                          child: Text('${r.score}',
                              textAlign: TextAlign.right,
                              style: AppFonts.label(size: 11, color: AppColors.ink)),
                        ),
                      ]),
                    ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  final double value;
  final Color color;
  const _Bar({required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        height: 6,
        margin: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(3),
        ),
        alignment: Alignment.centerLeft,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: value.clamp(0, 1)),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          builder: (context, v, _) => FractionallySizedBox(
            widthFactor: v,
            child: Container(
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        ),
      );
}

// ------------------------------------------------------------ AI briefing

class _BriefingCard extends StatefulWidget {
  const _BriefingCard();

  @override
  State<_BriefingCard> createState() => _BriefingCardState();
}

class _BriefingCardState extends State<_BriefingCard> with SingleTickerProviderStateMixin {
  /// The briefing types itself out once per app session.
  static bool _typed = false;
  AnimationController? _type;
  final _taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    if (!_typed && UiPrefs.instance.fx != FxLevel.minimal) {
      _typed = true;
      _type = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600))
        ..addListener(() {
          Sfx.type();
          setState(() {});
        })
        ..forward();
    }
  }

  @override
  void dispose() {
    _type?.dispose();
    for (final t in _taps) {
      t.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final b = InsightsService.briefing(appState);
    final total = b.segments.fold<int>(0, (s, x) => s + x.text.length);
    final shown = _type == null || _type!.isCompleted ? total : (total * _type!.value).round();
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
    final spans = <InlineSpan>[];
    var n = 0;
    for (final s in b.segments) {
      if (n >= shown) break;
      final text = s.text.substring(0, math.min(s.text.length, shown - n));
      n += s.text.length;
      if (s.route == null) {
        spans.add(TextSpan(text: text));
      } else {
        final tap = TapGestureRecognizer()..onTap = () => context.go(s.route!);
        _taps.add(tap);
        spans.add(TextSpan(
          text: text,
          recognizer: tap,
          mouseCursor: SystemMouseCursors.click,
          style: TextStyle(
            color: s.color,
            fontWeight: FontWeight.w700,
            backgroundColor: s.color?.withValues(alpha: 0.12),
            decoration: TextDecoration.underline,
            decorationColor: s.color?.withValues(alpha: 0.5),
          ),
        ));
      }
    }
    if (shown < total) {
      spans.add(const TextSpan(text: '▍', style: TextStyle(color: AppColors.cyan)));
    }
    final gain = b.projected - b.current;
    final phone = screenSizeOf(context) == ScreenSize.phone;

    final core = Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(colors: [AppColors.cyanLight, AppColors.cyan.withValues(alpha: 0.2)]),
        boxShadow: [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.4), blurRadius: 22, spreadRadius: -4)],
      ),
      child: const Icon(Icons.auto_awesome_rounded, size: 20, color: AppColors.sidebar),
    );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('// HOME SAFETY INSPECTION SYSTEM · BRIEFING · ${DateFormat('d MMM').format(DateTime.now()).toUpperCase()}',
            style: AppFonts.label(color: AppColors.cyan, size: 10)),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(children: spans),
          style: const TextStyle(fontSize: 14.5, height: 1.65, color: AppColors.ink2),
        ),
      ],
    );
    final proj = Container(
      width: phone ? double.infinity : 150,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: phone ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('IF FIXED', style: AppFonts.label(size: 9.5)),
          const SizedBox(height: 4),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: b.projected.toDouble()),
            duration: const Duration(milliseconds: 1200),
            builder: (context, v, _) => Text('${v.round()}',
                style: AppFonts.displayStyle(36, color: AppColors.forScore(b.projected))),
          ),
          Text(gain > 0 ? 'from ${b.current} · +$gain' : 'on track',
              style: AppFonts.label(size: 9.5, color: gain > 0 ? AppColors.low : AppColors.textMuted)),
        ],
      ),
    );
    return Container(
      padding: EdgeInsets.all(phone ? 16 : 20),
      decoration: cardDecoration(tint: AppColors.cyan),
      child: phone
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [core, const SizedBox(width: 12), Expanded(child: Text('AI briefing', style: AppFonts.displayStyle(17)))]),
              const SizedBox(height: 12),
              text,
              const SizedBox(height: 12),
              proj,
            ])
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              core,
              const SizedBox(width: 16),
              Expanded(child: text),
              const SizedBox(width: 16),
              proj,
            ]),
    );
  }
}

// ------------------------------------------------------------ trend chart

class _TrendChart extends StatefulWidget {
  const _TrendChart();

  @override
  State<_TrendChart> createState() => _TrendChartState();
}

class _TrendChartState extends State<_TrendChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final h = InsightsService.scoreHistory(context.watch<AppState>());
    if (h.length < 2) {
      return const EmptyState(
        icon: Icons.show_chart_rounded,
        title: 'Not enough history yet',
        message: 'Your Safety Score trend appears after two inspections.',
      );
    }
    return SizedBox(
      height: 230,
      child: LayoutBuilder(builder: (context, c) {
        final geo = _TrendGeometry(Size(c.maxWidth, 230), h.length);
        int? nearest(Offset p) {
          var best = -1;
          var bestD = 28.0;
          for (var i = 0; i < h.length; i++) {
            final d = (geo.point(i, h[i].score) - p).distance;
            if (d < bestD) {
              bestD = d;
              best = i;
            }
          }
          return best < 0 ? null : best;
        }

        return MouseRegion(
          cursor: _hover != null ? SystemMouseCursors.click : MouseCursor.defer,
          onHover: (e) {
            final n = nearest(e.localPosition);
            if (n != _hover) setState(() => _hover = n);
          },
          onExit: (_) => setState(() => _hover = null),
          child: GestureDetector(
            onTapUp: (d) {
              final n = nearest(d.localPosition);
              if (n != null) context.go('/inspector/history/${h[n].inspectionId}');
            },
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 1400),
              curve: Curves.easeInOutCubic,
              builder: (context, t, _) => CustomPaint(
                size: Size(c.maxWidth, 230),
                painter: _TrendPainter(h, geo, t, _hover),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _TrendGeometry {
  final Size size;
  final int n;
  _TrendGeometry(this.size, this.n);
  double get x0 => 30;
  double get x1 => size.width - 78;
  double y(num v) => 188 - (math.max(30, v) - 30) / 70 * 160;
  double get step => (x1 - x0) / n;
  Offset point(int i, int score) => Offset(x0 + i * step, y(score));
}

class _TrendPainter extends CustomPainter {
  final List<ScorePoint> h;
  final _TrendGeometry g;
  final double t;
  final int? hover;
  _TrendPainter(this.h, this.g, this.t, this.hover);

  void _text(Canvas canvas, String s, Offset at, TextStyle style, {bool center = true}) {
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)..layout();
    tp.paint(canvas, at - Offset(center ? tp.width / 2 : 0, tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    // risk bands
    final dash = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..strokeWidth = 1;
    for (final (v, l) in [(90, 'EXCELLENT'), (75, 'GOOD'), (60, 'MODERATE'), (40, 'HIGH RISK')]) {
      final y = g.y(v);
      for (var x = g.x0; x < g.x1; x += 10) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, g.x1), y), dash);
      }
      _text(canvas, l, Offset(g.x1 + 8, y),
          AppFonts.label(size: 8.5, color: AppColors.forScore(v).withValues(alpha: 0.75)),
          center: false);
    }
    final pts = [
      for (var i = 0; i < h.length; i++) g.point(i, h[i].score),
      Offset(g.x1, g.y(h.last.score)),
    ];
    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      line.lineTo(p.dx, p.dy);
    }
    // reveal left to right
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, g.x0 + (g.x1 - g.x0 + 10) * t, size.height));
    final area = Path.from(line)
      ..lineTo(g.x1, 188)
      ..lineTo(g.x0, 188)
      ..close();
    canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [const Color(0xFFC9D3E6).withValues(alpha: 0.16), Colors.transparent],
          ).createShader(Rect.fromLTWH(0, 20, size.width, 170)));
    canvas.drawPath(
        line,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFFC9D3E6));
    canvas.restore();

    // now marker
    final nowP = Paint()
      ..color = AppColors.gold
      ..strokeWidth = 1;
    for (var y = 22.0; y < 188; y += 7) {
      canvas.drawLine(Offset(g.x1, y), Offset(g.x1, y + 3), nowP);
    }
    _text(canvas, 'NOW · ${h.last.score}', Offset(g.x1, 12), AppFonts.label(size: 9, color: AppColors.gold));

    // Score labels: with many inspections the points sit close together and
    // the labels ran into each other. Place them from the newest backwards
    // and skip any that would overlap the one to its right; a skipped point
    // still shows its score in the tooltip when tapped.
    String labelOf(int i) {
      final p = h[i];
      final up = p.delta == null || p.delta! >= 0;
      return '${p.score}${p.delta == null ? '' : ' ${up ? '▲' : '▼'}${p.delta!.abs()}'}';
    }
    final showLabel = List<bool>.filled(h.length, false);
    double? leftEdge;
    for (var i = h.length - 1; i >= 0; i--) {
      final tp = TextPainter(
          text: TextSpan(text: labelOf(i), style: AppFonts.displayStyle(11.5, weight: FontWeight.w700)),
          textDirection: TextDirection.ltr)
        ..layout();
      final left = pts[i].dx - tp.width / 2, right = pts[i].dx + tp.width / 2;
      if (leftEdge == null || right + 6 <= leftEdge) {
        showLabel[i] = true;
        leftEdge = left;
      }
    }

    for (var i = 0; i < h.length; i++) {
      if (g.x0 + (g.x1 - g.x0) * t < pts[i].dx - 4) break;
      final p = h[i], c = AppColors.forScore(p.score), at = pts[i];
      final hl = hover == i;
      canvas.drawCircle(at, hl ? 7 : 5, Paint()..color = AppColors.card);
      canvas.drawCircle(
          at,
          hl ? 7 : 5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..color = c);
      if (showLabel[i] || hl) {
        _text(canvas, labelOf(i), at - const Offset(0, 16),
            AppFonts.displayStyle(11.5, color: c, weight: FontWeight.w700));
      }
      if (g.step > 34 || i == h.length - 1 || i == 0) {
        _text(canvas, p.room.split(' ').first.toUpperCase(), Offset(at.dx, 204),
            AppFonts.label(size: 8.5));
        _text(canvas, DateFormat('d MMM').format(p.date).toUpperCase(), Offset(at.dx, 218),
            AppFonts.label(size: 8, color: AppColors.muted2));
      }
      if (hl) {
        final tip = '${p.room} · room ${p.roomScore} · household ${p.score}';
        final tp = TextPainter(
            text: TextSpan(text: tip, style: const TextStyle(fontSize: 11.5, color: AppColors.ink)),
            textDirection: TextDirection.ltr)
          ..layout();
        final w = tp.width + 18;
        final left = (at.dx - w / 2).clamp(0.0, math.max(0.0, size.width - w)).toDouble();
        final top = at.dy > 70 ? at.dy - 62 : at.dy + 14;
        final r = RRect.fromRectAndRadius(Rect.fromLTWH(left, top, w, 26), const Radius.circular(8));
        canvas.drawRRect(r, Paint()..color = AppColors.raised);
        canvas.drawRRect(
            r,
            Paint()
              ..style = PaintingStyle.stroke
              ..color = c);
        tp.paint(canvas, Offset(left + 9, top + 13 - tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.t != t || old.hover != hover || old.h != h || old.g.size != g.size;
}

// ------------------------------------------------------------ rows

class _QuickActionTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
  const _QuickActionTile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.color,
      required this.onTap});

  @override
  State<_QuickActionTile> createState() => _QuickActionTileState();
}

class _QuickActionTileState extends State<_QuickActionTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.color;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Color.alphaBlend(c.withValues(alpha: 0.06), Colors.white.withValues(alpha: _hover ? 0.05 : 0.025)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _hover ? c.withValues(alpha: 0.45) : AppColors.line),
            ),
            child: Row(
              children: [
                IconTile(icon: widget.icon, color: c, size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                      Text(widget.subtitle,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                    ],
                  ),
                ),
                AnimatedSlide(
                  duration: const Duration(milliseconds: 160),
                  offset: Offset(_hover ? 0.2 : 0, 0),
                  child: Icon(Icons.chevron_right_rounded, color: _hover ? c : AppColors.textMuted),
                ),
              ],
            ),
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
    final bytes = inspection.imageBase64.isEmpty ? null : _decode(inspection.imageBase64);
    return InkWell(
      onTap: () => context.go('/inspector/history/${inspection.inspectionId}'),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 50,
                height: 40,
                child: bytes == null
                    ? const ColoredBox(
                        color: AppColors.inset,
                        child: Icon(Icons.image_outlined, size: 18, color: AppColors.muted2))
                    : Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(inspection.roomLabel,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  Text(DateFormat('d MMM yyyy').format(inspection.date),
                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                ],
              ),
            ),
            if (score != null) RiskPill(riskLevel: score!.riskLevel, score: score!.score),
          ],
        ),
      ),
    );
  }

  static final _cache = <String, dynamic>{};
  static dynamic _decode(String b64) {
    if (_cache.length > 40) _cache.clear();
    return _cache.putIfAbsent(b64, () {
      try {
        return base64Decode(b64.contains(',') ? b64.split(',').last : b64);
      } catch (_) {
        return null;
      }
    });
  }
}

class _ApplianceRow extends StatelessWidget {
  final Appliance appliance;
  const _ApplianceRow({required this.appliance});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.forSeverityLabel(appliance.riskLevel);
    return InkWell(
      onTap: () => context.go('/appliances'),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
        child: Row(
          children: [
            IconTile(icon: Icons.kitchen_rounded, color: c, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${appliance.brand} ${appliance.model}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  Text('${appliance.category} · ${appliance.roomLabel}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                ],
              ),
            ),
            SeverityChip(severity: appliance.riskLevel),
          ],
        ),
      ),
    );
  }
}

/// The banner headline for invitations from [names], earliest first:
/// "Amber invited you to their household", "Amber and Yuan You invited
/// you to their households", "Amber and 2 others invited you to their
/// households".
String invitationHeadline(List<String> names) {
  switch (names.length) {
    case 0:
      return '';
    case 1:
      return '${names[0]} invited you to their household';
    case 2:
      return '${names[0]} and ${names[1]} invited you to their households';
    default:
      return '${names[0]} and ${names.length - 1} others invited you to their households';
  }
}

/// All waiting invitations in one banner -- "View" opens Family Group,
/// where each can be read in full and accepted or declined.
class _InvitationBanner extends StatelessWidget {
  final List<({String name, String email})> invites;
  const _InvitationBanner({required this.invites});

  @override
  Widget build(BuildContext context) {
    const c = ModuleColors.family;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () => context.go('/family'),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(14, 14, 10, 14),
          decoration: BoxDecoration(
            color: c.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.withValues(alpha: 0.55)),
          ),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.mail_rounded, color: c),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(invitationHeadline([for (final i in invites) i.name]),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 2),
                  Text(
                    invites.length > 1
                        ? '${invites.length} invitations · tap to view and accept or decline'
                        : invites.single.email.isEmpty
                            ? 'Tap to view the invitation and accept or decline it.'
                            : '${invites.single.email} · tap to view and accept or decline',
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Text('View', style: TextStyle(color: c, fontWeight: FontWeight.w700)),
            const Icon(Icons.chevron_right_rounded, color: c),
          ]),
        ),
      ),
    );
  }
}

/// Until the account's email is confirmed: Family invitations go by email,
/// so they only show (and can only be accepted) after the link is clicked.
class _VerifyEmailBanner extends StatefulWidget {
  final String email;
  const _VerifyEmailBanner({required this.email});

  @override
  State<_VerifyEmailBanner> createState() => _VerifyEmailBannerState();
}

class _VerifyEmailBannerState extends State<_VerifyEmailBanner> {
  bool _busy = false;

  Future<void> _run(Future<String?> Function() action, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final err = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    messenger.showSnackBar(SnackBar(content: Text(err ?? done)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    const c = AppColors.gold;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.mark_email_unread_outlined, color: c),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Confirm your email',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            'We sent a link to ${widget.email}. Open it to confirm this is your email '
            '— you need this to receive family invitations. Check your spam folder too.',
            style: const TextStyle(fontSize: 12.5, color: AppColors.ink2, height: 1.4),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                        final ok = await app.refreshEmailVerified();
                        return ok
                            ? null
                            : 'Not confirmed yet. Open the link in the email first, then try again.';
                      }, 'Email confirmed — thank you.'),
              child: const Text('I’ve confirmed it'),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () => _run(app.sendVerificationEmail, 'Sent again to ${widget.email}.'),
              child: const Text('Resend email'),
            ),
          ]),
        ],
      ),
    );
  }
}
