// The household as the dashboard twin's scene: the floor plan in metres
// (same JSON as the 3D floor plan) plus each room's latest score and open
// hazard count, the shield colour (household risk) and the effects level.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../providers/app_state.dart';
import '../../screens/floorplan/plan_2d_view.dart' show PlanScene;
import '../../screens/floorplan/plan_3d_view.dart' show scene3dJson;
import '../../services/ui_prefs.dart';
import '../../theme/app_theme.dart';

/// The twin scene: the floor plan in metres, plus each room's latest score
/// and open hazard count, and the shield colour (household risk).
String? twinSceneJson(AppState s) {
  if (s.currentFloorPlan == null || s.currentRooms.isEmpty) return null;
  try {
    final scene = scene3dJson(PlanScene.build(appState: s, showHazards: true));
    scene['rooms'] = [
      for (final r in (scene['rooms'] as List).cast<Map>())
        <String, Object?>{
          ...r.cast<String, Object?>(),
          'score': switch (s.latestInspectionForRoom(r['id'] as String)) {
            final latest? => s.scoreOf(latest.inspectionId)?.score,
            null => null,
          },
          'hazards': s.hazardsForRoom(r['id'] as String).length,
        },
    ];
    final c = AppColors.forRiskLevel(s.householdRiskLevel).toARGB32() & 0xFFFFFF;
    scene['fx'] = UiPrefs.instance.fx.name;
    scene['shield'] = '#${c.toRadixString(16).padLeft(6, '0')}';
    return jsonEncode(scene);
  } catch (e) {
    debugPrint('twin scene failed: $e');
    return null;
  }
}
