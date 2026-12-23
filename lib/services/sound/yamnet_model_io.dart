import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import 'yamnet_model.dart';

SoundModel? createYamnetModel() => _YamnetTflite();

class _YamnetTflite implements SoundModel {
  Interpreter? _interpreter;
  IsolateInterpreter? _isolate;
  int _classes = 521;

  @override
  Future<void> load() async {
    if (_isolate != null) return;
    final interpreter = await Interpreter.fromAsset('assets/sound/yamnet.tflite',
        options: InterpreterOptions()..threads = 2);
    _classes = interpreter.getOutputTensor(0).shape.last;
    _interpreter = interpreter;
    // Inference runs on its own isolate so the UI never stutters.
    _isolate = await IsolateInterpreter.create(address: interpreter.address);
  }

  @override
  Future<List<double>> run(Float32List window) async {
    final out = [List<double>.filled(_classes, 0)];
    await _isolate!.run(window, out);
    return out[0];
  }

  @override
  void close() {
    _isolate?.close();
    _interpreter?.close();
    _isolate = null;
    _interpreter = null;
  }
}
