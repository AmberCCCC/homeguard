// Sound Guardian's on-device detection: the YAMNet score -> event logic
// and the audio plumbing.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/services/sound/sound_event_detector.dart';
import 'package:homeguard_ai/services/sound_guardian_service.dart';

void main() {
  group('Sound events from YAMNet scores', () {
    final names = parseYamnetClassMap(File('assets/sound/yamnet_class_map.csv').readAsStringSync());
    List<double> scores(Map<String, double> s) {
      final out = List<double>.filled(names.length, 0.01);
      s.forEach((k, v) => out[names.indexOf(k)] = v);
      return out;
    }

    test('only sounds a microphone can recognise are monitored', () {
      expect(safetyRelevantSoundLabels,
          ['Glass breaking', 'Siren', 'Smoke / fire alarm', 'Screaming', 'Baby crying',
           'Dog barking', 'Door knock']);
    });

    test('the class map loads all 521 YAMNet classes, quoted names included', () {
      expect(names, hasLength(521));
      expect(names[20], 'Baby cry, infant cry');
      expect(names[437], 'Shatter');
      for (final e in kSoundEvents) {
        expect(e.classes, isNotEmpty);
        for (final c in e.classes.keys) {
          expect(names, contains(c), reason: 'unknown class "$c" for ${e.label}');
        }
      }
    });

    test('a sudden sound (breaking glass) alerts on a single window', () {
      final d = SoundEventDetector(names);
      final out = d.onScores(scores({'Shatter': 0.6}), DateTime(2026));
      expect(out.single.label, 'Glass breaking');
      expect(out.single.confidence, greaterThan(0.7));
    });

    test('a continuous sound (siren) needs 2 of the last 4 windows', () {
      final d = SoundEventDetector(names);
      final t = DateTime(2026);
      expect(d.onScores(scores({'Siren': 0.5}), t), isEmpty);
      expect(d.onScores(scores({}), t), isEmpty);
      expect(d.onScores(scores({'Siren': 0.5}), t).single.label, 'Siren');
    });

    test('scores below the threshold, and unrelated sounds, raise nothing', () {
      final d = SoundEventDetector(names);
      for (var i = 0; i < 5; i++) {
        expect(
            d.onScores(scores({'Shatter': 0.1, 'Speech': 0.9, 'Chink, clink': 0.8, 'Glass': 0.6}),
                DateTime(2026)),
            isEmpty);
      }
    });

    test('a crying baby is reported as crying, not also as screaming', () {
      final d = SoundEventDetector(names);
      final t = DateTime(2026);
      final cry = {'Baby cry, infant cry': 0.5, 'Crying, sobbing': 0.6, 'Screaming': 0.45};
      expect(d.onScores(scores(cry), t), isEmpty);
      expect(d.onScores(scores(cry), t).map((c) => c.label), ['Baby crying']);
    });

    test('one event raises one alert, then waits out the cooldown', () {
      final d = SoundEventDetector(names, cooldown: const Duration(seconds: 45));
      final t = DateTime(2026);
      expect(d.onScores(scores({'Screaming': 0.7}), t), hasLength(1));
      expect(d.onScores(scores({'Screaming': 0.7}), t.add(const Duration(seconds: 10))), isEmpty);
      expect(d.onScores(scores({'Screaming': 0.7}), t.add(const Duration(seconds: 50))), hasLength(1));
    });

    test('higher sensitivity catches weaker sounds', () {
      expect(SoundEventDetector(names).onScores(scores({'Shatter': 0.2}), DateTime(2026)), isEmpty);
      expect(
          SoundEventDetector(names, sensitivity: 1.4)
              .onScores(scores({'Shatter': 0.2}), DateTime(2026)),
          hasLength(1));
    });
  });

  test('16-bit PCM is decoded, carrying a split sample across chunks', () {
    final bytes = Uint8List.fromList([0x00, 0x40, 0x00, 0xC0, 0xFF]); // 0.5, -0.5, (half)
    expect(pcm16ToFloat(bytes), [0.5, -0.5]);
    expect(pcm16ToFloat(Uint8List.fromList([0x7F]), 0xFF), [32767 / 32768]);
  });

  test('the ESC-50 test recordings decode to 5 s of 16 kHz audio', () {
    for (final f in Directory('test/fixtures/sound_samples').listSync().whereType<File>()) {
      if (!f.path.endsWith('.wav')) continue;
      final x = decodeWav(f.readAsBytesSync());
      expect(x.length, 80000, reason: f.path);
      expect(x.any((v) => v.abs() > 0.05), isTrue, reason: '${f.path} is silent');
    }
  });

  test('WAV at another rate or in stereo is converted to 16 kHz mono', () {
    // 0.1 s of stereo 32 kHz: left 0.5, right -0.5 -> mono 0.
    final frames = 3200;
    final data = ByteData(frames * 4);
    for (var i = 0; i < frames; i++) {
      data.setInt16(i * 4, 16384, Endian.little);
      data.setInt16(i * 4 + 2, -16384, Endian.little);
    }
    final header = ByteData(44)
      ..setUint32(4, 36 + frames * 4, Endian.little)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 2, Endian.little)
      ..setUint32(24, 32000, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(40, frames * 4, Endian.little);
    final bytes = Uint8List.fromList([
      ...header.buffer.asUint8List(),
      ...data.buffer.asUint8List(),
    ]);
    for (final (at, tag) in [(0, 'RIFF'), (8, 'WAVE'), (12, 'fmt '), (36, 'data')]) {
      bytes.setRange(at, at + 4, tag.codeUnits);
    }
    final x = decodeWav(bytes);
    expect(x.length, 1600);
    expect(x.every((v) => v.abs() < 1e-6), isTrue);
  });

  test('a simulated detection reaches the alert handler and the live view', () async {
    final service = MockSoundGuardianService();
    final heard = <String>[];
    await service.start((c) => heard.add(c.label));
    service.simulateDetection('Siren');
    expect(heard, ['Siren']);
  });
}
