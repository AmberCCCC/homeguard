// Tests for the inspector evaluation metrics (lib/eval/hazard_metrics.dart).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/eval/hazard_metrics.dart';
import 'package:homeguard_ai/services/hazard_categories.dart';

EvalHazard h(String category, String severity, [List<double>? box]) =>
    EvalHazard(category: category, severity: severity, box: box);

void main() {
  test('IoU of identical, disjoint and half-overlapping boxes', () {
    expect(iou([0, 0, 1, 1], [0, 0, 1, 1]), 1);
    expect(iou([0, 0, 0.2, 0.2], [0.5, 0.5, 1, 1]), 0);
    // Two 1x1 boxes overlapping by half: intersection 0.5, union 1.5.
    expect(iou([0, 0, 1, 1], [0.5, 0, 1.5, 1]), closeTo(1 / 3, 1e-9));
  });

  test('matching: same category is a hit, others are false positives / misses', () {
    final labels = [
      h('appliance_heat', 'moderate', [0.6, 0.2, 0.8, 0.9]),
      h('sharp_objects', 'low', [0.1, 0.5, 0.2, 0.6]),
      h('missing_smoke_alarm', 'low'),
    ];
    final preds = [
      h('appliance_heat', 'moderate', [0.62, 0.25, 0.8, 0.85]),
      h('missing_smoke_alarm', 'low'),
      h('slip_trip', 'low', [0.3, 0.8, 0.5, 0.95]),
    ];
    final m = matchImage(labels, preds);
    expect(m.matched.map((p) => p.label.category).toSet(),
        {'appliance_heat', 'missing_smoke_alarm'});
    expect(m.falsePositives.single.category, 'slip_trip');
    expect(m.missed.single.category, 'sharp_objects');
  });

  test('each label is matched once; the best-overlapping prediction wins', () {
    final labels = [h('sharp_objects', 'low', [0.1, 0.1, 0.3, 0.3])];
    final preds = [
      h('sharp_objects', 'low', [0.6, 0.6, 0.9, 0.9]), // same category, wrong place
      h('sharp_objects', 'low', [0.1, 0.1, 0.3, 0.32]), // right place
    ];
    final m = matchImage(labels, preds);
    expect(m.matched.single.pred.box, [0.1, 0.1, 0.3, 0.32]);
    expect(m.matched.single.locHit, isTrue);
    expect(m.falsePositives.single.box, [0.6, 0.6, 0.9, 0.9]);
  });

  test('a box is a location hit by IoU >= 0.3 or by its centre inside the label', () {
    // Small prediction inside a large labelled region: low IoU, centre inside.
    final pair = matchImage([h('fire_heat_source', 'moderate', [0, 0, 1, 1])],
        [h('fire_heat_source', 'moderate', [0.4, 0.4, 0.5, 0.5])]).matched.single;
    expect(pair.iouValue, lessThan(0.3));
    expect(pair.locHit, isTrue);
    // Overlapping but centre outside and IoU too low: a miss.
    final off = matchImage([h('fire_heat_source', 'moderate', [0, 0, 0.4, 0.4])],
        [h('fire_heat_source', 'moderate', [0.3, 0.3, 0.9, 0.9])]).matched.single;
    expect(off.locHit, isFalse);
  });

  test('aggregate: precision, recall, F1, severity and score error', () {
    final runs = [
      ImageRun(
        'a.jpg',
        [h('appliance_heat', 'moderate', [0.6, 0.2, 0.8, 0.9]), h('sharp_objects', 'low', [0.1, 0.5, 0.2, 0.6])],
        [h('appliance_heat', 'high', [0.6, 0.2, 0.8, 0.9]), h('slip_trip', 'low', [0.3, 0.8, 0.5, 0.95])],
        10,
      ),
      ImageRun('b.jpg', [h('missing_smoke_alarm', 'low')], [h('missing_smoke_alarm', 'low')], 20),
      ImageRun('c.jpg', [h('gas', 'high')], null, 5, error: 'busy'),
    ];
    final m = aggregate('test-model', runs);
    expect(m.failures, 1);
    expect([m.tp, m.fp, m.fn], [2, 1, 1]);
    expect(m.precision, closeTo(2 / 3, 1e-9));
    expect(m.recall, closeTo(2 / 3, 1e-9));
    expect(m.f1, closeTo(2 / 3, 1e-9));
    expect(m.locAccuracy, 1); // the one boxed pair is a hit
    expect(m.meanIou, closeTo(1, 1e-9));
    expect(m.severityExact, 0.5); // moderate vs high, low vs low
    expect(m.severityWithin1, 1);
    // a.jpg: labels 100-9-4 = 87, preds 100-16-4 = 80 -> 7; b.jpg: 96 vs 96 -> 0.
    expect(m.scoreMae, closeTo(3.5, 1e-9));
    expect(m.avgSeconds, 15); // failed photo excluded
    expect(m.perCategory['sharp_objects'], (labelled: 1, found: 0));
    expect(m.perCategory['appliance_heat'], (labelled: 1, found: 1));
  });

  test('missing safety equipment filed under "other" gets its proper category', () {
    expect(normalizeHazardCategory('other', 'No smoke or heat alarm visible'), 'missing_smoke_alarm');
    expect(normalizeHazardCategory(null, 'No fire extinguisher or fire blanket'),
        'missing_fire_extinguisher');
    // A model's specific choice is kept, and unrelated "other" stays.
    expect(normalizeHazardCategory('fire_heat_source', 'Smoke from the hob'), 'fire_heat_source');
    expect(normalizeHazardCategory('other', 'Loose shelf'), 'other');
  });

  test('labelling tool and app use the same categories', () {
    // eval/annotate.html keeps its own copy of the category ids.
    final html = File('eval/annotate.html').readAsStringSync();
    for (final id in kHazardCategories.keys) {
      expect(html, contains('  $id: '), reason: '$id missing from eval/annotate.html');
    }
  });
}
