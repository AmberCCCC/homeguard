// Turns the raw output of the on-device sound classifier (YAMNet's 521
// AudioSet scores, one set per ~1 s window, every 0.5 s) into
// home-safety detections.
//
// Accuracy comes from:
//   - only the AudioSet classes that really mean the event (e.g. "Shatter"
//     for glass breaking, not "Chink, clink");
//   - a per-event confidence threshold, tuned to how YAMNet scores it;
//   - for continuous sounds (sirens, crying), requiring it in 2 of the
//     last 3 windows, so one stray window can't raise an alarm -- while
//     sudden sounds (glass breaking, a scream) count on a single window;
//   - a cooldown, so one event raises one alert rather than a stream.

/// A label plus a confidence score.
class SoundClassification {
  final String label; // e.g. "Smoke alarm", "Glass breaking"
  final double confidence; // 0..1

  /// What heard it: 'YAMNet' (sound classifier) or 'Simulated'.
  final String source;

  SoundClassification(this.label, this.confidence, {this.source = 'YAMNet'});
}

class SoundEventSpec {
  final String label;

  /// AudioSet class names (as in yamnet_class_map.csv) that mean this
  /// event, each with the score it must reach.
  final Map<String, double> classes;

  /// Windows (of the last [outOf]) in which it must be heard.
  final int needed;
  final int outOf;

  /// Not reported while this other event is being heard (a crying baby
  /// also scores as "Screaming"; one alert is enough).
  final String? unlessHearing;

  /// Danger sounds raise critical alerts; household activity (a dog
  /// barking, a knock at the door) raises moderate ones.
  final bool danger;

  const SoundEventSpec(this.label, this.classes,
      {this.needed = 1, this.outOf = 1, this.unlessHearing, this.danger = true});
}

/// The safety events Sound Guardian listens for.
///
/// Classes and thresholds were tuned on real recordings (ESC-50) and
/// re-checked on the bundled samples played clean, quiet and through a
/// simulated phone speaker -> phone microphone path. Sounds heard through
/// a phone mic score much lower and more unevenly than clean audio, so:
///  - sirens also count the vehicle-siren classes (with higher thresholds,
///    since they also fire weakly on car horns) and need 2 of 4 windows;
///  - crying also counts "Crying, sobbing" / "Whimper", which YAMNet often
///    scores above "Baby cry";
///  - a barking dog and a knock at the door are reported too, as
///    moderate (not critical) alerts -- someone may be at the door.
const List<SoundEventSpec> kSoundEvents = [
  // "Glass" alone also means clinking or water poured into a glass, so it
  // only counts when very strong; "Shatter" / "Breaking" are the break.
  SoundEventSpec('Glass breaking', {'Shatter': 0.25, 'Breaking': 0.15, 'Glass': 0.7}),
  SoundEventSpec(
      'Siren',
      {
        'Siren': 0.25,
        'Civil defense siren': 0.25,
        'Police car (siren)': 0.3,
        'Ambulance (siren)': 0.35,
        'Fire engine, fire truck (siren)': 0.35,
        'Emergency vehicle': 0.45,
      },
      needed: 2,
      outOf: 4),
  SoundEventSpec('Smoke / fire alarm', {'Smoke detector, smoke alarm': 0.2, 'Fire alarm': 0.25},
      needed: 2, outOf: 4),
  SoundEventSpec('Screaming', {'Screaming': 0.3, 'Yell': 0.5}, unlessHearing: 'Baby crying'),
  SoundEventSpec('Baby crying', {'Baby cry, infant cry': 0.2, 'Crying, sobbing': 0.3, 'Whimper': 0.35},
      needed: 2, outOf: 4),
  SoundEventSpec('Dog barking',
      {'Bark': 0.3, 'Dog': 0.45, 'Bow-wow': 0.3, 'Growling': 0.35, 'Yip': 0.35, 'Howl': 0.35},
      needed: 2, outOf: 4, danger: false),
  // Knocks heard through a phone microphone mostly score as "Finger
  // snapping" (short, sharp, wooden), measured on a real device.
  SoundEventSpec('Door knock',
      {'Knock': 0.3, 'Door': 0.4, 'Tap': 0.35, 'Thump, thud': 0.4, 'Finger snapping': 0.5},
      danger: false),
];

/// Whether [label] is a danger sound (critical alert) or household
/// activity (moderate alert).
bool isDangerSound(String label) =>
    kSoundEvents.where((e) => e.label == label).firstOrNull?.danger ?? true;

List<String> get safetyRelevantSoundLabels => [for (final e in kSoundEvents) e.label];

class SoundEventDetector {
  final List<String> classNames;

  /// Above 1 is more sensitive (lower thresholds), below 1 less.
  double sensitivity;
  final Duration cooldown;

  final _recent = <String, List<double>>{}; // label -> best score per recent window
  final _lastAlert = <String, DateTime>{};
  late final Map<String, List<(int, double)>> _index = {
    for (final e in kSoundEvents)
      e.label: [
        for (final c in e.classes.entries)
          if (classNames.contains(c.key)) (classNames.indexOf(c.key), c.value),
      ],
  };

  SoundEventDetector(this.classNames,
      {this.sensitivity = 1.0, this.cooldown = const Duration(seconds: 45)});

  /// One classifier window's scores. Returns the events it confirms.
  List<SoundClassification> onScores(List<double> scores, DateTime now) {
    final out = <SoundClassification>[];
    final heard = <String>{};
    for (final e in kSoundEvents) {
      final members = _index[e.label]!;
      // How far past its threshold the strongest member class is (>= 1
      // means heard), and that class's score as the confidence.
      var ratio = 0.0, score = 0.0;
      for (final (i, thr) in members) {
        if (i >= scores.length) continue;
        final r = scores[i] / (thr / sensitivity);
        if (r > ratio) {
          ratio = r;
          score = scores[i];
        }
      }
      final history = _recent.putIfAbsent(e.label, () => [])..add(ratio >= 1 ? score : -1);
      if (history.length > e.outOf) history.removeAt(0);
      final hits = history.where((s) => s >= 0).toList();
      if (hits.isNotEmpty) heard.add(e.label);
      if (hits.length >= e.needed && ratio >= 1) {
        final avg = hits.reduce((a, b) => a + b) / hits.length;
        final c = _emit(e.label, _confidence(avg, hits.length), now, 'YAMNet');
        if (c != null) out.add(c);
      }
    }
    // Drop an event that another, more specific one explains.
    out.removeWhere((c) {
      final spec = kSoundEvents.firstWhere((e) => e.label == c.label);
      final hide = spec.unlessHearing != null && heard.contains(spec.unlessHearing);
      if (hide) _lastAlert.remove(c.label);
      return hide;
    });
    return out;
  }

  /// Model scores are not probabilities; this maps a score that just
  /// cleared its threshold to ~70% and a clear, repeated one to ~99%.
  static double _confidence(double score, int windows) =>
      (0.55 + score * 0.5 + (windows - 1) * 0.08).clamp(0.6, 0.99);

  SoundClassification? _emit(String label, double confidence, DateTime now, String source) {
    final last = _lastAlert[label];
    if (last != null && now.difference(last) < cooldown) return null;
    _lastAlert[label] = now;
    return SoundClassification(label, confidence, source: source);
  }

  void reset() {
    _recent.clear();
    _lastAlert.clear();
  }
}
