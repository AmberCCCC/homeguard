// Sound Guardian backend (Section 2.3.4 / Use Case 4.3.7).
//
// The report specifies TensorFlow Lite running the YAMNet model for
// fully on-device ambient sound classification. Shipping and loading a
// real YAMNet .tflite model is a FYP2 implementation task that needs a
// physical microphone-equipped device to demonstrate; this service
// defines the exact interface that integration would plug into
// (`classify`) and ships a deterministic simulator behind it so the
// Sound Guardian module, its alerts and the Family Group notification
// flow are fully exercised today.

import 'dart:async';
import 'dart:math';

/// Mirrors the output of a YAMNet-style multi-class ambient sound
/// classifier: a label plus a confidence score.
class SoundClassification {
  final String label; // e.g. "Smoke alarm", "Glass breaking"
  final double confidence; // 0..1
  SoundClassification(this.label, this.confidence);
}

const List<String> safetyRelevantSoundLabels = [
  'Smoke alarm',
  'Carbon monoxide alarm',
  'Glass breaking',
  'Siren',
];

abstract class SoundGuardianService {
  /// Starts continuous on-device listening. [onDetection] fires whenever
  /// a safety-relevant sound crosses the confidence threshold.
  void start(void Function(SoundClassification) onDetection);
  void stop();
  bool get isListening;

  /// Lets a user (or the Settings/demo screen) manually inject a
  /// detection, used by the "Simulate Alert" control in the UI.
  void simulateDetection(String label);
}

class MockSoundGuardianService implements SoundGuardianService {
  Timer? _timer;
  void Function(SoundClassification)? _onDetection;
  final _rnd = Random();
  bool _listening = false;

  @override
  bool get isListening => _listening;

  @override
  void start(void Function(SoundClassification) onDetection) {
    _onDetection = onDetection;
    _listening = true;
    // Simulates the periodic on-device inference pass YAMNet would run
    // over a rolling audio buffer. Low probability per tick keeps the
    // demo realistic (most ticks classify ambient noise as "safe").
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (_rnd.nextDouble() < 0.07) {
        final label = safetyRelevantSoundLabels[
            _rnd.nextInt(safetyRelevantSoundLabels.length)];
        final confidence = 0.75 + _rnd.nextDouble() * 0.24;
        _onDetection?.call(SoundClassification(label, confidence));
      }
    });
  }

  @override
  void stop() {
    _timer?.cancel();
    _timer = null;
    _listening = false;
  }

  @override
  void simulateDetection(String label) {
    final confidence = 0.8 + _rnd.nextDouble() * 0.19;
    _onDetection?.call(SoundClassification(label, confidence));
  }
}
