// Settings: Claude Vision API key (Section 2.3.3), PDF Safety Report
// export (Use Case 4.3.14), and local data management.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/pdf_report_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _apiKeyCtrl = TextEditingController();
  bool _exporting = false;

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    super.dispose();
  }

  Future<void> _exportPdf(AppState appState) async {
    setState(() => _exporting = true);
    try {
      final inspections = appState.inspections;
      final hazardsByInspection = {
        for (final i in inspections) i.inspectionId: appState.hazardsOf(i.inspectionId)
      };
      final scoreByInspection = {
        for (final i in inspections)
          if (appState.scoreOf(i.inspectionId) != null)
            i.inspectionId: appState.scoreOf(i.inspectionId)!
      };
      await PdfReportService.generateAndShare(
        user: appState.currentUser!,
        householdScore: appState.householdSafetyScore,
        riskLevel: appState.householdRiskLevel,
        inspections: inspections,
        hazardsByInspection: hazardsByInspection,
        scoreByInspection: scoreByInspection,
        appliances: appState.appliances,
        rooms: appState.currentRooms,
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
            const Text('Settings',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            SectionCard(
              title: 'Account',
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const CircleAvatar(
                      backgroundColor: AppColors.gold,
                      child: Icon(Icons.person_rounded, color: AppColors.navyDark),
                    ),
                    title: Text(user.name),
                    subtitle: Text(
                        '${user.email} · ${user.role.name == 'homeowner' ? 'Homeowner' : 'Family Member'}'),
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
                    'detected hazards, appliance passport and floor plan as a '
                    'shareable PDF report.',
                    style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _exporting ? null : () => _exportPdf(appState),
                      icon: _exporting
                          ? const SizedBox(
                              height: 16, width: 16,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: Text(_exporting ? 'Generating…' : 'Export PDF Safety Report'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: 'AI Vision Backend',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        appState.hasLiveAiKey ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                        size: 18,
                        color: appState.hasLiveAiKey ? AppColors.low : AppColors.textMuted,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        appState.hasLiveAiKey
                            ? 'Live mode — using ${appState.liveAiProviderName} '
                                '(${appState.usingBuiltInAiKey ? 'built-in key' : appState.aiApiKeyMasked})'
                            : 'Prototype mode — using the offline simulated AI Engine',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Enter your own API key to switch the AI Safety Inspector, '
                    'floor-plan generator and Appliance Passport nameplate '
                    'recognition to live AI vision (Section 2.3.3): a Google '
                    'Gemini key (free tier, from aistudio.google.com) or an '
                    'Anthropic Claude key (sk-ant-...). The provider is chosen '
                    'from the key. Leave empty to keep using the offline '
                    'simulator.',
                    style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _apiKeyCtrl,
                    obscureText: true,
                    decoration: const InputDecoration(
                      hintText: 'Gemini key or sk-ant-...',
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
                              const SnackBar(content: Text('API key saved on this device.')),
                            );
                          },
                          child: const Text('Save Key'),
                        ),
                      ),
                      if (appState.hasLiveAiKey && !appState.usingBuiltInAiKey) ...[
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
                    style: TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 12),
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
                ],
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
            'safely in the cloud.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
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
