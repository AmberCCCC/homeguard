// Per-device experience preferences (not household data): interface sound
// effects, the visual-effects level and whether the intro tour has been
// seen. Stored with shared_preferences; defaults apply until [load] runs
// (and in widget tests, where it never does).

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum FxLevel { minimal, balanced, cinematic }

extension FxLevelX on FxLevel {
  String get label => switch (this) {
        FxLevel.minimal => 'Minimal',
        FxLevel.balanced => 'Balanced',
        FxLevel.cinematic => 'Cinematic',
      };
  String get description => switch (this) {
        FxLevel.minimal =>
          'Flat and quiet: the 3D twin holds still and text appears instantly.',
        FxLevel.balanced =>
          'Recommended: calm panels and a slowly turning twin; glow is saved for alerts.',
        FxLevel.cinematic =>
          'Every glow, particle and animation on — best for demos and presentations.',
      };
}

class UiPrefs extends ChangeNotifier {
  UiPrefs._();
  static final instance = UiPrefs._();

  bool _loaded = false;
  bool sfxOn = true;
  FxLevel fx = FxLevel.balanced;
  bool introSeen = false;

  /// True once preferences were read from storage (i.e. in the real app).
  bool get loaded => _loaded;

  /// Looping, purely decorative animations (laser sweeps, the sound orb's
  /// idle motion) run only in the real app: widget tests settle frames with
  /// pumpAndSettle, which never finishes while something repeats.
  static bool get motionAllowed =>
      !WidgetsBinding.instance.runtimeType.toString().contains('Test');

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      sfxOn = p.getBool('hg-sfx') ?? true;
      fx = FxLevel.values.firstWhere((l) => l.name == p.getString('hg-fx'),
          orElse: () => FxLevel.balanced);
      introSeen = p.getBool('hg-intro') ?? false;
      _loaded = true;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('hg-sfx', sfxOn);
      await p.setString('hg-fx', fx.name);
      await p.setBool('hg-intro', introSeen);
    } catch (_) {}
  }

  void setSfx(bool on) {
    sfxOn = on;
    notifyListeners();
    _save();
  }

  void setFx(FxLevel level) {
    fx = level;
    notifyListeners();
    _save();
  }

  void markIntroSeen() {
    introSeen = true;
    notifyListeners();
    _save();
  }
}
