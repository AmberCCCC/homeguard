// Dashboard insights, derived only from existing household data and the
// Safety Scoring rule engine (no extra AI calls):
//
//  * scoreHistory  - the household Safety Score after each inspection
//                    (same "latest score per room, averaged" rule as the
//                    dashboard gauge), oldest first;
//  * briefing      - the AI daily briefing: urgent alerts, the hazards that
//                    cost the most points, maintenance due soon, appliances
//                    past their lifespan, and the score the household would
//                    reach if the top hazards were fixed.

import 'dart:ui' show Color;

import '../models/models.dart';
import '../providers/app_state.dart';
import '../theme/app_theme.dart';
import 'safety_scoring_service.dart';

class ScorePoint {
  final DateTime date;
  final int score; // household score after this inspection
  final int? delta;
  final String room;
  final int roomScore;
  final String inspectionId;
  const ScorePoint(this.date, this.score, this.delta, this.room, this.roomScore, this.inspectionId);
}

class RoomScore {
  final String label;
  final int score;
  final String inspectionId;
  const RoomScore(this.label, this.score, this.inspectionId);
}

/// One run of briefing text; [route] makes it a tappable highlight.
class BriefSegment {
  final String text;
  final String? route;
  final Color? color;
  const BriefSegment(this.text, {this.route, this.color});
}

class Briefing {
  final List<BriefSegment> segments;
  final int current;
  final int projected;
  const Briefing(this.segments, this.current, this.projected);
}

class InsightsService {
  /// Latest score per distinct room label (newest inspection wins).
  static List<RoomScore> latestScoresByRoom(AppState s) {
    final seen = <String>{};
    final out = <RoomScore>[];
    for (final i in s.inspections) {
      final sc = s.scoreOf(i.inspectionId);
      if (sc == null || !seen.add(i.roomLabel)) continue;
      out.add(RoomScore(i.roomLabel, sc.score, i.inspectionId));
    }
    return out;
  }

  static List<ScorePoint> scoreHistory(AppState s) {
    final ins = [...s.inspections]..sort((a, b) => a.date.compareTo(b.date));
    final latest = <String, int>{};
    final out = <ScorePoint>[];
    for (final i in ins) {
      final sc = s.scoreOf(i.inspectionId);
      if (sc == null) continue;
      latest[i.roomLabel] = sc.score;
      final hs = SafetyScoringEngine.householdScore(latest.values.toList());
      out.add(ScorePoint(i.date, hs, out.isEmpty ? null : hs - out.last.score, i.roomLabel,
          sc.score, i.inspectionId));
    }
    return out;
  }

  static Briefing briefing(AppState s, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final segs = <BriefSegment>[];
    void say(String x) => segs.add(BriefSegment(x));
    void mark(String x, String route, Color c) => segs.add(BriefSegment(x, route: route, color: c));

    final latest = latestScoresByRoom(s);
    final open = [
      for (final r in latest)
        for (final h in s.hazardsOf(r.inspectionId).where((h) => !h.isFixed))
          (h: h, room: r.label, inspectionId: r.inspectionId),
    ]..sort((a, b) => b.h.severity.scoreDeduction.compareTo(a.h.severity.scoreDeduction));
    final top = open.where((o) => o.h.severity.scoreDeduction >= 16).take(2).toList();
    final fixes = top.isNotEmpty ? top : open.take(1).toList();
    final current = s.householdSafetyScore;
    final projected = SafetyScoringEngine.householdScore([
      for (final r in latest)
        (r.score +
                fixes
                    .where((f) => f.inspectionId == r.inspectionId)
                    .fold<int>(0, (sum, f) => sum + f.h.severity.scoreDeduction))
            .clamp(0, 100),
    ]);

    final hour = t.hour;
    final first = (s.currentUser?.name ?? '').split(' ').first;
    say('${hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening'}'
        '${first.isEmpty ? '' : ', $first'}. ');

    final urgent = s.alerts
        .where((a) => !a.read && (a.severity == HazardSeverity.critical || a.severity == HazardSeverity.high))
        .toList();
    if (urgent.isNotEmpty) {
      final msg = urgent.first.message.split(' — ').first.replaceAll(RegExp(r'\.$'), '');
      say('Right now: ');
      mark(msg, '/alerts', AppColors.critical);
      say(' — please check on it. ');
    }

    if (fixes.isNotEmpty) {
      say(fixes.length == 1 ? 'One hazard stands out: ' : 'Two hazards stand out: ');
      for (var i = 0; i < fixes.length; i++) {
        final f = fixes[i];
        if (i > 0) say(' and ');
        mark(f.h.type, '/inspector/history/${f.inspectionId}', AppColors.forSeverityLabel(f.h.severity.label));
        say(' in the ${f.room} (${f.h.severity.label.toLowerCase()})');
      }
      say('. ');
    }

    final due = [
      for (final a in s.appliances)
        if (s.reminderOf(a.applianceId) case final r?
            when r.status != ReminderStatus.done && r.dueDate.difference(t).inDays <= 14)
          (a: a, r: r),
    ]..sort((x, y) => x.r.dueDate.compareTo(y.r.dueDate));
    if (due.isNotEmpty) {
      final d = due.first;
      final days = (d.r.dueDate.difference(t).inHours / 24).ceil();
      say('The ');
      mark('${d.a.brand} ${d.a.category.toLowerCase()}', '/appliances', ModuleColors.appliances);
      say(' is due for maintenance ${days <= 0 ? 'today' : 'in $days day${days > 1 ? 's' : ''}'}. ');
    }

    final old = s.appliances.where((a) => a.lifecycleRemainingFraction <= 0.05).toList();
    if (old.isNotEmpty) {
      say('${old.length} appliance${old.length > 1 ? 's are' : ' is'} past the estimated lifespan — consider replacing the ');
      mark('${old.first.brand} ${old.first.category.toLowerCase()}', '/appliances', AppColors.high);
      say('. ');
    }

    if (projected > current) {
      say('Fixing ${fixes.length > 1 ? 'those two hazards' : 'that hazard'} would lift your Safety Score from $current to $projected.');
    } else if (fixes.isEmpty) {
      say(latest.isEmpty
          ? 'Run your first AI Safety Inspection and I will brief you on what to fix first.'
          : 'There are no open hazards — your home looks safe.');
    }
    return Briefing(segs, current, projected);
  }
}
