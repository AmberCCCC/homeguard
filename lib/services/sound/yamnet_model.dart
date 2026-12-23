// YAMNet, Google's AudioSet sound classifier (521 sound classes), run
// on-device with TensorFlow Lite -- the model Section 2.3.4 specifies.
// Audio never leaves the phone.
//
// Input: 15600 samples (0.975 s) of 16 kHz mono audio in -1..1.
// Output: one score per class in assets/sound/yamnet_class_map.csv.
//
// On Android/iOS it runs with TensorFlow Lite (tflite_flutter); in the
// browser with MediaPipe's WebAssembly audio classifier.

import 'dart:typed_data';

import 'yamnet_model_stub.dart'
    if (dart.library.ffi) 'yamnet_model_io.dart'
    if (dart.library.js_interop) 'yamnet_model_web.dart' as impl;

const int kYamnetSampleRate = 16000;
const int kYamnetWindow = 15600;

abstract class SoundModel {
  /// Loads the model; throws if it can't run on this device.
  Future<void> load();

  /// Scores for one [kYamnetWindow]-sample window.
  Future<List<double>> run(Float32List window);

  void close();
}

/// The on-device YAMNet model for this platform (null where neither
/// TensorFlow Lite nor the browser can run it).
SoundModel? createYamnetModel() => impl.createYamnetModel();
