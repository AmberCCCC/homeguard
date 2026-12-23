// YAMNet in the browser: the same yamnet.tflite asset, run by Google's
// MediaPipe Audio Classifier (WebAssembly), loaded from the jsDelivr CDN
// the first time Sound Guardian starts.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'yamnet_model.dart';

SoundModel? createYamnetModel() => _YamnetMediaPipe();

const _cdn = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-audio@1.1.1';

class _YamnetMediaPipe implements SoundModel {
  JSObject? _classifier;
  final int _classes = 521;

  @override
  Future<void> load() async {
    if (_classifier != null) return;
    final module = await importModule('$_cdn/audio_bundle.mjs'.toJS).toDart;
    final resolver = module['FilesetResolver'] as JSObject;
    final fileset = await resolver
        .callMethod<JSPromise<JSObject>>('forAudioTasks'.toJS, '$_cdn/wasm'.toJS)
        .toDart;
    final options = {
      'baseOptions': {
        'modelAssetPath': ui_web.assetManager.getAssetUrl('assets/sound/yamnet.tflite'),
      },
      // Every class's score, so SoundEventDetector sees the full picture.
      'maxResults': -1,
      'scoreThreshold': 0.0,
    }.jsify();
    final classifier = module['AudioClassifier'] as JSObject;
    _classifier = await classifier
        .callMethod<JSPromise<JSObject>>('createFromOptions'.toJS, fileset, options)
        .toDart;
  }

  @override
  Future<List<double>> run(Float32List window) async {
    final results = _classifier!
        .callMethod<JSArray<JSObject>>('classify'.toJS, window.toJS, kYamnetSampleRate.toJS)
        .toDart;
    final scores = List<double>.filled(_classes, 0);
    if (results.isEmpty) return scores;
    // One result per 0.975 s of audio: the window is exactly one.
    final heads = (results.first['classifications'] as JSArray<JSObject>).toDart;
    if (heads.isEmpty) return scores;
    for (final c in (heads.first['categories'] as JSArray<JSObject>).toDart) {
      final i = (c['index'] as JSNumber).toDartInt;
      if (i >= 0 && i < _classes) scores[i] = (c['score'] as JSNumber).toDartDouble;
    }
    return scores;
  }

  @override
  void close() {
    _classifier?.callMethod<JSAny?>('close'.toJS);
    _classifier = null;
  }
}
