// Receive Sound Alert Notification (Use Case 4.3.7).
//
// Sound Guardian listens to the device microphone (or another audio
// input) in real time; this screen shows what it is hearing as it
// happens, and the alerts it has raised.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/sound_guardian_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/sound_orb.dart';

class SoundGuardianScreen extends StatefulWidget {
  const SoundGuardianScreen({super.key});

  @override
  State<SoundGuardianScreen> createState() => _SoundGuardianScreenState();
}

class _SoundGuardianScreenState extends State<SoundGuardianScreen> {
  bool _starting = false;

  Future<void> _toggle(AppState app, bool on) async {
    setState(() => _starting = on);
    final messenger = ScaffoldMessenger.of(context);
    final error = await app.toggleSoundGuardian(on);
    if (!mounted) return;
    setState(() => _starting = false);
    if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final service = app.soundGuardianService;
    final soundAlerts = app.alerts.where((a) => a.source == 'Sound Guardian').toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ValueListenableBuilder<SoundLiveState>(
            valueListenable: service.live,
            builder: (context, live, _) => SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Header(
                    enabled: app.soundGuardianEnabled,
                    starting: _starting,
                    live: live,
                    onChanged: (v) => _toggle(app, v),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: SoundOrb(
                      level: live.listening ? ((live.levelDb + 60) / 60).clamp(0.0, 1.0) : 0,
                      active: live.listening || live.analysing,
                      alarm: live.lastDetection != null &&
                          live.lastDetectionAt != null &&
                          DateTime.now().difference(live.lastDetectionAt!) <
                              const Duration(seconds: 15),
                      size: MediaQuery.sizeOf(context).width < 600 ? 170 : 210,
                    ),
                  ),
                  if (live.error != null && !app.soundGuardianEnabled) ...[
                    const SizedBox(height: 12),
                    _Note(live.error!, color: AppColors.critical, icon: Icons.mic_off_rounded),
                  ],
                  const SizedBox(height: 14),
                  const _Caption('LISTENS FOR'),
                  const SizedBox(height: 8),
                  // Red: danger sounds (urgent alert); grey: household
                  // activity (normal alert), as isDangerSound decides.
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final l in safetyRelevantSoundLabels)
                        DotChip(
                            text: l,
                            color: isDangerSound(l) ? AppColors.critical : AppColors.textMuted),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      _AlertKey(AppColors.critical, 'Urgent alert'),
                      _AlertKey(AppColors.textMuted, 'Activity alert'),
                    ],
                  ),
                  if (app.soundGuardianEnabled) ...[
                    const SizedBox(height: 12),
                    const _Note(
                      'Listening in the background — even with the screen locked. '
                      'Sound stays on this phone and is never uploaded.',
                      icon: Icons.nights_stay_rounded,
                    ),
                  ],
                  if (live.listening || live.analysing) ...[
                    const SizedBox(height: 18),
                    _LiveView(live: live),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: 'Recent Sound Alerts',
            child: soundAlerts.isEmpty
                ? const EmptyState(
                    icon: Icons.notifications_off_outlined,
                    title: 'No sound alerts yet',
                    message: 'Breaking glass, screams, crying and sirens it hears '
                        'will appear here and notify your Family Group.',
                  )
                : Column(
                    children: [
                      for (final a in soundAlerts.take(20))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const CircleAvatar(
                            backgroundColor: Color(0x1AD64545),
                            child: Icon(Icons.warning_rounded, color: AppColors.critical, size: 18),
                          ),
                          title: Text(a.message, style: const TextStyle(fontSize: 13)),
                          subtitle: Text(
                            '${a.timestamp.day}/${a.timestamp.month} '
                            '${a.timestamp.hour.toString().padLeft(2, '0')}:'
                            '${a.timestamp.minute.toString().padLeft(2, '0')}:'
                            '${a.timestamp.second.toString().padLeft(2, '0')}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final bool enabled;
  final bool starting;
  final SoundLiveState live;
  final ValueChanged<bool> onChanged;

  const _Header(
      {required this.enabled, required this.starting, required this.live, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final on = enabled && live.listening;
    final color = on ? AppColors.low : AppColors.textMuted;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
          child: Icon(on ? Icons.graphic_eq_rounded : Icons.mic_off_rounded, color: color),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Sound Guardian',
                  style: TextStyle(fontFamily: AppFonts.display, fontSize: 21, fontWeight: FontWeight.w600)),
              Text(
                starting
                    ? 'Starting the microphone…'
                    : on
                        ? 'Listening live on ${live.inputLabel ?? 'the microphone'}'
                        : 'Off — turn on to listen for danger sounds in real time.',
                style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        starting
            ? const Padding(
                padding: EdgeInsets.all(12),
                child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
              )
            : Switch(value: enabled, activeTrackColor: AppColors.low, onChanged: onChanged),
      ],
    );
  }
}

class _LiveView extends StatelessWidget {
  final SoundLiveState live;
  const _LiveView({required this.live});

  @override
  Widget build(BuildContext context) {
    // -60 dBFS (a quiet room) .. 0 dBFS (as loud as the mic can record).
    final level = ((live.levelDb + 60) / 60).clamp(0.0, 1.0);
    final recent = live.lastDetection != null &&
        live.lastDetectionAt != null &&
        DateTime.now().difference(live.lastDetectionAt!) < const Duration(seconds: 15);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (recent) ...[
          _Note(
            '${live.lastDetection!.label} detected '
            '(${(live.lastDetection!.confidence * 100).round()}% confidence) — '
            'alert sent to your Family Group.',
            color: AppColors.critical,
            icon: Icons.warning_rounded,
          ),
          const SizedBox(height: 14),
        ],
        if (live.listening && !live.analysing) ...[
          Row(children: [
            const _Caption('MICROPHONE LEVEL'),
            const Spacer(),
            Text('${live.levelDb.round()} dB',
                style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          ]),
          const SizedBox(height: 6),
          _LedMeter(level),
          if (live.levelDb < -55)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Very quiet — the microphone may be muted, or sound is too far away.',
                style: TextStyle(fontSize: 11, color: AppColors.high),
              ),
            ),
          const SizedBox(height: 16),
        ],
        _Caption(live.analysing ? 'HEARING IN THE SAMPLE RECORDING' : 'HEARING NOW'),
        const SizedBox(height: 6),
        if (live.hearing.isEmpty)
          const Text(
            'Analysing the first second of audio…',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          )
        else
          for (final h in live.hearing)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(
                  width: 130,
                  child: Text(h.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5)),
                ),
                Expanded(child: _Bar(h.score, color: ModuleColors.sound)),
                const SizedBox(width: 8),
                SizedBox(
                  width: 36,
                  child: Text('${(h.score * 100).round()}%',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                ),
              ]),
            ),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  final double value;
  final Color color;
  static const height = 8.0;
  const _Bar(this.value, {required this.color});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(
          value: value.clamp(0.0, 1.0),
          minHeight: height,
          color: color,
          backgroundColor: Colors.white.withValues(alpha: 0.07),
        ),
      );
}

/// One entry of the key under the sound chips: dot colour → alert type.
class _AlertKey extends StatelessWidget {
  final Color color;
  final String label;
  const _AlertKey(this.color, this.label);

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
        ],
      );
}

class _Caption extends StatelessWidget {
  final String text;
  const _Caption(this.text);

  @override
  Widget build(BuildContext context) => Text(text,
      style: AppFonts.label(size: 10));
}

class _Note extends StatelessWidget {
  final String text;
  final Color color;
  final IconData icon;
  const _Note(this.text, {this.color = AppColors.textMuted, this.icon = Icons.info_outline_rounded});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Color.alphaBlend(color.withValues(alpha: 0.06), Colors.white.withValues(alpha: 0.03)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color == AppColors.textMuted ? AppColors.line : color.withValues(alpha: 0.35)),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text,
                  style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      color: color == AppColors.textMuted ? AppColors.ink2 : color))),
        ]),
      );
}

/// Microphone level as a row of LEDs: green, then amber, then red at the top.
class _LedMeter extends StatelessWidget {
  final double level;
  const _LedMeter(this.level);

  @override
  Widget build(BuildContext context) {
    const n = 32;
    final lit = (level.clamp(0.0, 1.0) * n).round();
    return SizedBox(
      height: 18,
      child: Row(
        children: [
          for (var i = 0; i < n; i++) ...[
            if (i > 0) const SizedBox(width: 2.5),
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  color: i < lit
                      ? (i >= n * 0.85
                          ? AppColors.critical
                          : i >= n * 0.65
                              ? AppColors.moderate
                              : AppColors.low)
                      : Colors.white.withValues(alpha: 0.06),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
