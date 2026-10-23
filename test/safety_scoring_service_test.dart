// Unit tests for the Rule-Based Safety Scoring Engine (Section 2.3.5).
//
// These intentionally avoid Firebase entirely: as of this build, the
// community Firebase testing packages (fake_cloud_firestore,
// firebase_auth_mocks) have not yet published versions compatible with
// the firebase_core/firebase_auth/cloud_firestore major versions
// FlutterFire CLI just configured for the fyp-project-3eac8 project, so a
// full AppState-against-fakes integration test isn't possible yet.
// SafetyScoringEngine, EscapeRouteService and FloorPlanService are pure
// Dart with zero Firebase dependency, so they're fully testable now and
// are exactly the logic the report calls out as needing to be
// "consistent, repeatable" (Reliability NFR, Section 3.4.2).

import 'package:flutter_test/flutter_test.dart';
import 'package:homeguard_ai/models/models.dart';
import 'package:homeguard_ai/services/safety_scoring_service.dart';

Hazard _hazard(HazardSeverity severity) => Hazard(
      hazardId: 'h',
      inspectionId: 'i',
      householdId: 'hh',
      type: 'Test hazard',
      severity: severity,
      description: 'desc',
      recommendation: 'rec',
    );

void main() {
  group('SafetyScoringEngine.scoreFor', () {
    test('no hazards keeps a perfect score', () {
      final result = SafetyScoringEngine.scoreFor([]);
      expect(result.score, 100);
      expect(result.riskLevel, 'Excellent');
    });

    test('deducts points per hazard severity and is reproducible', () {
      final hazards = [
        _hazard(HazardSeverity.low),
        _hazard(HazardSeverity.moderate),
      ];
      final first = SafetyScoringEngine.scoreFor(hazards);
      final second = SafetyScoringEngine.scoreFor(hazards);
      // Reliability NFR: identical hazard input must yield an identical
      // score every time.
      expect(first.score, second.score);
      expect(first.score, 100 - 4 - 9);
    });

    test('score never drops below zero', () {
      final hazards =
          List.generate(10, (_) => _hazard(HazardSeverity.critical));
      final result = SafetyScoringEngine.scoreFor(hazards);
      expect(result.score, 0);
      expect(result.riskLevel, 'Critical');
    });

    test('a single critical hazard drops risk level below Excellent', () {
      final result = SafetyScoringEngine.scoreFor([_hazard(HazardSeverity.critical)]);
      expect(result.score, 74);
      expect(result.riskLevel, isNot('Excellent'));
    });
  });

  group('SafetyScoringEngine.riskLevelFor', () {
    test('maps score bands to the documented risk levels', () {
      expect(SafetyScoringEngine.riskLevelFor(100), 'Excellent');
      expect(SafetyScoringEngine.riskLevelFor(90), 'Excellent');
      expect(SafetyScoringEngine.riskLevelFor(80), 'Good');
      expect(SafetyScoringEngine.riskLevelFor(65), 'Moderate');
      expect(SafetyScoringEngine.riskLevelFor(45), 'High Risk');
      expect(SafetyScoringEngine.riskLevelFor(10), 'Critical');
    });
  });

  group('SafetyScoringEngine.householdScore', () {
    test('averages the latest score of each room', () {
      expect(SafetyScoringEngine.householdScore([100, 80, 60]), 80);
    });

    test('defaults to a perfect score when no rooms have been inspected', () {
      expect(SafetyScoringEngine.householdScore([]), 100);
    });
  });
}
