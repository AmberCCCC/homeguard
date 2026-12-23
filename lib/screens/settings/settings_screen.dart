// Settings: Claude Vision API key (Section 2.3.3), PDF Safety Report
// export (Use Case 4.3.14), and local data management.

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/pdf_report_service.dart';
import '../floorplan/plan_2d_view.dart';
import '../../services/sfx/sfx.dart';
import '../../services/ui_prefs.dart';
import '../shell/intro_tour.dart';
import 'data_privacy_screen.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Experience, AI Vision Backend and Data & Privacy cards: hidden.
  static const _showAdvancedCards = false;

  final _apiKeyCtrl = TextEditingController();
  bool _exporting = false;

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _editName(AppState appState) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) =>
          _EditNameDialog(initial: appState.currentUser?.name ?? ''),
    );
    if (name == null || !mounted) return;
    final error = await appState.updateUserName(name);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(error ?? 'Name updated.')));
  }

  Future<void> _exportPdf(AppState appState) async {
    // Let the user pick which sections and what time range to include.
    final cfg = await showDialog<_ReportOptions>(
      context: context,
      builder: (_) => const _ReportOptionsDialog(),
    );
    if (cfg == null || !mounted) return;

    setState(() => _exporting = true);
    try {
      // Date filter applies to the time-based sections (inspections, the
      // hazards/scores that come from them, and alerts). Appliances and the
      // floor plan are a current-state snapshot.
      final since = cfg.days == null
          ? null
          : DateTime.now().subtract(Duration(days: cfg.days!));
      final inspections = appState.inspections
          .where((i) => since == null || !i.date.isBefore(since))
          .toList();
      final hazardsByInspection = {
        for (final i in inspections)
          i.inspectionId: appState.hazardsOf(i.inspectionId),
      };
      final scoreByInspection = {
        for (final i in inspections)
          if (appState.scoreOf(i.inspectionId) != null)
            i.inspectionId: appState.scoreOf(i.inspectionId)!,
      };

      final alerts = appState.alerts
          .where((a) => since == null || !a.timestamp.isBefore(since))
          .toList();

      final planPng = cfg.floorPlan &&
              appState.currentFloorPlan != null &&
              appState.currentRooms.isNotEmpty
          ? await renderPlanPng(PlanScene.build(appState: appState, showHazards: true))
          : null;

      await PdfReportService.generateAndShare(
        floorPlanPng: planPng,
        user: appState.currentUser!,
        householdScore: appState.householdSafetyScore,
        riskLevel: appState.householdRiskLevel,
        inspections: inspections,
        hazardsByInspection: hazardsByInspection,
        scoreByInspection: scoreByInspection,
        appliances: appState.appliances,
        rooms: appState.currentRooms,
        alerts: alerts,
        includeAlerts: cfg.alerts,
        includeInspections: cfg.inspections,
        includeHazards: cfg.hazards,
        includeAppliances: cfg.appliances,
        includeFloorPlan: cfg.floorPlan,
        periodLabel: cfg.days == null ? 'All time' : 'Last ${cfg.days} days',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not generate the PDF report: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final user = appState.currentUser!;

    return SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Settings',
              style: TextStyle(
                fontFamily: AppFonts.display,
                fontSize: 21,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Account',
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      backgroundColor: AppColors.gold,
                      child: Icon(
                        Icons.person_rounded,
                        color: AppColors.navyDark,
                      ),
                    ),
                    title: Text(user.name),
                    subtitle: Text(
                      '${user.email} · ${user.role.name == 'homeowner' ? 'Homeowner' : 'Family Member'}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Edit name',
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () => _editName(appState),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => const _ChangePasswordDialog(),
                      ),
                      icon: const Icon(Icons.lock_reset_rounded, size: 18),
                      label: const Text('Change password'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Export PDF Safety Report',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Exports the household Safety Score, inspection history, '
                    'detected hazards, alerts, appliance passport and floor '
                    'plan as a shareable PDF. Choose which sections and what '
                    'time range to include.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _exporting ? null : () => _exportPdf(appState),
                      icon: _exporting
                          ? const SizedBox(
                              height: 16,
                              width: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: Text(
                        _exporting ? 'Generating…' : 'Export PDF Safety Report',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Experience, AI Vision Backend and Data & Privacy are hidden
            // (kept in code); set _showAdvancedCards to true to bring them back.
            if (_showAdvancedCards) ...[
              const SizedBox(height: 16),
              const _ExperienceCard(),
              const SizedBox(height: 16),
              SectionCard(
                title: 'AI Vision Backend',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          appState.hasLiveAiKey
                              ? Icons.cloud_done_rounded
                              : Icons.cloud_off_rounded,
                          size: 18,
                          color: appState.hasLiveAiKey
                              ? AppColors.low
                              : AppColors.textMuted,
                        ),
                        const SizedBox(width: 8),
                        // Expanded so the status wraps instead of overflowing.
                        Expanded(
                          child: Text(
                            appState.hasLiveAiKey
                                ? 'Live mode — using ${appState.liveAiProviderName} '
                                      '(${appState.usingBuiltInAiKey ? 'built-in key' : appState.aiApiKeyMasked})'
                                : 'Prototype mode — using the offline simulated AI Engine',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Enter your own API key to switch the AI Safety Inspector, '
                      'floor-plan generator and Appliance Passport nameplate '
                      'recognition to live AI vision (Section 2.3.3): a Google '
                      'Gemini key (free tier, from aistudio.google.com), a Groq '
                      'key (gsk_..., free tier, from console.groq.com) or an '
                      'Anthropic Claude key (sk-ant-...). The provider is chosen '
                      'from the key. Leave empty to keep using the offline '
                      'simulator.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _apiKeyCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        hintText: 'Gemini key, gsk_... or sk-ant-...',
                        labelText: 'AI vision API key',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              appState.setAiApiKey(_apiKeyCtrl.text);
                              _apiKeyCtrl.clear();
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'API key saved on this device.',
                                  ),
                                ),
                              );
                            },
                            child: const Text('Save Key'),
                          ),
                        ),
                        if (appState.hasLiveAiKey &&
                            !appState.usingBuiltInAiKey) ...[
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: () => appState.setAiApiKey(null),
                            child: const Text('Remove'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SectionCard(
                title: 'Data & Privacy',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Your household data (inspections, hazards, Safety Scores, '
                      'appliances, floor plans and alerts) is stored in Cloud '
                      'Firestore and Cloud Storage under your account (Section '
                      '3.4.2). Signing in on another device shows the same data.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            const DataPrivacyTile(),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.critical,
                  side: const BorderSide(color: AppColors.critical),
                ),
                onPressed: () => _confirmSignOut(context, appState),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Sign out'),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  void _confirmSignOut(BuildContext context, AppState appState) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'You can sign back in at any time — your household data stays '
          'safely in the cloud.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.critical),
            onPressed: () {
              appState.logout();
              Navigator.pop(context);
            },
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}

/// Sound effects, visual-effects level and the intro tour (per device).
class _ExperienceCard extends StatelessWidget {
  const _ExperienceCard();

  @override
  Widget build(BuildContext context) {
    final prefs = UiPrefs.instance;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => SectionCard(
        title: 'Experience',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Interface sound effects',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Soft ticks, scan sweeps and alert tones.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: prefs.sfxOn,
                  onChanged: (v) {
                    prefs.setSfx(v);
                    if (v) Sfx.ok();
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('VISUAL EFFECTS', style: AppFonts.label()),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<FxLevel>(
                segments: [
                  for (final l in FxLevel.values)
                    ButtonSegment(value: l, label: Text(l.label)),
                ],
                selected: {prefs.fx},
                showSelectedIcon: false,
                onSelectionChanged: (v) => prefs.setFx(v.first),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              prefs.fx.description,
              style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => IntroTour.instance.start(GoRouter.of(context)),
                icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                label: const Text('Replay intro tour'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a new display name; pops the trimmed name, or null on cancel.
class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog();

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _again = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_next.text.length < 6) {
      setState(() => _error = 'The new password must be at least 6 characters.');
      return;
    }
    if (_next.text != _again.text) {
      setState(() => _error = 'The two new passwords don’t match.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    final err = await context.read<AppState>().changePassword(_current.text, _next.text);
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    Navigator.pop(context);
    messenger.showSnackBar(const SnackBar(content: Text('Password changed.')));
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String hint) => InputDecoration(hintText: hint);
    return AlertDialog(
      title: const Text('Change password'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
                controller: _current,
                obscureText: true,
                enabled: !_saving,
                decoration: deco('Current password')),
            const SizedBox(height: 10),
            TextField(
                controller: _next,
                obscureText: true,
                enabled: !_saving,
                decoration: deco('New password (at least 6 characters)')),
            const SizedBox(height: 10),
            TextField(
                controller: _again,
                obscureText: true,
                enabled: !_saving,
                decoration: deco('New password again'),
                onSubmitted: (_) => _saving ? null : _save()),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: AppColors.critical, fontSize: 12.5)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Change password'),
        ),
      ],
    );
  }
}

class _EditNameDialog extends StatefulWidget {
  final String initial;
  const _EditNameDialog({required this.initial});

  @override
  State<_EditNameDialog> createState() => _EditNameDialogState();
}

class _EditNameDialogState extends State<_EditNameDialog> {
  late final _ctrl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _save() {
    final n = _ctrl.text.trim();
    if (n.isNotEmpty) Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Edit name'),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _ctrl,
        autofocus: true,
        maxLength: 40,
        textCapitalization: TextCapitalization.words,
        decoration: const InputDecoration(labelText: 'Name'),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _ctrl.text.trim().isEmpty ? null : _save,
        child: const Text('Save'),
      ),
    ],
  );
}

/// What the user chose in the export dialog.
class _ReportOptions {
  final bool inspections;
  final bool hazards;
  final bool appliances;
  final bool floorPlan;
  final bool alerts;

  /// Days of history to include (inspections, hazards, alerts); null = all time.
  final int? days;

  const _ReportOptions({
    required this.inspections,
    required this.hazards,
    required this.appliances,
    required this.floorPlan,
    required this.alerts,
    required this.days,
  });
}

/// Lets the user tick which sections and what time range the exported
/// Safety Report should cover.
class _ReportOptionsDialog extends StatefulWidget {
  const _ReportOptionsDialog();

  @override
  State<_ReportOptionsDialog> createState() => _ReportOptionsDialogState();
}

class _ReportOptionsDialogState extends State<_ReportOptionsDialog> {
  bool _inspections = true;
  bool _hazards = true;
  bool _appliances = true;
  bool _floorPlan = true;
  bool _alerts = true;

  /// null = all time.
  int? _days = 30;

  static const _ranges = <(String, int?)>[
    ('7 days', 7),
    ('30 days', 30),
    ('90 days', 90),
    ('120 days', 120),
    ('All time', null),
  ];

  bool get _anySection =>
      _inspections || _hazards || _alerts || _appliances || _floorPlan;

  @override
  Widget build(BuildContext context) {
    Widget check(
      String label,
      String sub,
      bool value,
      ValueChanged<bool> onChanged,
    ) => CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: value,
      onChanged: (v) => setState(() => onChanged(v ?? false)),
      title: Text(
        label,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        sub,
        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
      ),
    );

    return AlertDialog(
      title: const Text('Export options'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Sections to include',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 4),
              check(
                'Inspection History',
                'Each inspection, its score and hazard count',
                _inspections,
                (v) => _inspections = v,
              ),
              check(
                'Detected Hazards & Recommendations',
                'Every hazard with its fix',
                _hazards,
                (v) => _hazards = v,
              ),
              check(
                'Alerts',
                'Summary and full list of alerts in the period',
                _alerts,
                (v) => _alerts = v,
              ),
              check(
                'Appliance Passport',
                'Registered appliances and their lifecycle',
                _appliances,
                (v) => _appliances = v,
              ),
              check(
                'Floor Plan Overview',
                'The rooms on the current plan',
                _floorPlan,
                (v) => _floorPlan = v,
              ),
              const SizedBox(height: 12),
              const Text(
                'Time range (inspections, hazards & alerts)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in _ranges)
                    ChoiceChip(
                      label: Text(r.$1),
                      selected: _days == r.$2,
                      onSelected: (_) => setState(() => _days = r.$2),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _anySection
              ? () => Navigator.pop(
                  context,
                  _ReportOptions(
                    inspections: _inspections,
                    hazards: _hazards,
                    appliances: _appliances,
                    floorPlan: _floorPlan,
                    alerts: _alerts,
                    days: _days,
                  ),
                )
              : null,
          child: const Text('Export'),
        ),
      ],
    );
  }
}
