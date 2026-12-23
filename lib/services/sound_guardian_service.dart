// Sound Guardian backend (Section 2.3.4 / Use Case 4.3.7).
//
// Listens to the device's microphone (or a chosen input such as a
// headset or USB mic) in real time and recognises safety-relevant
// sounds entirely on-device:
//   - YAMNet classifies a rolling ~1 s window of audio every 0.5 s into
//     521 AudioSet sound classes (TensorFlow Lite on phones, MediaPipe
//     WebAssembly in the browser);
//   - SoundEventDetector turns its scores into detections, with
//     per-event thresholds, smoothing over consecutive windows, and a
//     cooldown.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:record/record.dart';

import 'sound/sound_event_detector.dart';
import 'sound/yamnet_model.dart';

export 'sound/sound_event_detector.dart'
    show SoundClassification, safetyRelevantSoundLabels, isDangerSound;
export 'package:record/record.dart' show InputDevice;

/// What Sound Guardian is hearing right now, for the live view.
class SoundLiveState {
  final bool listening;

  /// Input loudness in dBFS (-90 = silence, 0 = maximum).
  final double levelDb;

  /// The classifier's strongest classes in the latest window.
  final List<({String label, double score})> hearing;

  /// The most recent detection, for the live view to highlight.
  final SoundClassification? lastDetection;
  final DateTime? lastDetectionAt;

  /// True while a sample recording is being analysed.
  final bool analysing;

  /// How sounds are being recognised, e.g. "YAMNet on-device".
  final String engine;
  final String? inputLabel;
  final String? error;

  const SoundLiveState({
    this.listening = false,
    this.analysing = false,
    this.levelDb = -90,
    this.hearing = const [],
    this.lastDetection,
    this.lastDetectionAt,
    this.engine = '',
    this.inputLabel,
    this.error,
  });

  SoundLiveState copyWith({
    bool? listening,
    bool? analysing,
    double? levelDb,
    List<({String label, double score})>? hearing,
    SoundClassification? lastDetection,
    DateTime? lastDetectionAt,
    String? engine,
    String? inputLabel,
    String? error,
    bool clearError = false,
  }) =>
      SoundLiveState(
        listening: listening ?? this.listening,
        analysing: analysing ?? this.analysing,
        levelDb: levelDb ?? this.levelDb,
        hearing: hearing ?? this.hearing,
        lastDetection: lastDetection ?? this.lastDetection,
        lastDetectionAt: lastDetectionAt ?? this.lastDetectionAt,
        engine: engine ?? this.engine,
        inputLabel: inputLabel ?? this.inputLabel,
        error: clearError ? null : (error ?? this.error),
      );
}

abstract class SoundGuardianService {
  /// Starts listening on [device] (null: the default microphone).
  /// [onDetection] fires whenever a safety-relevant sound is recognised.
  /// Returns null on success, else why listening couldn't start.
  Future<String?> start(void Function(SoundClassification) onDetection, {InputDevice? device});
  Future<void> stop();
  bool get isListening;

  /// Live audio level, what is being heard, and errors.
  ValueListenable<SoundLiveState> get live;

  /// Microphones / audio inputs the device offers.
  Future<List<InputDevice>> inputDevices();

  /// 0.75 (fewer false alarms) .. 1.4 (catches quieter sounds).
  double get sensitivity;
  set sensitivity(double v);

  /// Runs a recording ([samples]: 16 kHz mono, -1..1) through exactly the
  /// recogniser the microphone uses, at real-time pace so [live] shows
  /// what it hears as it goes. Detections go to [onDetection] and are
  /// returned. Throws if the recogniser can't be loaded.
  Future<List<SoundClassification>> analyseRecording(
      Float32List samples, void Function(SoundClassification) onDetection);

  /// Raises a detection by hand, for demonstrating the alert flow.
  void simulateDetection(String label);
}

class LiveSoundGuardianService implements SoundGuardianService {
  /// Classify every 0.5 s (YAMNet's own hop is 0.48 s).
  static const int _hop = kYamnetSampleRate ~/ 2;

  final _live = ValueNotifier(const SoundLiveState());
  AudioRecorder? _recorder;
  StreamSubscription<Uint8List>? _sub;
  void Function(SoundClassification)? _onDetection;

  SoundModel? _model;
  bool _modelReady = false;
  List<String> _classNames = const [];
  SoundEventDetector? _events;
  String? _modelError;
  // Slightly above 1: sounds reach a phone microphone weaker than the
  // clean recordings the thresholds were tuned on.
  double _sensitivity = 1.15;

  final _ring = Float32List(kYamnetWindow);
  int _write = 0;
  int _filled = 0;
  int _sinceClassified = 0;
  bool _busy = false;
  int? _carry; // odd byte left over from the previous chunk
  DateTime _lastUiUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  ValueListenable<SoundLiveState> get live => _live;

  @override
  bool get isListening => _live.value.listening;

  @override
  double get sensitivity => _sensitivity;

  @override
  set sensitivity(double v) {
    _sensitivity = v;
    _events?.sensitivity = v;
  }

  @override
  Future<List<InputDevice>> inputDevices() async {
    try {
      return await (_recorder ??= AudioRecorder()).listInputDevices();
    } catch (_) {
      return const [];
    }
  }

  /// Loads YAMNet once; a failed load is retried on the next start.
  Future<void> _loadModel() async {
    if (_modelReady) return;
    try {
      final csv = await rootBundle.loadString('assets/sound/yamnet_class_map.csv');
      _classNames = parseYamnetClassMap(csv);
      final model = createYamnetModel();
      if (model == null) throw UnsupportedError('not supported on this platform');
      await model.load();
      _model = model;
      _modelReady = true;
      _modelError = null;
      _events = SoundEventDetector(_classNames, sensitivity: _sensitivity);
    } catch (e) {
      debugPrint('Sound Guardian: YAMNet unavailable: $e');
      _modelError = '$e';
    }
  }

  @override
  Future<String?> start(void Function(SoundClassification) onDetection,
      {InputDevice? device}) async {
    await stop();
    _onDetection = onDetection;
    final recorder = _recorder ??= AudioRecorder();
    try {
      if (!await recorder.hasPermission()) {
        return _fail('Microphone permission was denied. Allow microphone access for '
            'Home Safety Inspection System in your device settings, then turn Sound Guardian on again.');
      }
      await _loadModel();
      if (!_modelReady) {
        return _fail('The sound recognition model could not be loaded '
            '(${kIsWeb ? 'check the internet connection -- the browser downloads it on first use' : 'this device may not support it'}): '
            '$_modelError');
      }
      _events?.reset();
      _write = _filled = _sinceClassified = 0;
      _carry = null;
      final stream = await recorder.startStream(RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: kYamnetSampleRate,
        numChannels: 1,
        device: device,
        // Raw sound: gain control and noise suppression are tuned for
        // speech and would flatten sirens and breaking glass.
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
        androidConfig: const AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceRecognition,
          manageBluetooth: true,
        ),
      ));
      _sub = stream.listen(_onAudio, onError: (Object e) {
        _fail('The microphone stopped: $e');
        stop();
      });
      _live.value = SoundLiveState(
        listening: true,
        engine: kIsWeb
            ? 'YAMNet (521 sound classes) running in the browser'
            : 'YAMNet (521 sound classes) running on this device',
        inputLabel: device?.label ?? 'Default microphone',
      );
      return null;
    } catch (e) {
      return _fail('Could not start the microphone: $e');
    }
  }

  String _fail(String why) {
    _live.value = SoundLiveState(error: why, engine: _live.value.engine);
    return why;
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      if (await _recorder?.isRecording() ?? false) await _recorder!.stop();
    } catch (_) {}
    if (_live.value.listening) {
      _live.value = SoundLiveState(engine: _live.value.engine, inputLabel: _live.value.inputLabel);
    }
  }

  void _onAudio(Uint8List bytes) {
    if (bytes.isEmpty) return;
    final total = bytes.length + (_carry == null ? 0 : 1);
    final samples = pcm16ToFloat(bytes, _carry);
    _carry = total.isOdd ? bytes.last : null;
    if (samples.isEmpty) return;
    final now = DateTime.now();

    for (final s in samples) {
      _ring[_write] = s;
      _write = (_write + 1) % kYamnetWindow;
    }
    _filled = min(kYamnetWindow, _filled + samples.length);
    _sinceClassified += samples.length;
    if (_modelReady && !_busy && _filled == kYamnetWindow && _sinceClassified >= _hop) {
      _sinceClassified = 0;
      _classify();
    }

    // The level meter, ~12 times a second.
    if (now.difference(_lastUiUpdate).inMilliseconds >= 80) {
      _lastUiUpdate = now;
      var sum = 0.0;
      for (final s in samples) {
        sum += s * s;
      }
      final rms = sqrt(sum / samples.length);
      _live.value = _live.value.copyWith(
        levelDb: rms <= 0 ? -90 : max(-90.0, 20 * log(rms) / ln10),
      );
    }
  }

  Future<void> _classify() async {
    _busy = true;
    try {
      final window = Float32List(kYamnetWindow);
      // Oldest sample first.
      final tail = kYamnetWindow - _write;
      window.setRange(0, tail, _ring, _write);
      window.setRange(tail, kYamnetWindow, _ring);
      final scores = await _model!.run(window);
      if (!isListening) return;
      _showHearing(scores);
      if (kDebugMode) _logScores(scores);
      for (final c in _events!.onScores(scores, DateTime.now())) {
        _report(c);
      }
    } catch (e) {
      debugPrint('Sound Guardian: classification failed: $e');
    } finally {
      _busy = false;
    }
  }

  /// Debug builds: what each window heard, for tuning on a real device
  /// (read with `adb logcat -s flutter`).
  void _logScores(List<double> scores) {
    final order = List.generate(scores.length, (i) => i)
      ..sort((a, b) => scores[b].compareTo(scores[a]));
    final top = [
      for (final i in order.take(5))
        if (i < _classNames.length && scores[i] >= 0.05)
          '${_classNames[i]}=${scores[i].toStringAsFixed(2)}',
    ];
    if (top.isNotEmpty) debugPrint('HG-SOUND ${top.join(' | ')}');
  }

  void _showHearing(List<double> scores) {
    final order = List.generate(scores.length, (i) => i)
      ..sort((a, b) => scores[b].compareTo(scores[a]));
    _live.value = _live.value.copyWith(hearing: [
      for (final i in order.take(3))
        if (i < _classNames.length) (label: _classNames[i], score: scores[i]),
    ]);
  }

  void _report(SoundClassification c, [void Function(SoundClassification)? to]) {
    _live.value = _live.value.copyWith(lastDetection: c, lastDetectionAt: DateTime.now());
    (to ?? _onDetection)?.call(c);
  }

  @override
  Future<List<SoundClassification>> analyseRecording(
      Float32List samples, void Function(SoundClassification) onDetection) async {
    await _loadModel();
    if (!_modelReady) {
      throw StateError('The sound recognition model could not be loaded: $_modelError');
    }
    // Its own detector, so the live microphone's cooldowns don't apply.
    final events = SoundEventDetector(_classNames, sensitivity: _sensitivity);
    final audio = samples.length >= kYamnetWindow
        ? samples
        : (Float32List(kYamnetWindow)..setRange(0, samples.length, samples));
    final found = <SoundClassification>[];
    _live.value = _live.value.copyWith(analysing: true, hearing: const []);
    try {
      for (var start = 0; start + kYamnetWindow <= audio.length; start += _hop) {
        final scores =
            await _model!.run(Float32List.fromList(audio.sublist(start, start + kYamnetWindow)));
        _showHearing(scores);
        for (final c in events.onScores(scores, DateTime.now())) {
          found.add(c);
          _report(c, onDetection);
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    } finally {
      _live.value = _live.value.copyWith(analysing: false);
    }
    return found;
  }

  @override
  void simulateDetection(String label) {
    _report(SoundClassification(label, 0.9, source: 'Simulated'));
  }
}

/// 16-bit little-endian PCM to samples in -1..1. [carry] is a low byte
/// left over from the previous chunk.
Float32List pcm16ToFloat(Uint8List bytes, [int? carry]) {
  final data = carry == null
      ? bytes
      : (Uint8List(bytes.length + 1)
        ..[0] = carry
        ..setRange(1, bytes.length + 1, bytes));
  final n = data.length ~/ 2;
  final view = ByteData.sublistView(data);
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    out[i] = view.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return out;
}

/// The samples of a 16-bit PCM WAV file as 16 kHz mono in -1..1 (other
/// rates are resampled, stereo is mixed down).
Float32List decodeWav(Uint8List bytes) {
  final view = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));
  if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw const FormatException('Not a WAV file');
  }
  var channels = 1, rate = kYamnetSampleRate, bits = 16;
  Uint8List? data;
  for (var at = 12; at + 8 <= bytes.length;) {
    final size = view.getUint32(at + 4, Endian.little);
    final body = at + 8;
    if (tag(at) == 'fmt ') {
      channels = view.getUint16(body + 2, Endian.little);
      rate = view.getUint32(body + 4, Endian.little);
      bits = view.getUint16(body + 14, Endian.little);
    } else if (tag(at) == 'data') {
      data = bytes.sublist(body, min(bytes.length, body + size));
    }
    at = body + size + (size.isOdd ? 1 : 0);
  }
  if (data == null || bits != 16) throw const FormatException('Only 16-bit PCM WAV is supported');
  final interleaved = pcm16ToFloat(data);
  final frames = interleaved.length ~/ channels;
  final mono = Float32List(frames);
  for (var i = 0; i < frames; i++) {
    var sum = 0.0;
    for (var c = 0; c < channels; c++) {
      sum += interleaved[i * channels + c];
    }
    mono[i] = sum / channels;
  }
  if (rate == kYamnetSampleRate) return mono;
  final out = Float32List((frames * kYamnetSampleRate / rate).floor());
  for (var i = 0; i < out.length; i++) {
    final pos = i * rate / kYamnetSampleRate;
    final j = pos.floor();
    final f = pos - j;
    out[i] = mono[j] * (1 - f) + (j + 1 < frames ? mono[j + 1] : 0) * f;
  }
  return out;
}

/// The display names from yamnet_class_map.csv ("index,mid,display_name"),
/// in class order.
List<String> parseYamnetClassMap(String csv) {
  final names = <String>[];
  for (final line in csv.split('\n').skip(1)) {
    final row = line.trim();
    if (row.isEmpty) continue;
    final first = row.indexOf(',');
    final second = row.indexOf(',', first + 1);
    var name = row.substring(second + 1);
    if (name.startsWith('"') && name.endsWith('"')) name = name.substring(1, name.length - 1);
    names.add(name);
  }
  return names;
}

/// A stand-in that never listens, for tests and devices without audio:
/// detections only come from [simulateDetection].
class MockSoundGuardianService implements SoundGuardianService {
  void Function(SoundClassification)? _onDetection;
  final _live = ValueNotifier(const SoundLiveState(engine: 'Simulation only'));

  @override
  double sensitivity = 1.0;

  @override
  ValueListenable<SoundLiveState> get live => _live;

  @override
  bool get isListening => _live.value.listening;

  @override
  Future<List<InputDevice>> inputDevices() async => const [];

  @override
  Future<String?> start(void Function(SoundClassification) onDetection,
      {InputDevice? device}) async {
    _onDetection = onDetection;
    _live.value = _live.value.copyWith(listening: true);
    return null;
  }

  @override
  Future<void> stop() async => _live.value = _live.value.copyWith(listening: false);

  @override
  Future<List<SoundClassification>> analyseRecording(
          Float32List samples, void Function(SoundClassification) onDetection) async =>
      const [];

  @override
  void simulateDetection(String label) =>
      _onDetection?.call(SoundClassification(label, 0.9, source: 'Simulated'));
}
