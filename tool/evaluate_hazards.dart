// Evaluates the AI Safety Inspector against hand-labelled photos and
// compares AI models -- precision / recall / F1 of hazard detection, how
// accurately hazards are boxed on the photo, severity agreement and the
// Safety Score error -- using the app's own vision services.
//
//   dart run tool/evaluate_hazards.dart [options]
//
//   --labels <file>   labels file from eval/annotate.html
//                     (default eval/labels.json; photos resolve relative to it)
//   --models <a,b>    models to compare (default: the three Gemini models,
//                     plus Groq's qwen/qwen3.8-27b when a Groq key is set,
//                     plus claude-opus-5-5 when CLAUDE_API_KEY is set).
//                     Model ids containing "/" run on Groq.
//   --runs <n>        analyse every photo n times (AI answers vary between
//                     runs; default 1)
//   --delay <s>       pause between API calls, for free-tier rate limits
//                     (default 3)
//   --out <dir>       results folder (default eval/results)
//   --fresh           ignore cached answers and call the AI again
//
// Answers are cached per model/photo/run in <out>/cache, so an
// interrupted run (or a rate limit) can simply be restarted. The Gemini
// and Groq keys come from GEMINI_API_KEY / GROQ_API_KEY or
// lib/config/local_secrets.dart.
//
// Writes <out>/report.md (tables for the FYP report), <out>/summary.csv
// and <out>/report.html (labelled vs predicted boxes on every photo).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:homeguard_ai/config/local_secrets.dart';
import 'package:homeguard_ai/eval/hazard_metrics.dart';
import 'package:homeguard_ai/services/ai_vision_service.dart';
import 'package:homeguard_ai/services/gemini_vision_service.dart';
import 'package:homeguard_ai/services/groq_vision_service.dart';
import 'package:homeguard_ai/services/hazard_categories.dart';

const _claudeModel = 'claude-opus-5-5';

Future<void> main(List<String> args) async {
  String opt(String name, String fallback) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
  }

  final labelsFile = File(opt('labels', 'eval/labels.json'));
  final outDir = Directory(opt('out', 'eval/results'));
  final runs = int.parse(opt('runs', '1'));
  final delay = Duration(milliseconds: (double.parse(opt('delay', '3')) * 1000).round());
  final fresh = args.contains('--fresh');
  final geminiKey = Platform.environment['GEMINI_API_KEY'] ??
      (kBuiltInAiApiKey.startsWith('sk-ant-') ? '' : kBuiltInAiApiKey);
  final claudeKey = Platform.environment['CLAUDE_API_KEY'] ?? '';
  final groqKey = Platform.environment['GROQ_API_KEY'] ?? kGroqApiKey;
  final models = opt(
    'models',
    [
      ...GeminiVisionService.models,
      if (groqKey.isNotEmpty) GroqVisionService.defaultModel,
      if (claudeKey.isNotEmpty) _claudeModel,
    ].join(','),
  ).split(',').map((m) => m.trim()).where((m) => m.isNotEmpty).toList();

  if (!labelsFile.existsSync()) {
    stderr.writeln('No labels file at ${labelsFile.path}. Label your photos with '
        'eval/annotate.html and save the export there (see eval/README.md).');
    exit(1);
  }
  final dataset = _loadLabels(labelsFile);
  if (dataset.isEmpty) {
    stderr.writeln('${labelsFile.path} has no labelled photos yet.');
    exit(1);
  }
  for (final m in models) {
    if (m.startsWith('claude') && claudeKey.isEmpty) {
      stderr.writeln('$m needs CLAUDE_API_KEY.');
      exit(1);
    }
    if (_isGroq(m) && groqKey.isEmpty) {
      stderr.writeln('$m needs GROQ_API_KEY or kGroqApiKey in lib/config/local_secrets.dart.');
      exit(1);
    }
    if (m.startsWith('gemini') && geminiKey.isEmpty) {
      stderr.writeln('$m needs GEMINI_API_KEY or a Gemini key in lib/config/local_secrets.dart.');
      exit(1);
    }
  }

  stdout.writeln('${dataset.length} photo(s), '
      '${dataset.fold<int>(0, (s, d) => s + d.labels.length)} labelled hazard(s), '
      '${models.length} model(s), $runs run(s) each.');

  final cacheDir = Directory('${outDir.path}/cache')..createSync(recursive: true);
  final results = <String, List<ImageRun>>{};
  for (final model in models) {
    final AIVisionService service = model.startsWith('claude')
        ? ClaudeVisionService(claudeKey)
        : _isGroq(model)
            ? GroqVisionService(groqKey, model: model)
            : GeminiVisionService(geminiKey, modelChain: [model]);
    final list = results[model] = [];
    for (final item in dataset) {
      for (var run = 1; run <= runs; run++) {
        final cache = File('${cacheDir.path}/${_safe(model)}/${_safe(item.file)}__$run.json');
        ImageRun? result;
        if (!fresh && cache.existsSync()) {
          final j = jsonDecode(cache.readAsStringSync()) as Map<String, dynamic>;
          result = ImageRun(
            item.file,
            item.labels,
            [for (final h in j['preds'] as List) EvalHazard.fromJson(h as Map<String, dynamic>)],
            (j['seconds'] as num).toDouble(),
          );
          stdout.writeln('  $model  ${item.file} #$run  (cached)');
        } else {
          stdout.write('  $model  ${item.file} #$run ... ');
          final sw = Stopwatch()..start();
          final detected = await service.analyseRoomImage(
              roomType: item.roomType, imageBytes: item.bytes);
          final seconds = sw.elapsedMilliseconds / 1000;
          if (service.lastSource == 'offline-demo') {
            final why = service.lastFailure ?? 'unknown error';
            stdout.writeln('FAILED: $why');
            result = ImageRun(item.file, item.labels, null, seconds, error: why);
          } else {
            final preds = [
              for (final d in detected)
                EvalHazard(
                    category: d.category ?? 'other',
                    severity: d.severity,
                    box: d.imageBox,
                    name: d.type),
            ];
            cache
              ..createSync(recursive: true)
              ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert({
                'model': model,
                'image': item.file,
                'run': run,
                'seconds': seconds,
                'preds': [for (final p in preds) p.toJson()],
              }));
            stdout.writeln('${preds.length} hazard(s), ${seconds.toStringAsFixed(1)}s');
            result = ImageRun(item.file, item.labels, preds, seconds);
          }
          await Future<void>.delayed(delay);
        }
        list.add(result);
      }
    }
  }

  final metrics = [for (final m in models) aggregate(m, results[m]!)];
  outDir.createSync(recursive: true);
  File('${outDir.path}/report.md').writeAsStringSync(_markdown(dataset, metrics, runs));
  File('${outDir.path}/summary.csv').writeAsStringSync(_csv(metrics));
  File('${outDir.path}/report.html').writeAsStringSync(_html(dataset, models, results));

  stdout.writeln('\n${_summaryTable(metrics)}');
  stdout.writeln('Reports written to ${outDir.path}/report.md, summary.csv and report.html');
}

class _Item {
  final String file;
  final String roomType;
  final List<EvalHazard> labels;
  final Uint8List bytes;
  final String absolutePath;
  _Item(this.file, this.roomType, this.labels, this.bytes, this.absolutePath);
}

List<_Item> _loadLabels(File labelsFile) {
  final j = jsonDecode(labelsFile.readAsStringSync()) as Map<String, dynamic>;
  final base = labelsFile.parent.path;
  final items = <_Item>[];
  for (final e in (j['images'] as List).cast<Map<String, dynamic>>()) {
    final file = e['file'] as String;
    var img = File('$base/images/$file');
    if (!img.existsSync()) img = File('$base/$file');
    if (!img.existsSync()) {
      stderr.writeln('Skipping $file: photo not found in $base/images/');
      continue;
    }
    final labels = [
      for (final h in (e['hazards'] as List? ?? []).cast<Map<String, dynamic>>())
        EvalHazard.fromJson(h),
    ];
    for (final l in labels) {
      if (!kHazardCategories.containsKey(l.category)) {
        stderr.writeln('$file: unknown category "${l.category}"');
        exit(1);
      }
    }
    items.add(_Item(file, e['roomType'] as String? ?? 'Other', labels, img.readAsBytesSync(),
        img.absolute.path));
  }
  return items;
}

bool _isGroq(String model) => model.contains('/');

String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
String _pct(double v) => '${(v * 100).toStringAsFixed(1)}%';

String _summaryTable(List<ModelMetrics> metrics) {
  final b = StringBuffer()
    ..writeln('| Model | Photos (failed) | Precision | Recall | F1 | Box accuracy | Mean IoU '
        '| Severity exact | Severity ±1 | Score MAE | Avg time |')
    ..writeln('|---|---|---|---|---|---|---|---|---|---|---|');
  for (final m in metrics) {
    b.writeln('| ${m.model} | ${m.images} (${m.failures}) | ${_pct(m.precision)} | '
        '${_pct(m.recall)} | ${_pct(m.f1)} | ${_pct(m.locAccuracy)} (${m.locHits}/${m.locPairs}) | '
        '${m.meanIou.toStringAsFixed(2)} | ${_pct(m.severityExact)} | ${_pct(m.severityWithin1)} | '
        '${m.scoreMae.toStringAsFixed(1)} | ${m.avgSeconds.toStringAsFixed(1)}s |');
  }
  return b.toString();
}

String _markdown(List<_Item> dataset, List<ModelMetrics> metrics, int runs) {
  final rooms = <String, int>{};
  for (final d in dataset) {
    rooms[d.roomType] = (rooms[d.roomType] ?? 0) + 1;
  }
  final labelCount = dataset.fold<int>(0, (s, d) => s + d.labels.length);
  final ok = metrics.where((m) => m.images > m.failures).toList()
    ..sort((a, b) => b.f1.compareTo(a.f1));
  final cats = {for (final m in metrics) ...m.perCategory.keys}.toList()..sort();

  final b = StringBuffer()
    ..writeln('# AI Safety Inspector — evaluation report')
    ..writeln()
    ..writeln('Generated ${DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}.')
    ..writeln()
    ..writeln('**Dataset:** ${dataset.length} hand-labelled photo(s) '
        '(${rooms.entries.map((e) => '${e.value} ${e.key}').join(', ')}), '
        '$labelCount labelled hazard(s). Each photo analysed $runs time(s) per model.')
    ..writeln()
    ..writeln('## Results')
    ..writeln()
    ..write(_summaryTable(metrics))
    ..writeln();
  if (ok.isNotEmpty) {
    b.writeln('**Best F1:** ${ok.first.model} (${_pct(ok.first.f1)}).');
    b.writeln();
  }
  b
    ..writeln('## Recall per hazard category')
    ..writeln()
    ..writeln('Labelled hazards of each category that the model found.')
    ..writeln()
    ..writeln('| Category | Labelled | ${metrics.map((m) => m.model).join(' | ')} |')
    ..writeln('|---|---|${metrics.map((_) => '---').join('|')}|');
  for (final c in cats) {
    final labelled = metrics
        .map((m) => m.perCategory[c]?.labelled ?? 0)
        .fold<int>(0, (a, v) => v > a ? v : a);
    b.writeln('| $c | ${labelled ~/ runs} | ${metrics.map((m) {
      final pc = m.perCategory[c];
      return pc == null || pc.labelled == 0 ? '–' : _pct(pc.found / pc.labelled);
    }).join(' | ')} |');
  }
  b
    ..writeln()
    ..writeln('## Method')
    ..writeln()
    ..writeln('- **Matching:** per photo, a predicted hazard is a true positive when the photo has '
        'a labelled hazard of the same category (each label matched at most once; when several '
        'pairings are possible, the pairs whose boxes overlap most are taken first). Unmatched '
        'predictions are false positives, unmatched labels are missed hazards (false negatives).')
    ..writeln('- **Precision** = TP / (TP + FP): how many reported hazards were real. '
        '**Recall** = TP / (TP + FN): how many real hazards were found. **F1** = their harmonic mean.')
    ..writeln('- **Box accuracy:** for matched hazards that both have a box, the share where the '
        'boxes overlap with IoU ≥ $kLocIouThreshold or the predicted box\'s centre lies inside the '
        'labelled box. **Mean IoU** = average intersection-over-union of those boxes. Missing safety '
        'equipment (no smoke alarm / extinguisher) has no box and is excluded.')
    ..writeln('- **Severity exact / ±1:** matched hazards with the same severity, or at most one '
        'level apart (low / moderate / high / critical).')
    ..writeln('- **Score MAE:** mean absolute difference between the Safety Score computed from '
        'the labels and from the model\'s findings (100 minus 4 / 9 / 16 / 26 per low / moderate / '
        'high / critical hazard), per photo.')
    ..writeln('- **Failures:** photos where the API returned an error (e.g. model busy); they are '
        'excluded from the accuracy figures and shown in brackets.')
    ..writeln('- AI answers vary between runs; use `--runs 3` or more for steadier figures.');
  return b.toString();
}

String _csv(List<ModelMetrics> metrics) {
  final b = StringBuffer('model,photos,failed,tp,fp,fn,precision,recall,f1,box_accuracy,mean_iou,'
      'severity_exact,severity_within1,score_mae,avg_seconds\n');
  for (final m in metrics) {
    b.writeln([
      m.model, m.images, m.failures, m.tp, m.fp, m.fn,
      m.precision.toStringAsFixed(4), m.recall.toStringAsFixed(4), m.f1.toStringAsFixed(4),
      m.locAccuracy.toStringAsFixed(4), m.meanIou.toStringAsFixed(4),
      m.severityExact.toStringAsFixed(4), m.severityWithin1.toStringAsFixed(4),
      m.scoreMae.toStringAsFixed(2), m.avgSeconds.toStringAsFixed(2),
    ].join(','));
  }
  return b.toString();
}

String _esc(String s) => const HtmlEscape().convert(s);

String _html(List<_Item> dataset, List<String> models, Map<String, List<ImageRun>> results) {
  String boxDiv(EvalHazard h, String cls, String tag) {
    final b = h.box!;
    return '<div class="box $cls" style="left:${b[0] * 100}%;top:${b[1] * 100}%;'
        'width:${(b[2] - b[0]) * 100}%;height:${(b[3] - b[1]) * 100}%">'
        '<span>${_esc(tag)}</span></div>';
  }

  final b = StringBuffer()
    ..writeln('<!doctype html><html><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>Inspector evaluation</title><style>'
        ':root{--ink:#1f2328;--muted:#6b7280;--bg:#f6f5f1;--card:#fff}'
        'body{margin:0;padding:16px;font:14px/1.45 system-ui,sans-serif;background:var(--bg);color:var(--ink)}'
        'h1{font-size:20px}h2{font-size:16px;margin:28px 0 8px}'
        '.legend span{display:inline-block;margin-right:14px}'
        '.legend i{display:inline-block;width:12px;height:12px;margin-right:4px;vertical-align:-1px}'
        '.row{display:flex;gap:12px;overflow-x:auto;padding-bottom:6px}'
        '.cell{flex:0 0 360px;background:var(--card);border-radius:10px;padding:10px}'
        '.cell h3{font-size:13px;margin:0 0 6px}'
        '.photo{position:relative}.photo img{display:block;width:100%;border-radius:6px}'
        '.box{position:absolute;box-sizing:border-box;border:2px solid}'
        '.box span{position:absolute;top:-1px;left:-1px;font-size:10px;color:#fff;padding:0 3px}'
        '.label{border-color:#16a34a;border-style:dashed}.label span{background:#16a34a}'
        '.tp{border-color:#2563eb}.tp span{background:#2563eb}'
        '.fp{border-color:#dc2626}.fp span{background:#dc2626}'
        'ul{margin:6px 0 0;padding-left:18px;font-size:12px}'
        '.ok{color:#2563eb}.bad{color:#dc2626}.miss{color:#b45309}.muted{color:var(--muted)}'
        '</style></head><body><h1>AI Safety Inspector — labelled vs predicted</h1>'
        '<p class="legend"><span><i style="border:2px dashed #16a34a"></i>Your label</span>'
        '<span><i style="background:#2563eb"></i>Correct finding (TP)</span>'
        '<span><i style="background:#dc2626"></i>False positive</span>'
        '<span class="miss">Missed = label the model did not find</span></p>');
  for (final item in dataset) {
    final src = Uri.file(item.absolutePath).toString();
    b.writeln('<h2>${_esc(item.file)} <span class="muted">(${_esc(item.roomType)}, '
        '${item.labels.length} label(s))</span></h2><div class="row">');
    // Labels only.
    b.write('<div class="cell"><h3>Your labels</h3><div class="photo"><img src="$src" alt="">');
    for (final l in item.labels.where((l) => l.box != null)) {
      b.write(boxDiv(l, 'label', l.category));
    }
    b.write('</div><ul>');
    for (final l in item.labels) {
      b.write('<li>${_esc(l.category)} · ${l.severity}${l.box == null ? ' · no box' : ''}</li>');
    }
    b.writeln('</ul></div>');
    for (final model in models) {
      final run = results[model]!.firstWhere((r) => r.image == item.file);
      b.write('<div class="cell"><h3>${_esc(model)}</h3>');
      if (run.preds == null) {
        b.writeln('<p class="bad">Failed: ${_esc(run.error ?? '')}</p></div>');
        continue;
      }
      final m = matchImage(item.labels, run.preds!);
      b.write('<div class="photo"><img src="$src" alt="">');
      for (final l in item.labels.where((l) => l.box != null)) {
        b.write(boxDiv(l, 'label', ''));
      }
      for (final p in m.matched.where((p) => p.pred.box != null)) {
        b.write(boxDiv(p.pred, 'tp', p.pred.category));
      }
      for (final p in m.falsePositives.where((p) => p.box != null)) {
        b.write(boxDiv(p, 'fp', p.category));
      }
      b.write('</div><ul>');
      for (final p in m.matched) {
        final iou = p.iouValue;
        b.write('<li class="ok">✓ ${_esc(p.pred.name ?? p.pred.category)} '
            '<span class="muted">(${p.pred.category}, ${p.pred.severity}'
            '${iou == null ? '' : ', IoU ${iou.toStringAsFixed(2)}'})</span></li>');
      }
      for (final p in m.falsePositives) {
        b.write('<li class="bad">✗ ${_esc(p.name ?? p.category)} '
            '<span class="muted">(${p.category}, ${p.severity})</span></li>');
      }
      for (final l in m.missed) {
        b.write('<li class="miss">missed: ${_esc(l.category)}</li>');
      }
      b.writeln('</ul><p class="muted">${run.seconds.toStringAsFixed(1)}s</p></div>');
    }
    b.writeln('</div>');
  }
  b.writeln('</body></html>');
  return b.toString();
}
