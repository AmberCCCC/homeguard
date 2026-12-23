// Rule-Based Safety Scoring Engine (Section 2.3.5 / Use Case 4.3.16).
//
// By design this logic is completely independent from the AI vision
// backend: the AI only ever reports *what* it sees, and this engine
// alone decides how many points that costs. That separation is what the
// report calls out as the source of "explainability and repeatability"
// (Section 2.3.5) and is what the Reliability non-functional requirement
// (Section 3.4.2) demands -- the same set of hazards must always produce
// the same score.

import '../models/models.dart';

class SafetyScoringEngine {
  static const int _startingScore = 100;

  /// Computes a score for a single inspection from its detected hazards.
  static ({int score, String riskLevel, List<String> breakdown}) scoreFor(
    List<Hazard> hazards,
  ) {
    var score = _startingScore;
    final breakdown = <String>[];
    for (final h in hazards) {
      if (h.isFixed) {
        breakdown.add('0 pts — ${h.type} (marked as fixed)');
        continue;
      }
      final deduction = h.severity.scoreDeduction;
      score -= deduction;
      breakdown.add(
        '-$deduction pts — ${h.type} (${h.severity.label} severity)',
      );
    }
    score = score.clamp(0, 100);
    if (breakdown.isEmpty) {
      breakdown.add('No hazards detected — full score retained.');
    }
    return (score: score, riskLevel: riskLevelFor(score), breakdown: breakdown);
  }

  static String riskLevelFor(int score) {
    if (score >= 90) return 'Excellent';
    if (score >= 75) return 'Good';
    if (score >= 60) return 'Moderate';
    if (score >= 40) return 'High Risk';
    return 'Critical';
  }

  /// Aggregates the most recent score of every room into one household
  /// Safety Score shown on the dashboard (Use Case 4.3.13), using the
  /// average so a single bad room doesn't erase a generally safe home,
  /// while still being transparent and reproducible.
  static int householdScore(List<int> latestRoomScores) {
    if (latestRoomScores.isEmpty) return 100;
    final sum = latestRoomScores.reduce((a, b) => a + b);
    return (sum / latestRoomScores.length).round();
  }
}
