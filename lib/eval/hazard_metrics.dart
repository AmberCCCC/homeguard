// Accuracy metrics for the AI Safety Inspector, comparing its findings
// on a photo with hand-made labels for the same photo. Used by
// tool/evaluate_hazards.dart; pure Dart so it can be unit-tested.
//
// Matching, per photo: a predicted hazard matches a labelled one of the
// same category (each label at most once). Where several pairings are
// possible, pairs whose boxes overlap most (IoU) are taken first.
// Matched = true positive; unmatched predictions = false positives;
// unmatched labels = false negatives (missed hazards).
//
// Localisation, for matched pairs that both have a box: a "hit" when the
// boxes overlap with IoU >= [kLocIouThreshold], or the predicted box's
// centre falls inside the labelled box (hazard regions such as "blinds
// near the hob" have fuzzy extents, so a centre hit counts too).

import 'dart:math';

import '../models/models.dart';

const double kLocIouThreshold = 0.3;

const _severityOrder = ['low', 'moderate', 'high', 'critical'];

/// One hazard, labelled or predicted. [box] is [x0, y0, x1, y1] as 0..1
/// fractions of the photo, or null when it has no place in the photo.
class EvalHazard {
  final String category;
  final String severity;
  final List<double>? box;
  final String? name;

  const EvalHazard({required this.category, required this.severity, this.box, this.name});

  factory EvalHazard.fromJson(Map<String, dynamic> j) => EvalHazard(
        category: j['category'] as String,
        severity: j['severity'] as String? ?? 'moderate',
        box: (j['box'] as List?)?.map((v) => (v as num).toDouble()).toList(),
        name: j['name'] as String?,
      );

  Map<String, dynamic> toJson() =>
      {'category': category, 'severity': severity, 'box': box, 'name': name};
}

double iou(List<double> a, List<double> b) {
  final ix = max(0.0, min(a[2], b[2]) - max(a[0], b[0]));
  final iy = max(0.0, min(a[3], b[3]) - max(a[1], b[1]));
  final inter = ix * iy;
  final union = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter;
  return union <= 0 ? 0 : inter / union;
}

bool centreInside(List<double> pred, List<double> label) {
  final cx = (pred[0] + pred[2]) / 2, cy = (pred[1] + pred[3]) / 2;
  return cx >= label[0] && cx <= label[2] && cy >= label[1] && cy <= label[3];
}

class MatchedPair {
  final EvalHazard label;
  final EvalHazard pred;
  const MatchedPair(this.label, this.pred);

  bool get bothBoxed => label.box != null && pred.box != null;
  double? get iouValue => bothBoxed ? iou(pred.box!, label.box!) : null;
  bool? get locHit => bothBoxed
      ? (iouValue! >= kLocIouThreshold || centreInside(pred.box!, label.box!))
      : null;
  int get severityGap =>
      (_severityOrder.indexOf(pred.severity) - _severityOrder.indexOf(label.severity)).abs();
}

class ImageMatch {
  final List<MatchedPair> matched;
  final List<EvalHazard> falsePositives;
  final List<EvalHazard> missed;
  const ImageMatch(this.matched, this.falsePositives, this.missed);
}

ImageMatch matchImage(List<EvalHazard> labels, List<EvalHazard> preds) {
  final candidates = <(int, int, double)>[];
  for (var l = 0; l < labels.length; l++) {
    for (var p = 0; p < preds.length; p++) {
      if (labels[l].category != preds[p].category) continue;
      final lb = labels[l].box, pb = preds[p].box;
      candidates.add((l, p, lb != null && pb != null ? iou(pb, lb) : 0.0));
    }
  }
  candidates.sort((a, b) => b.$3.compareTo(a.$3));
  final usedL = <int>{}, usedP = <int>{};
  final matched = <MatchedPair>[];
  for (final (l, p, _) in candidates) {
    if (usedL.contains(l) || usedP.contains(p)) continue;
    usedL.add(l);
    usedP.add(p);
    matched.add(MatchedPair(labels[l], preds[p]));
  }
  return ImageMatch(
    matched,
    [for (var p = 0; p < preds.length; p++) if (!usedP.contains(p)) preds[p]],
    [for (var l = 0; l < labels.length; l++) if (!usedL.contains(l)) labels[l]],
  );
}

/// The app's Safety Score (Section 2.3.5) for a list of hazards.
int safetyScore(List<EvalHazard> hazards) {
  var score = 100;
  for (final h in hazards) {
    score -= hazardSeverityFromString(h.severity).scoreDeduction;
  }
  return score.clamp(0, 100);
}

/// The result of one model on one photo.
class ImageRun {
  final String image;
  final List<EvalHazard> labels;

  /// Null when the model failed on this photo.
  final List<EvalHazard>? preds;
  final double seconds;
  final String? error;
  const ImageRun(this.image, this.labels, this.preds, this.seconds, {this.error});
}

/// Aggregate accuracy of one model over the whole labelled set.
class ModelMetrics {
  final String model;
  final int images;
  final int failures;
  final int tp, fp, fn;
  final int locPairs, locHits;
  final double meanIou;
  final int sevPairs, sevExact, sevWithin1;
  final double scoreMae;
  final double avgSeconds;
  final Map<String, ({int labelled, int found})> perCategory;

  const ModelMetrics({
    required this.model,
    required this.images,
    required this.failures,
    required this.tp,
    required this.fp,
    required this.fn,
    required this.locPairs,
    required this.locHits,
    required this.meanIou,
    required this.sevPairs,
    required this.sevExact,
    required this.sevWithin1,
    required this.scoreMae,
    required this.avgSeconds,
    required this.perCategory,
  });

  double get precision => tp + fp == 0 ? 0 : tp / (tp + fp);
  double get recall => tp + fn == 0 ? 0 : tp / (tp + fn);
  double get f1 => precision + recall == 0 ? 0 : 2 * precision * recall / (precision + recall);
  double get locAccuracy => locPairs == 0 ? 0 : locHits / locPairs;
  double get severityExact => sevPairs == 0 ? 0 : sevExact / sevPairs;
  double get severityWithin1 => sevPairs == 0 ? 0 : sevWithin1 / sevPairs;
}

/// Combines a model's runs into [ModelMetrics]. Failed photos are counted
/// separately and left out of the accuracy figures.
ModelMetrics aggregate(String model, List<ImageRun> runs) {
  var tp = 0, fp = 0, fn = 0, locPairs = 0, locHits = 0, sevPairs = 0, sevExact = 0, sevW1 = 0;
  final ious = <double>[];
  final scoreErrors = <int>[];
  final seconds = <double>[];
  final perCat = <String, ({int labelled, int found})>{};
  var failures = 0;
  for (final run in runs) {
    if (run.preds == null) {
      failures++;
      continue;
    }
    seconds.add(run.seconds);
    final m = matchImage(run.labels, run.preds!);
    tp += m.matched.length;
    fp += m.falsePositives.length;
    fn += m.missed.length;
    for (final pair in m.matched) {
      if (pair.bothBoxed) {
        locPairs++;
        ious.add(pair.iouValue!);
        if (pair.locHit!) locHits++;
      }
      sevPairs++;
      if (pair.severityGap == 0) sevExact++;
      if (pair.severityGap <= 1) sevW1++;
    }
    for (final l in run.labels) {
      final c = perCat[l.category] ?? (labelled: 0, found: 0);
      perCat[l.category] = (labelled: c.labelled + 1, found: c.found);
    }
    for (final pair in m.matched) {
      final c = perCat[pair.label.category]!;
      perCat[pair.label.category] = (labelled: c.labelled, found: c.found + 1);
    }
    scoreErrors.add((safetyScore(run.labels) - safetyScore(run.preds!)).abs());
  }
  double mean(List<num> v) =>
      v.isEmpty ? 0 : v.fold<double>(0, (s, x) => s + x) / v.length;
  return ModelMetrics(
    model: model,
    images: runs.length,
    failures: failures,
    tp: tp,
    fp: fp,
    fn: fn,
    locPairs: locPairs,
    locHits: locHits,
    meanIou: mean(ious),
    sevPairs: sevPairs,
    sevExact: sevExact,
    sevWithin1: sevW1,
    scoreMae: mean(scoreErrors).toDouble(),
    avgSeconds: mean(seconds).toDouble(),
    perCategory: perCat,
  );
}
