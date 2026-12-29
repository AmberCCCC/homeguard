// AI Floor Plan & Escape Planner (Use Cases 4.3.8–4.3.12).
//
// A 2D plan (plan_2d_view.dart) and a 3D view (plan_3d_view.dart) of the
// same household floor plan, modelled on the open-source house-planner
// project's Plan / 3D tabs. Rooms, furniture, doors and hazard markers
// can be selected and edited on the 2D plan; the 3D view always shows
// the same scene.

import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/floor_plan_service.dart';
import '../../services/photo_shrink.dart';
import '../../services/furniture_catalog.dart';
import '../../services/insights_service.dart';
import '../../services/sfx/sfx.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../../widgets/detected_furniture_photo.dart';
import '../../widgets/view_only_note.dart';
import '../inspector/ai_safety_inspector_screen.dart'
    show roomTypes, OtherablePicker;
import 'fire_drill_view.dart';
import 'furniture_symbols.dart';
import 'plan_2d_view.dart';
import 'plan_3d_view.dart';

class FloorPlanScreen extends StatefulWidget {
  const FloorPlanScreen({super.key});

  @override
  State<FloorPlanScreen> createState() => _FloorPlanScreenState();
}

class _FloorPlanScreenState extends State<FloorPlanScreen> {
  AppState? _app;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = context.read<AppState>();
  }

  @override
  void dispose() {
    // Leaving the floor plan returns time replay to "now".
    _app?.resetTimeCursorQuietly();
    super.dispose();
  }

  bool _show3d = false;
  bool _editMode = false;
  bool _showHazards = true;
  String? _placingApplianceId;
  PlanSelection? _selection;
  bool _redetecting = false;

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final plan = appState.currentFloorPlan;

    if (plan == null) {
      return Center(
        child: SectionCard(
          child: EmptyState(
            icon: Icons.map_outlined,
            title: 'No floor plan generated yet',
            message:
                'Capture photos of each room and Home Safety Inspection System will measure '
                'them, detect the furniture and lay out an editable 2D and 3D '
                'floor plan you can use to plan an emergency escape route.',
            action: context.read<AppState>().canEditHousehold
                ? FilledButton.icon(
                    onPressed: () => _openGenerateDialog(context),
                    icon: const Icon(Icons.add_a_photo_rounded, size: 18),
                    label: const Text('Generate Floor Plan'),
                  )
                : const ViewOnlyNote(action: 'generate the floor plan'),
          ),
        ),
      );
    }

    final rooms = appState.currentRooms;
    // Drop a selection whose object no longer exists.
    if (_selection != null && !_selectionExists(appState, _selection!)) {
      _selection = null;
    }

    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 1000;
      final canvas = _buildCanvasCard(context, appState, plan, rooms, wide);
      final panel = _buildEditorPanel(context, appState, plan, rooms);

      if (!wide) {
        return SingleChildScrollView(
          child: Column(children: [canvas, const SizedBox(height: 16), panel]),
        );
      }
      return SingleChildScrollView(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 7, child: canvas),
            const SizedBox(width: 16),
            SizedBox(width: 310, child: panel),
          ],
        ),
      );
    });
  }

  bool _selectionExists(AppState app, PlanSelection s) {
    final rooms = app.currentRooms;
    return switch (s.kind) {
      'room' => rooms.any((r) => r.roomId == s.id),
      'furniture' => rooms.any((r) => r.furniture.any((f) => f.furnitureId == s.id)),
      'door' => app.currentFloorPlan?.doors.any((d) => d.doorId == s.id) ?? false,
      'hazard' => rooms.any((r) => app.hazardsForRoom(r.roomId).any((h) => h.hazardId == s.id)),
      _ => false,
    };
  }

  // ---------------------------------------------------------------- canvas
  Widget _buildCanvasCard(BuildContext context, AppState appState,
      FloorPlan plan, List<Room> rooms, bool wide) {
    final scene = _show3d
        ? PlanScene.build(appState: appState, showHazards: _showHazards)
        : null;
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('AI Floor Plan & Escape Planner',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                      value: false,
                      label: Text('2D Plan'),
                      icon: Icon(Icons.grid_on_rounded, size: 16)),
                  ButtonSegment(
                      value: true,
                      label: Text('3D'),
                      icon: Icon(Icons.view_in_ar_rounded, size: 16)),
                ],
                selected: {_show3d},
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                onSelectionChanged: (v) => setState(() {
                  _show3d = v.first;
                  if (_show3d) {
                    _editMode = false;
                    _placingApplianceId = null;
                  }
                }),
              ),
              if (appState.canEditHousehold) ...[
              OutlinedButton.icon(
                onPressed: () => _openGenerateDialog(context),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Regenerate'),
              ),
              FilledButton.icon(
                onPressed: rooms.isEmpty
                    ? null
                    : () {
                        final app = context.read<AppState>();
                        if (!app.hasDefinedExit) {
                          _promptMarkExit(context);
                          return;
                        }
                        app.generateEscapeRoute();
                      },
                icon: const Icon(Icons.directions_run_rounded, size: 16),
                label: const Text('Generate Escape Route'),
              ),
              ],
              OutlinedButton.icon(
                onPressed: rooms.isEmpty ? null : () => showFireDrill(context, appState),
                icon: const Icon(Icons.local_fire_department_outlined, size: 16),
                label: const Text('Fire Drill'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${rooms.length} room(s) · '
            '${_totalArea(rooms).toStringAsFixed(1)} m² · '
            '${plan.doors.length} door(s) · '
            '${rooms.fold<int>(0, (s, r) => s + appState.hazardsForRoom(r.roomId).length)} hazard(s)',
            style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          if (appState.unreachableRoomIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.critical.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.critical.withValues(alpha: 0.4)),
              ),
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded, color: AppColors.critical, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${appState.unreachableRoomIds.length} room(s) have no escape route — '
                    'add a door connecting them so everyone can reach the exit.',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.ink),
                  ),
                ),
              ]),
            ),
          ],
          const SizedBox(height: 12),
          const _ReplayBar(),
          if (_placingApplianceId != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.gold.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  const Icon(Icons.touch_app_rounded, size: 16),
                  const SizedBox(width: 8),
                  const Expanded(
                      child: Text(
                          'Tap the exact spot on the plan where the appliance is.',
                          style: TextStyle(fontSize: 12))),
                  TextButton(
                    onPressed: () => setState(() => _placingApplianceId = null),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: wide ? 640 : 460,
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.line2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: _show3d
                  ? Plan3DView(scene: scene!)
                  : Plan2DView(
                      appState: appState,
                      editMode: _editMode && appState.canEditHousehold,
                      showHazards: _showHazards,
                      placingAppliance: _placingApplianceId != null,
                      selection: _selection,
                      onSelect: (s) => setState(() => _selection = s),
                      onHazardTap: (h) {
                        if (!_editMode) _showHazardInfo(context, h);
                      },
                      onApplianceTap: (a) => ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(
                              content: Text('${a.brand} ${a.model} · ${a.category}'))),
                      onPlaceAppliance: (roomId, relX, relY) {
                        appState.placeApplianceOnFloorPlan(
                          applianceId: _placingApplianceId!,
                          roomId: roomId,
                          relX: relX,
                          relY: relY,
                        );
                        setState(() => _placingApplianceId = null);
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: const [
              _LegendDot(color: AppColors.critical, label: 'Critical'),
              _LegendDot(color: AppColors.high, label: 'High'),
              _LegendDot(color: AppColors.moderate, label: 'Moderate'),
              _LegendDot(color: AppColors.low, label: 'Low hazard'),
              _LegendDot(color: AppColors.gold, label: 'Appliance', square: true),
              _LegendDot(color: PlanTheme.route, label: 'Escape route', square: true),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _show3d
                ? 'Drag to orbit, scroll or pinch to zoom. Tap a hazard pin for '
                    'details. Use Full / 1 m / Floor to cut the walls.'
                : 'Room sizes and furniture come from AI analysis of your room '
                    'photos; each hazard is pinned on the object the AI Safety '
                    'Inspector found it next to (e.g. the stove or a socket by the '
                    'bed). Switch to edit mode to drag anything into place.',
            style: const TextStyle(
                fontSize: 10.5, color: AppColors.textMuted, fontStyle: FontStyle.italic),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------- editor panel
  Widget _buildEditorPanel(BuildContext context, AppState appState,
      FloorPlan plan, List<Room> rooms) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_selection != null) ...[
          _buildSelectionCard(context, appState, rooms),
          const SizedBox(height: 16),
        ],
        SectionCard(
          title: 'Floor Plan Editor',
          trailing: Text(_editMode ? 'Editing' : 'Viewing',
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (appState.canEditHousehold) ...[
              _PanelButton(
                icon: Icons.add_photo_alternate_outlined,
                label: 'Add room photos / regenerate',
                onTap: () => _openGenerateDialog(context),
              ),
              _PanelButton(
                icon: _editMode ? Icons.check_circle_outline_rounded : Icons.edit_outlined,
                label: _editMode ? 'Done editing layout' : 'Edit floor plan layout',
                onTap: () => setState(() {
                  _editMode = !_editMode;
                  if (_editMode) _show3d = false;
                }),
                active: _editMode,
              ),
              if (_editMode) ...[
                _PanelButton(
                  icon: Icons.add_box_outlined,
                  label: 'Add room',
                  onTap: () => _addRoom(context),
                ),
                _PanelButton(
                  icon: Icons.chair_outlined,
                  label: 'Add furniture',
                  onTap: () => _openAddFurnitureDialog(context, rooms),
                ),
                _PanelButton(
                  icon: Icons.sensor_door_outlined,
                  label: 'Add door',
                  onTap: () => _openAddDoorDialog(context, rooms),
                ),
                const Padding(
                  padding: EdgeInsets.only(bottom: 8, left: 2, right: 2),
                  child: Text(
                    'Tap to select; drag rooms, furniture, doors or hazard '
                    'markers to move them. Drag a selected room\'s corner '
                    'handle to resize it. Furniture snaps flush to walls and '
                    'rooms snap to each other.',
                    style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                ),
              ],
              _PanelButton(
                icon: Icons.place_outlined,
                label: 'Place registered appliance',
                onTap: () => _openPlaceApplianceSheet(context, appState),
              ),
              ],
              _PanelButton(
                icon: _showHazards ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                label: _showHazards ? 'Hide hazard markers' : 'Show hazard markers',
                onTap: () => setState(() => _showHazards = !_showHazards),
              ),
              _PanelButton(
                icon: Icons.local_fire_department_outlined,
                label: 'Run fire drill simulation',
                onTap: rooms.isEmpty ? () {} : () => showFireDrill(context, appState),
              ),
              if (appState.currentEscapePlan != null && appState.canEditHousehold)
                _PanelButton(
                  icon: Icons.route_outlined,
                  label: 'Clear escape route',
                  onTap: () => appState.clearEscapeRoute(),
                  destructive: true,
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: 'Plan Information',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _InfoLine(
                'Source',
                _photoCount(rooms) == 0
                    ? 'Manually added rooms'
                    : '${_photoCount(rooms)} room photo(s)',
              ),
              _InfoLine('Status', plan.status == 'edited' ? 'Generated and edited' : 'Generated'),
              _InfoLine('Total area', '${_totalArea(rooms).toStringAsFixed(1)} m²'),
              for (final r in rooms)
                _InfoLine(
                  '   ${r.roomType}',
                  '${(r.width / kPxPerMeter).toStringAsFixed(1)} × '
                      '${(r.height / kPxPerMeter).toStringAsFixed(1)} m',
                ),
              _InfoLine(
                'Exit room',
                (appState.hasDefinedExit
                        ? rooms
                            .where((r) => r.roomId == appState.effectiveExitRoomId)
                            .map((r) => r.roomType)
                            .firstOrNull
                        : null) ??
                    'Not marked',
              ),
              _InfoLine(
                'Escape route',
                appState.currentEscapePlan == null
                    ? 'Not generated'
                    : '${appState.currentEscapePlan!.routeRoomIds.length} room(s) in primary route',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSelectionCard(BuildContext context, AppState app, List<Room> rooms) {
    final sel = _selection!;
    final byId = {for (final r in rooms) r.roomId: r};
    Widget actions(List<Widget> buttons) => _editMode && app.canEditHousehold
        ? Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
          )
        : const SizedBox.shrink();
    final close = IconButton(
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.close_rounded, size: 18),
      onPressed: () => setState(() => _selection = null),
    );

    switch (sel.kind) {
      case 'room':
        final r = byId[sel.id]!;
        final isExit = app.hasDefinedExit && app.effectiveExitRoomId == r.roomId;
        final wM = r.width / kPxPerMeter, hM = r.height / kPxPerMeter;
        return SectionCard(
          title: r.roomType,
          trailing: close,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _InfoLine('Size', '${wM.toStringAsFixed(2)} × ${hM.toStringAsFixed(2)} m'),
            _InfoLine('Area', '${(wM * hM).toStringAsFixed(1)} m²'),
            _InfoLine(
                'Furniture',
                '${r.furniture.length} item(s)'
                    '${r.furnitureSource == 'ai' ? ' · detected by AI from photo' : r.furnitureSource == 'template' ? ' · standard layout' : ''}'),
            _InfoLine('Hazards', '${app.hazardsForRoom(r.roomId).length}'),
            if (isExit) const _InfoLine('Exit', 'Escape route ends here'),
            if (r.furnitureSource != 'ai' && r.layoutFailure != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'AI could not read the photo, so a standard layout is shown: ${r.layoutFailure}',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.high),
                ),
              ),
            if (r.photoBase64 != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  if (r.furniture.any((f) => f.detected))
                    OutlinedButton.icon(
                      onPressed: () => _showDetection(context, r),
                      icon: const Icon(Icons.center_focus_strong_outlined, size: 16),
                      label: const Text('View detection'),
                    ),
                  if (app.canEditHousehold)
                  OutlinedButton.icon(
                    onPressed: _redetecting ? null : () => _redetect(context, app, r),
                    icon: _redetecting
                        ? const SizedBox(
                            width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.auto_awesome_outlined, size: 16),
                    label: Text(_redetecting ? 'Detecting…' : 'Re-detect from photo'),
                  ),
                ]),
              ),
            actions([
              OutlinedButton(onPressed: () => _renameRoom(context, r), child: const Text('Room type')),
              if (!isExit)
                OutlinedButton(
                    onPressed: () => app.setExitRoom(r.roomId), child: const Text('Set as exit')),
              OutlinedButton(
                onPressed: () => _openAddFurnitureDialog(context, rooms, roomId: r.roomId),
                child: const Text('Add furniture'),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: AppColors.critical),
                onPressed: () {
                  app.deleteRoom(r.roomId);
                  setState(() => _selection = null);
                },
                child: const Text('Delete room'),
              ),
            ]),
          ]),
        );
      case 'furniture':
        final r = byId[sel.roomId]!;
        final f = r.furniture.firstWhere((f) => f.furnitureId == sel.id);
        final def = furnitureDef(f.icon);
        final elevation = furnitureElevationM(f);
        return SectionCard(
          title: furnitureName(f),
          trailing: close,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _InfoLine('Room', r.roomType),
            if (f.label != null && f.label != def.name) _InfoLine('Type', def.name),
            _InfoLine('Size',
                '${((f.widthM ?? def.w) * 100).round()} × ${((f.depthM ?? def.d) * 100).round()} × ${(furnitureHeightM(f) * 100).round()} cm'),
            if (elevation > 0.05)
              _InfoLine('Mounted', '${(elevation * 100).round()} cm above the floor'),
            _InfoLine('Source', f.detected ? 'Detected by AI in the room photo' : 'Standard layout / added by hand'),
            _InfoLine('Facing', switch (f.rotation) {
              90 => 'Back to right wall',
              180 => 'Back to bottom wall',
              270 => 'Back to left wall',
              _ => 'Back to top wall',
            }),
            actions([
              OutlinedButton.icon(
                onPressed: () => app.rotateFurniture(r.roomId, f.furnitureId),
                icon: const Icon(Icons.rotate_90_degrees_cw_outlined, size: 16),
                label: const Text('Rotate'),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: AppColors.critical),
                onPressed: () {
                  app.deleteFurniture(r.roomId, f.furnitureId);
                  setState(() => _selection = null);
                },
                child: const Text('Remove'),
              ),
            ]),
          ]),
        );
      case 'door':
        final d = app.currentFloorPlan!.doors.firstWhere((d) => d.doorId == sel.id);
        final a = byId[d.roomAId]?.roomType ?? '?';
        final b = d.roomBId == null ? 'Outside' : (byId[d.roomBId]?.roomType ?? '?');
        return SectionCard(
          title: d.roomBId != null
              ? 'Door'
              : d.roomAId == app.effectiveExitRoomId
                  ? 'Front door'
                  : 'Back door',
          trailing: close,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _InfoLine('Connects', '$a ↔ $b'),
            actions([
              TextButton(
                style: TextButton.styleFrom(foregroundColor: AppColors.critical),
                onPressed: () {
                  app.deleteDoor(d.doorId);
                  setState(() => _selection = null);
                },
                child: const Text('Remove door'),
              ),
            ]),
          ]),
        );
      case 'hazard':
        final h = rooms
            .expand((r) => app.hazardsForRoom(r.roomId))
            .firstWhere((h) => h.hazardId == sel.id);
        return SectionCard(
          title: h.type,
          trailing: close,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SeverityChip(severity: h.severity.label),
            const SizedBox(height: 8),
            Text(h.description, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 6),
            _InfoLine('Room', byId[sel.roomId]?.roomType ?? '-'),
            _InfoLine(
                'Position',
                h.manuallyPlaced
                    ? 'Placed by hand'
                    : h.anchor == null
                        ? 'From photo'
                        : 'On the ${h.anchor} (AI)'),
            actions([
              if (h.manuallyPlaced && h.anchor != null)
                OutlinedButton(
                  onPressed: () => app.resetHazardPosition(h.hazardId),
                  child: Text('Snap back to ${h.anchor}'),
                ),
              OutlinedButton(
                  onPressed: () => _showHazardInfo(context, h), child: const Text('Details')),
            ]),
          ]),
        );
    }
    return const SizedBox.shrink();
  }

  // ---------------------------------------------------------- dialogs

  Future<void> _redetect(BuildContext context, AppState app, Room room) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _redetecting = true);
    final failure = await app.redetectRoomFurniture(room.roomId);
    if (!mounted) return;
    setState(() => _redetecting = false);
    final n = room.furniture.where((f) => f.detected).length;
    messenger.showSnackBar(SnackBar(
      content: Text(failure == null
          ? 'AI detected $n item(s) in the ${room.roomType} photo and placed them on the plan.'
          : 'AI could not analyse the photo: $failure'),
    ));
  }

  void _showDetection(BuildContext context, Room room) {
    final bytes = base64Decode(room.photoBase64!);
    final items = room.furniture.where((f) => f.detected).toList();
    String? selected;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text('${room.roomType}: what the AI detected'),
          contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DetectedFurniturePhoto(
                  bytes: bytes,
                  furniture: items,
                  selectedId: selected,
                  onSelect: (id) => setLocal(() => selected = id),
                ),
                const SizedBox(height: 8),
                for (final f in items)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    selected: f.furnitureId == selected,
                    leading: SizedBox(
                      width: 28,
                      height: 28,
                      child: CustomPaint(painter: _SymbolPreview(furnitureDef(f.icon))),
                    ),
                    title: Text(furnitureName(f)),
                    subtitle: Text(
                      '${((f.widthM ?? 0) * 100).round()} × ${((f.depthM ?? 0) * 100).round()} cm'
                      '${furnitureElevationM(f) > 0.05 ? ' · ${(furnitureElevationM(f) * 100).round()} cm up' : ''}',
                    ),
                    onTap: () => setLocal(() => selected = f.furnitureId),
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        ),
      ),
    );
  }
  void _showHazardInfo(BuildContext context, Hazard h) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(h.type),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SeverityChip(severity: h.severity.label),
            const SizedBox(height: 10),
            Text(h.description),
            const SizedBox(height: 8),
            Text('Recommendation: ${h.recommendation}',
                style: const TextStyle(color: AppColors.textMuted)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  void _promptMarkExit(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark an exit first'),
        content: const Text(
          'No exit has been marked, so an escape route cannot be generated yet. '
          'Please mark where people leave the home, then try again:\n\n'
          '•  Add a door to "Outside" (a front/back door), or\n'
          '•  Tap a room on the plan and choose "Set as exit".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _renameRoom(BuildContext context, Room room) {
    var name = room.roomType;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit room'),
        content: OtherablePicker(
          initial: room.roomType,
          onChanged: (v) => name = v,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              room.roomType = name;
              context.read<AppState>().updateRoom(room);
              Navigator.pop(context);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _addRoom(BuildContext context) async {
    final appState = context.read<AppState>();
    var type = roomTypes.first;
    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add room'),
        content: OtherablePicker(
          initial: type,
          onChanged: (v) => type = v,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              appState.addRoom(type);
              Navigator.pop(context);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  Future<void> _openAddFurnitureDialog(BuildContext context, List<Room> rooms,
      {String? roomId}) async {
    if (rooms.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a room to the plan first.')),
      );
      return;
    }
    final appState = context.read<AppState>();
    var target = roomId ??
        (_selection?.roomId != null &&
                rooms.any((r) => r.roomId == _selection!.roomId)
            ? _selection!.roomId!
            : rooms.first.roomId);
    const categories = {
      'bedroom': 'Bedroom',
      'living': 'Living',
      'kitchen': 'Kitchen',
      'bathroom': 'Bathroom',
      'other': 'Other',
    };
    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add furniture'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: target,
                    decoration: const InputDecoration(labelText: 'Room'),
                    items: rooms
                        .map((r) => DropdownMenuItem(value: r.roomId, child: Text(r.roomType)))
                        .toList(),
                    onChanged: (v) => setDialogState(() => target = v ?? target),
                  ),
                  for (final cat in categories.entries) ...[
                    const SizedBox(height: 12),
                    Text(cat.value,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: kFurnitureCatalog
                          .where((d) => d.category == cat.key)
                          .map((d) => InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  appState.addFurniture(target, d.type);
                                  Navigator.pop(context);
                                },
                                child: Container(
                                  width: 78,
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: AppColors.offWhite,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Column(children: [
                                    SizedBox(
                                      width: 50,
                                      height: 42,
                                      child: CustomPaint(painter: _SymbolPreview(d)),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(d.name,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        style: const TextStyle(fontSize: 10)),
                                  ]),
                                ),
                              ))
                          .toList(),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ],
        ),
      ),
    );
  }

  Future<void> _openAddDoorDialog(BuildContext context, List<Room> rooms) async {
    if (rooms.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a room to the plan first.')),
      );
      return;
    }
    final appState = context.read<AppState>();
    var roomAId = rooms.first.roomId;
    String? roomBId;
    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add door'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: roomAId,
                  decoration: const InputDecoration(labelText: 'Room'),
                  items: rooms
                      .map((r) => DropdownMenuItem(value: r.roomId, child: Text(r.roomType)))
                      .toList(),
                  onChanged: (v) => setDialogState(() {
                    roomAId = v ?? roomAId;
                    if (roomBId == roomAId) roomBId = null;
                  }),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  initialValue: roomBId,
                  decoration: const InputDecoration(labelText: 'Leads to (optional)'),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Outside / exterior door')),
                    ...rooms.where((r) => r.roomId != roomAId).map(
                        (r) => DropdownMenuItem(value: r.roomId, child: Text(r.roomType))),
                  ],
                  onChanged: (v) => setDialogState(() => roomBId = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                appState.addDoor(roomAId, roomBId);
                Navigator.pop(context);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  void _openPlaceApplianceSheet(BuildContext context, AppState appState) {
    final appliances = appState.appliances;
    if (appliances.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Register an appliance first in Appliance Passport.'),
      ));
      return;
    }
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: appliances
              .map((a) => ListTile(
                    leading: const Icon(Icons.kitchen_rounded),
                    title: Text('${a.brand} ${a.model}'),
                    subtitle: Text(a.category),
                    onTap: () {
                      setState(() {
                        _placingApplianceId = a.applianceId;
                        _show3d = false;
                      });
                      Navigator.pop(context);
                    },
                  ))
              .toList(),
        ),
      ),
    );
  }

  Future<void> _openGenerateDialog(BuildContext context) async {
    await showDialog(
      context: context,
      builder: (context) => const _GenerateFloorPlanDialog(),
    );
  }
}

double _totalArea(List<Room> rooms) => rooms.fold<double>(
    0, (s, r) => s + (r.width / kPxPerMeter) * (r.height / kPxPerMeter));

/// Small preview of a furniture symbol for the "Add furniture" picker.
class _SymbolPreview extends CustomPainter {
  final FurnitureDef def;
  _SymbolPreview(this.def);

  @override
  void paint(Canvas canvas, Size size) {
    final wMm = def.w * 1000, dMm = def.d * 1000;
    final s = (size.width / wMm).clamp(0.0, size.height / dMm) * 0.92;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s);
    paintFurnitureSymbol(canvas, def.type, wMm, dMm, mainStroke: 1.1 / s, thinStroke: 0.7 / s);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SymbolPreview old) => old.def != def;
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  final bool square;
  const _LegendDot({required this.color, required this.label, this.square = false});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
                color: color,
                shape: square ? BoxShape.rectangle : BoxShape.circle,
                borderRadius: square ? BorderRadius.circular(2) : null)),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
      ],
    );
  }
}

class _InfoLine extends StatelessWidget {
  final String label;
  final String value;
  const _InfoLine(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}

class _PanelButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool destructive;
  const _PanelButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = destructive
        ? AppColors.critical
        : (active ? ModuleColors.floorplan : AppColors.ink);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: active ? ModuleColors.floorplan.withValues(alpha: 0.14) : AppColors.inset,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 10),
                Expanded(
                    child: Text(label,
                        style: TextStyle(
                            fontSize: 12.5, color: color, fontWeight: FontWeight.w500))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PickedRoomPhoto {
  final Uint8List bytes;
  String roomType;

  /// The inspection this photo was taken from, or null for a new photo.
  final String? inspectionId;
  _PickedRoomPhoto(this.bytes, this.roomType, {this.inspectionId});
}

class _GenerateFloorPlanDialog extends StatefulWidget {
  const _GenerateFloorPlanDialog();

  @override
  State<_GenerateFloorPlanDialog> createState() => _GenerateFloorPlanDialogState();
}

class _GenerateFloorPlanDialogState extends State<_GenerateFloorPlanDialog> {
  final List<_PickedRoomPhoto> _photos = [];
  bool _generating = false;
  String? _error;

  Future<void> _pickPhotos() async {
    try {
      // Kept small: each photo is base64-encoded onto its own Room
      // document (Section 2.3.2 note in lib/models/models.dart), which
      // caps out at 1 MiB per document.
      final files = await ImagePicker().pickMultiImage(maxWidth: 800, imageQuality: 55);
      if (files.isEmpty) return;
      // Offset by how many photos are already in the list so each new
      // batch continues cycling through room types instead of restarting
      // from Kitchen every time.
      final startIndex = _photos.length;
      for (var i = 0; i < files.length; i++) {
        final bytes = await shrinkPhoto(await files[i].readAsBytes());
        setState(() => _photos
            .add(_PickedRoomPhoto(bytes, roomTypes[(startIndex + i) % roomTypes.length])));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not access the photo library.')),
        );
      }
    }
  }

  /// Takes one room photo with the camera (the usual way on a phone).
  Future<void> _takePhoto() async {
    try {
      final file = await ImagePicker()
          .pickImage(source: ImageSource.camera, maxWidth: 800, imageQuality: 55);
      if (file == null) return;
      final bytes = await shrinkPhoto(await file.readAsBytes());
      setState(() => _photos
          .add(_PickedRoomPhoto(bytes, roomTypes[_photos.length % roomTypes.length])));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the camera.')),
        );
      }
    }
  }

  /// The latest inspection of each room that still has its photo and is not
  /// in the list yet, newest first.
  List<Inspection> _availableInspections(AppState app) {
    final added = _photos.map((p) => p.inspectionId).toSet();
    final rooms = <String>{};
    return [
      for (final i in app.inspections)
        if (i.imageBase64.isNotEmpty && rooms.add(i.roomLabel) && !added.contains(i.inspectionId)) i,
    ];
  }

  /// Reuses rooms that were already photographed for an inspection. The room
  /// keeps its inspection label, so its hazards are pinned onto it.
  Future<void> _pickFromInspections() async {
    final picked = await showDialog<List<Inspection>>(
      context: context,
      builder: (context) =>
          _InspectionRoomsDialog(inspections: _availableInspections(context.read<AppState>())),
    );
    if (picked == null || !mounted) return;
    setState(() => _photos.addAll([
          for (final i in picked)
            _PickedRoomPhoto(base64Decode(i.imageBase64), i.roomLabel,
                inspectionId: i.inspectionId),
        ]));
  }

  Future<void> _generate() async {
    if (_photos.isEmpty) return;
    setState(() {
      _generating = true;
      _error = null;
    });
    final app = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await app.generateFloorPlan(
        _photos
            .map((p) => FloorPlanGeneratorInput(roomType: p.roomType, imageBytes: p.bytes))
            .toList(),
      );
      // Tell the homeowner which rooms show the furniture the AI found in
      // their photos and which fell back to a standard layout (and why).
      final photoRooms = app.currentRooms.where((r) => r.photoBase64 != null).toList();
      final ai = photoRooms.where((r) => r.furnitureSource == 'ai').toList();
      final failed = photoRooms.where((r) => r.furnitureSource != 'ai').toList();
      final items = ai.fold<int>(0, (s, r) => s + r.furniture.where((f) => f.detected).length);
      messenger.showSnackBar(SnackBar(
        duration: Duration(seconds: failed.isEmpty ? 4 : 8),
        content: Text([
          if (ai.isNotEmpty)
            'AI detected $items item(s) in ${ai.length} room photo(s) and placed them on the plan.',
          for (final r in failed)
            '${r.roomType}: standard layout used -- ${r.layoutFailure ?? 'AI could not analyse the photo'}. '
                'Tap the room and choose "Re-detect from photo" to try again.',
        ].join('\n')),
      ));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      // Shown in the dialog: a snack bar would be hidden behind it.
      setState(() {
        _generating = false;
        _error = 'Could not generate the floor plan: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = _availableInspections(context.watch<AppState>());
    return AlertDialog(
      title: const Text('Generate Floor Plan from Photos'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Add one photo per room, taken from the doorway facing into the '
              'room. Home Safety Inspection System estimates each room\'s size, detects its '
              'furniture and where it stands, and builds an editable 2D and 3D '
              'floor plan. Existing hazards are pinned onto the matching rooms. '
              'Rooms you have already inspected can be reused.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _generating ? null : _takePhoto,
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Take photo'),
                ),
                OutlinedButton.icon(
                  onPressed: _generating ? null : _pickPhotos,
                  icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                  label: const Text('From gallery'),
                ),
                OutlinedButton.icon(
                  onPressed: _generating || available.isEmpty ? null : _pickFromInspections,
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('From inspections'),
                ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(fontSize: 12.5, color: AppColors.critical)),
            ],
            const SizedBox(height: 10),
            if (_photos.isNotEmpty)
              ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(), // the dialog scrolls
                  itemCount: _photos.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = _photos[i];
                    return Row(
                      key: ObjectKey(p),
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.memory(p.bytes, width: 44, height: 44, fit: BoxFit.cover),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OtherablePicker(
                            initial: p.roomType,
                            dense: true,
                            onChanged: (v) => p.roomType = v,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: _generating ? null : () => setState(() => _photos.removeAt(i)),
                        ),
                      ],
                    );
                  },
                ),
          ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: (_photos.isEmpty || _generating) ? null : _generate,
          child: _generating
              ? const Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  SizedBox(width: 10),
                  Text('Analysing rooms…'),
                ])
              : const Text('Generate Floor Plan'),
        ),
      ],
    );
  }
}

/// Checklist of inspected rooms to add to the floor plan; pops the chosen
/// inspections. Every room starts ticked, since most plans use them all.
class _InspectionRoomsDialog extends StatefulWidget {
  final List<Inspection> inspections;
  const _InspectionRoomsDialog({required this.inspections});

  @override
  State<_InspectionRoomsDialog> createState() => _InspectionRoomsDialogState();
}

class _InspectionRoomsDialogState extends State<_InspectionRoomsDialog> {
  late final Set<String> _chosen = {for (final i in widget.inspections) i.inspectionId};

  // Decoded once, so ticking a box does not decode every photo again.
  late final Map<String, Uint8List> _thumbs = {
    for (final i in widget.inspections) i.inspectionId: base64Decode(i.imageBase64),
  };

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    final all = _chosen.length == widget.inspections.length;
    return AlertDialog(
      title: const Text('Choose Inspected Rooms'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The latest photo of each room is used, and its hazards are '
              'pinned onto the plan.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => all
                    ? _chosen.clear()
                    : _chosen.addAll(widget.inspections.map((i) => i.inspectionId))),
                child: Text(all ? 'Clear all' : 'Select all'),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final i in widget.inspections)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _chosen.contains(i.inspectionId),
                      onChanged: (v) => setState(() => v == true
                          ? _chosen.add(i.inspectionId)
                          : _chosen.remove(i.inspectionId)),
                      secondary: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(
                          _thumbs[i.inspectionId]!,
                          width: 52,
                          height: 52,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox(
                              width: 52, height: 52, child: Icon(Icons.photo_rounded)),
                        ),
                      ),
                      title: Text(i.roomLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        [
                          DateFormat('d MMM yyyy').format(i.date),
                          '${app.hazardsOf(i.inspectionId).length} hazard(s)',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.pop(context, [
                    for (final i in widget.inspections)
                      if (_chosen.contains(i.inspectionId)) i,
                  ]),
          child: Text('Add ${_chosen.length} room(s)'),
        ),
      ],
    );
  }
}

int _photoCount(List<Room> rooms) =>
    rooms.where((r) => (r.photoBase64 ?? '').isNotEmpty).length;

/// Time replay: scrub (or play) through the inspection history; the 2D
/// plan, the 3D view and the dashboard twin show every room as it was
/// after that inspection. View-only.
class _ReplayBar extends StatefulWidget {
  const _ReplayBar();

  @override
  State<_ReplayBar> createState() => _ReplayBarState();
}

class _ReplayBarState extends State<_ReplayBar> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _apply(AppState app, List<ScorePoint> h, int i) {
    app.setTimeCursor(i >= h.length ? null : h[i].date);
    Sfx.tone(700 + i * 70.0, dur: .05, vol: .02);
  }

  void _play(AppState app, List<ScorePoint> h, int current) {
    if (_timer != null) {
      setState(() {
        _timer!.cancel();
        _timer = null;
      });
      return;
    }
    var i = current >= h.length ? 0 : current;
    _apply(app, h, i);
    setState(() {
      _timer = Timer.periodic(const Duration(milliseconds: 1300), (t) {
        if (!mounted) return t.cancel();
        _apply(app, h, ++i);
        if (i >= h.length) {
          t.cancel();
          setState(() => _timer = null);
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final h = InsightsService.scoreHistory(app);
    if (h.isEmpty) return const SizedBox.shrink();
    final cursor = app.timeCursor;
    var idx = cursor == null ? h.length : h.indexWhere((p) => p.date == cursor);
    if (idx < 0) idx = h.length;
    final past = cursor != null;
    final when = idx >= h.length
        ? 'NOW · LIVE · ${app.householdSafetyScore}'
        : '${DateFormat('d MMM yyyy').format(h[idx].date).toUpperCase()} · '
            '${h[idx].room.toUpperCase()} · ${h[idx].score}';
    final phone = MediaQuery.sizeOf(context).width < 600;
    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 3,
        overlayShape: SliderComponentShape.noOverlay,
      ),
      child: Slider(
        value: idx.toDouble(),
        min: 0,
        max: h.length.toDouble(),
        divisions: h.length,
        onChanged: (v) => _apply(app, h, v.round()),
      ),
    );
    final whenText = Text(when,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: phone ? TextAlign.left : TextAlign.right,
        style: AppFonts.label(size: 10.5, color: past ? AppColors.cyanLight : AppColors.textMuted));
    final play = IconButton(
      tooltip: _timer == null ? 'Play history' : 'Pause',
      style: IconButton.styleFrom(
        backgroundColor: AppColors.card,
        side: const BorderSide(color: AppColors.line2),
      ),
      icon: Icon(_timer == null ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 20),
      onPressed: () => _play(app, h, idx),
    );
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.inset,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: past ? AppColors.cyan.withValues(alpha: 0.5) : AppColors.line),
        boxShadow: past
            ? [BoxShadow(color: AppColors.cyan.withValues(alpha: 0.25), blurRadius: 24, spreadRadius: -10)]
            : const [],
      ),
      child: phone
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                play,
                const SizedBox(width: 8),
                Text('TIME REPLAY', style: AppFonts.label(size: 10)),
                const SizedBox(width: 8),
                Expanded(child: whenText),
              ]),
              const SizedBox(height: 6),
              slider,
            ])
          : Row(children: [
              play,
              const SizedBox(width: 10),
              const Icon(Icons.history_rounded, size: 15, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Text('TIME REPLAY', style: AppFonts.label(size: 10)),
              const SizedBox(width: 12),
              Expanded(child: slider),
              const SizedBox(width: 12),
              SizedBox(width: 230, child: whenText),
            ]),
    );
  }
}
