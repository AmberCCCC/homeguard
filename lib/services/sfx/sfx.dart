// Interface sound effects, synthesised (no audio files): soft ticks on
// taps, a sweep on navigation, a chime when an analysis completes, a
// two-tone alarm for critical alerts. Web: Web Audio oscillators, the same
// recipes as the HTML prototype. Mobile/desktop: the platform click sound
// for taps and haptics for alerts. Off when Settings > Sound effects is off.

import '../ui_prefs.dart';
import 'sfx_stub.dart' if (dart.library.js_interop) 'sfx_web.dart' as impl;

class Sfx {
  static bool get _on => UiPrefs.instance.sfxOn && UiPrefs.motionAllowed;

  static void tone(double freq,
      {double dur = .12, String type = 'sine', double vol = .05, double slide = 0, double delay = 0}) {
    if (_on) impl.tone(freq, dur: dur, type: type, vol: vol, slide: slide, delay: delay);
  }

  static void click() {
    if (!_on) return;
    impl.tap();
    tone(2100, dur: .035, type: 'triangle', vol: .02);
  }

  static void nav() {
    tone(420, dur: .14, vol: .03, slide: 1.8);
    tone(840, dur: .1, vol: .015, delay: .05);
  }

  static void ok() {
    for (var i = 0; i < 3; i++) {
      tone(const [660.0, 880.0, 1320.0][i], dur: .2, vol: .035, delay: i * .07);
    }
  }

  static void scan() {
    tone(90, dur: 2.6, type: 'sawtooth', vol: .012, slide: 3);
    tone(180, dur: 2.6, vol: .015, slide: 2);
  }

  static void beam() => tone(240, dur: .45, vol: .035, slide: 5);
  static void hit() => tone(1200, dur: .25, type: 'triangle', vol: .03, slide: .5);

  static void alert() {
    if (!_on) return;
    impl.buzz();
    for (final d in const [0.0, .32]) {
      tone(880, dur: .2, type: 'square', vol: .02, delay: d);
      tone(620, dur: .2, type: 'square', vol: .02, delay: d + .15);
    }
  }

  static void calm() {
    for (var i = 0; i < 4; i++) {
      tone(const [523.0, 659.0, 784.0, 1047.0][i], dur: .5, vol: .025, delay: i * .09);
    }
  }

  static int _typed = 0;
  static void type() {
    if (++_typed % 3 != 0) return;
    tone(2600 + (_typed * 97 % 600), dur: .015, type: 'square', vol: .006);
  }
}
