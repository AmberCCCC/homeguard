// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';
import 'package:homeguard_ai/services/sound/sound_event_detector.dart';

// Step 2 of the Sound Guardian accuracy evaluation (see eval/README.md):
// runs the app's own SoundEventDetector on the YAMNet scores of the clips
// scored by tool/sound_eval_scores.py, and reports recall and false alarms.
//
//   dart run tool/evaluate_sound.dart <scores.json> [sensitivity] [folds]
//
// [folds]: ESC-50 folds to include, e.g. 45 for the held-out ones.
void main(List<String> args) {
  final names = File('assets/sound/yamnet_class_map.csv')
      .readAsLinesSync()
      .skip(1)
      .where((l) => l.trim().isNotEmpty)
      .map((l) {
    final rest = l.substring(l.indexOf(',', l.indexOf(',') + 1) + 1).trim();
    return rest.startsWith('"') ? rest.substring(1, rest.length - 1) : rest;
  }).toList();
  final sensitivity = args.length > 1 ? double.parse(args[1]) : 1.0;
  final folds = args.length > 2 ? args[2] : '12345';
  final clips = (jsonDecode(File(args[0]).readAsStringSync()) as List)
      .where((c) => folds.contains((c['file'] as String)[0]))
      .toList();
  const expected = {
    'glass_breaking': 'Glass breaking',
    'siren': 'Siren',
    'crying_baby': 'Baby crying',
  };

  final perCat = <String, List<int>>{}; // category -> [clips, alerted, correct]
  final wrong = <String>[];
  for (final c in clips.cast<Map>()) {
    final cat = c['category'] as String;
    final events = SoundEventDetector(names, sensitivity: sensitivity);
    final t0 = DateTime(2026);
    final labels = <String>{};
    final windows = (c['windows'] as List).cast<List>();
    for (var i = 0; i < windows.length; i++) {
      final s = windows[i].map((v) => (v as num).toDouble()).toList();
      for (final e in events.onScores(s, t0.add(Duration(milliseconds: 500 * i)))) {
        labels.add(e.label);
      }
    }
    final r = perCat.putIfAbsent(cat, () => [0, 0, 0]);
    r[0]++;
    if (labels.isNotEmpty) r[1]++;
    final want = expected[cat];
    if (want != null && labels.contains(want)) r[2]++;
    if (labels.isNotEmpty && (want == null || !labels.contains(want)) ||
        want != null && !labels.contains(want)) {
      wrong.add('  $cat ${c['file']}: ${labels.isEmpty ? '(nothing)' : labels.join(', ')}');
    }
  }

  print('sensitivity $sensitivity');
  var tp = 0, pos = 0, fa = 0, neg = 0;
  for (final e in perCat.entries) {
    final want = expected[e.key];
    if (want != null) {
      tp += e.value[2];
      pos += e.value[0];
      print('  ${e.key.padRight(18)} detected ${e.value[2]}/${e.value[0]} as "$want"');
    } else {
      fa += e.value[1];
      neg += e.value[0];
      print('  ${e.key.padRight(18)} false alarms ${e.value[1]}/${e.value[0]}');
    }
  }
  print('recall ${(100 * tp / pos).toStringAsFixed(1)}% ($tp/$pos)   '
      'false-alarm rate ${(100 * fa / neg).toStringAsFixed(1)}% ($fa/$neg)');
  print('misses / false alarms:');
  wrong.forEach(print);
}
