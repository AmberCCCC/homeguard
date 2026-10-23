// Receive Sound Alert Notification (Use Case 4.3.7).

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/sound_guardian_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';

class SoundGuardianScreen extends StatelessWidget {
  const SoundGuardianScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final soundAlerts =
        appState.alerts.where((a) => a.source == 'Sound Guardian').toList();

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: (appState.soundGuardianEnabled
                                ? AppColors.low
                                : AppColors.textMuted)
                            .withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        appState.soundGuardianEnabled
                            ? Icons.graphic_eq_rounded
                            : Icons.mic_off_rounded,
                        color: appState.soundGuardianEnabled
                            ? AppColors.low
                            : AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Sound Guardian',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold)),
                          Text(
                            appState.soundGuardianEnabled
                                ? 'Listening on-device for alarm-like sounds…'
                                : 'Currently turned off.',
                            style: const TextStyle(
                                fontSize: 12.5, color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: appState.soundGuardianEnabled,
                      activeTrackColor: AppColors.low,
                      onChanged: (v) => appState.toggleSoundGuardian(v),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.offWhite,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded,
                          size: 16, color: AppColors.textMuted),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'On-device ambient sound classification (modelled on '
                          'TensorFlow Lite + YAMNet, Section 2.3.4) listens for '
                          'smoke alarms, carbon monoxide alarms, glass breaking '
                          'and sirens, then notifies the Homeowner and Family Group.',
                          style:
                              TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text('MONITORED SOUND TYPES',
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textMuted)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: safetyRelevantSoundLabels
                      .map((l) => Chip(label: Text(l)))
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Demo: Simulate a Detection',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Since this build runs on a device without a trained on-device '
                  'audio model wired in yet, trigger a simulated detection below '
                  'to see the alert and Family Group notification flow end-to-end.',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: safetyRelevantSoundLabels
                      .map((label) => OutlinedButton.icon(
                            onPressed: () {
                              appState.soundGuardianService
                                  .simulateDetection(label);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('$label detected — alert sent.')),
                              );
                            },
                            icon: const Icon(Icons.campaign_rounded, size: 16),
                            label: Text(label),
                          ))
                      .toList(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Recent Sound Alerts',
            child: soundAlerts.isEmpty
                ? const EmptyState(
                    icon: Icons.notifications_off_outlined,
                    title: 'No sound alerts yet',
                    message: 'Detected alarms and glass-breaking events will '
                        'appear here.',
                  )
                : Column(
                    children: soundAlerts
                        .map((a) => ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const CircleAvatar(
                                backgroundColor: Color(0x1AD64545),
                                child: Icon(Icons.warning_rounded,
                                    color: AppColors.critical, size: 18),
                              ),
                              title: Text(a.message,
                                  style: const TextStyle(fontSize: 13)),
                              subtitle: Text(
                                '${a.timestamp.hour.toString().padLeft(2, '0')}:'
                                '${a.timestamp.minute.toString().padLeft(2, '0')}',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ))
                        .toList(),
                  ),
          ),
        ],
      ),
    );
  }
}
