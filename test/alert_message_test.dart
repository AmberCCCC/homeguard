// Sound Guardian alerts don't name the recogniser (YAMNet); older saved
// alerts that did are tidied when loaded.

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';

void main() {
  HgAlert load(String message) => HgAlert.fromJson({
        'alertId': 'a1',
        'householdId': 'h1',
        'source': 'Sound Guardian',
        'message': message,
        'severity': 'critical',
        'timestamp': '2026-12-21T18:38:00',
      });

  test('an older alert loses "YAMNet"', () {
    expect(load('Baby crying detected (80% confidence, YAMNet).').message,
        'Baby crying detected (80% confidence).');
  });

  test('other alerts are untouched', () {
    expect(load('Glass breaking detected (95% confidence, sample recording).').message,
        'Glass breaking detected (95% confidence, sample recording).');
    expect(load('Fire drill (origin: Bathroom): the exit itself would be cut off by fire.').message,
        'Fire drill (origin: Bathroom): the exit itself would be cut off by fire.');
  });
}
