// First-run cinematic intro: five captioned steps over the household's
// 3D digital twin, each lighting up the module it introduces (and opening
// it behind the shade). Plays once after the first sign-in on a device;
// replay it from Settings or the command palette. Tap to advance, or Skip.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/sfx/sfx.dart';
import '../../services/ui_prefs.dart';
import '../../theme/app_theme.dart';
import '../../widgets/twin/twin_host.dart';
import '../../widgets/twin/twin_scene.dart';

class TourStep {
  final String k, title, body;
  final String? nav;
  const TourStep(this.k, this.title, this.body, [this.nav]);
}

const tourSteps = [
  TourStep('01 / DIGITAL TWIN', 'This is your home — as a living digital twin.',
      'Every room, door, appliance and hazard Home Safety Inspection System knows about, rebuilt in 3D and updated the moment anything changes.'),
  TourStep('02 / AI SAFETY INSPECTOR', 'Photograph a room. AI finds the hazards.',
      'Each finding is scored by a transparent rule engine and pinned onto your twin.', '/inspector'),
  TourStep('03 / FLOOR PLAN & ESCAPE', 'Plan the way out before you need it.',
      'Edit the plan in 2D, explore it in 3D, and generate an escape route from every room.', '/floorplan'),
  TourStep('04 / APPLIANCE PASSPORT', 'Know when an appliance becomes a risk.',
      'Scan a nameplate to track its lifespan and maintenance reminders.', '/appliances'),
  TourStep('05 / SOUND GUARDIAN', 'Ears on your home, around the clock.',
      'On-device AI listens for breaking glass, screams, crying and sirens — and alerts your family.', '/sound'),
];

/// Which step is showing (null = no tour).
class IntroTour extends ChangeNotifier {
  IntroTour._();
  static final instance = IntroTour._();

  int? step;
  Timer? _timer;
  GoRouter? _router;

  /// The nav path the current step spotlights.
  String? get spotPath => step == null ? null : tourSteps[step!].nav;

  void start(GoRouter router) {
    _router = router;
    step = -1;
    next();
  }

  void next() {
    _timer?.cancel();
    final i = (step ?? -1) + 1;
    if (i >= tourSteps.length) return end();
    step = i;
    _router?.go(tourSteps[i].nav ?? '/dashboard');
    Sfx.nav();
    notifyListeners();
    _timer = Timer(const Duration(milliseconds: 2900), next);
  }

  void end() {
    _timer?.cancel();
    _timer = null;
    if (step == null) return;
    step = null;
    UiPrefs.instance.markIntroSeen();
    _router?.go('/dashboard');
    Sfx.ok();
    notifyListeners();
  }
}

/// Lives in the app shell; draws the tour when one is running and starts
/// it automatically the first time a signed-in user reaches the dashboard.
class IntroTourOverlay extends StatefulWidget {
  final String location;
  const IntroTourOverlay({super.key, required this.location});

  @override
  State<IntroTourOverlay> createState() => _IntroTourOverlayState();
}

class _IntroTourOverlayState extends State<IntroTourOverlay> {
  static bool _autoChecked = false;

  @override
  void initState() {
    super.initState();
    IntroTour.instance.addListener(_changed);
    final prefs = UiPrefs.instance;
    if (!_autoChecked && prefs.loaded && !prefs.introSeen && widget.location == '/dashboard') {
      _autoChecked = true;
      final router = GoRouter.of(context);
      Future.delayed(const Duration(milliseconds: 700), () {
        if (mounted && IntroTour.instance.step == null) IntroTour.instance.start(router);
      });
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    IntroTour.instance.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = IntroTour.instance.step;
    if (i == null) return const SizedBox.shrink();
    final st = tourSteps[i];
    final scene = twinSceneJson(context.watch<AppState>());
    final introScene = scene == null ? '' : '${scene.substring(0, scene.length - 1)},"intro":true}';
    final phone = MediaQuery.sizeOf(context).width < 600;
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: IntroTour.instance.next,
            child: Container(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.1,
                  colors: [
                    AppColors.sidebar.withValues(alpha: 0.93),
                    AppColors.sidebar.withValues(alpha: 0.99),
                  ],
                ),
              ),
            ),
          ),
        ),
        // the twin, large, above the caption
        Positioned(
          left: 0,
          right: 0,
          top: phone ? 40 : 30,
          bottom: phone ? 250 : 230,
          child: IgnorePointer(child: TwinHost(sceneJson: introScene, onRoomTap: (_) {})),
        ),
        Positioned(
          right: 20,
          top: 16,
          child: OutlinedButton.icon(
            onPressed: IntroTour.instance.end,
            icon: const Icon(Icons.skip_next_rounded, size: 18),
            label: const Text('Skip intro'),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: phone ? 40 : 60,
          child: GestureDetector(
            onTap: IntroTour.instance.next,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: TweenAnimationBuilder<double>(
                  key: ValueKey(i),
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 450),
                  curve: Curves.easeOutCubic,
                  builder: (context, v, child) => Opacity(
                    opacity: v,
                    child: Transform.translate(offset: Offset(0, 16 * (1 - v)), child: child),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(st.k, style: AppFonts.label(size: 11, color: AppColors.cyanLight)),
                      const SizedBox(height: 10),
                      Text(st.title,
                          textAlign: TextAlign.center,
                          style: AppFonts.displayStyle(phone ? 24 : 36)),
                      const SizedBox(height: 10),
                      Text(st.body,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.ink2, fontSize: 14, height: 1.6)),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var j = 0; j < tourSteps.length; j++)
                            Container(
                              width: 34,
                              height: 3,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              decoration: BoxDecoration(
                                color: AppColors.cyan.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              alignment: Alignment.centerLeft,
                              child: j < i
                                  ? Container(color: AppColors.gold)
                                  : j == i
                                      ? TweenAnimationBuilder<double>(
                                          key: ValueKey('bar$i'),
                                          tween: Tween(begin: 0, end: 1),
                                          duration: const Duration(milliseconds: 2800),
                                          builder: (context, v, _) => FractionallySizedBox(
                                            widthFactor: v,
                                            child: Container(color: AppColors.gold),
                                          ),
                                        )
                                      : null,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
