// AI Floor Plan & Escape Planner (Use Cases 4.3.8–4.3.12).
//
// A 2D plan (plan_2d_view.dart) and a 3D view (plan_3d_view.dart) of the
// same household floor plan, modelled on the open-source house-planner
// project's Plan / 3D tabs. Rooms, furniture, doors and hazard markers
// can be selected and edited on the 2D plan; the 3D view always shows
// the same scene.

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/floor_plan_service.dart';
import '../../services/furniture_catalog.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common_widgets.dart';
import '../inspector/ai_safety_inspector_screen.dart' show roomTypes;
import 'furniture_symbols.dart';
import 'plan_2d_view.dart';
import 'plan_3d_view.dart';

class FloorPlanScreen extends StatefulWidget {
  const FloorPlanScreen({super.key});

  @override
  State<FloorPlanScreen> createState() => _FloorPlanScreenState();
}

class _FloorPlanScreenState extends State<FloorPlanScreen> {
  bool _show3d = false;
  bool _editMode = false;
  bool _showHazards = true;
  String? _placingApplianceId;
  PlanSelection? _selection;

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
                'Capture photos of each room and HomeGuard AI will measure '
                'them, detect the furniture and lay out an editable 2D and 3D '
                'floor plan you can use to plan an emergency escape route.',
            action: FilledButton.icon(
              onPressed: () => _openGenerateDialog(context),
              icon: const Icon(Icons.add_a_photo_rounded, size: 18),
              label: const Text('Generate Floor Plan'),
            ),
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
              OutlinedButton.icon(
                onPressed: () => _openGenerateDialog(context),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Regenerate'),
              ),
              FilledButton.icon(
                onPressed: rooms.isEmpty
                    ? null
                    : () => context.read<AppState>().generateEscapeRoute(),
                icon: const Icon(Icons.directions_run_rounded, size: 16),
                label: const Text('Generate Escape Route'),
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
          const SizedBox(height: 12),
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
                border: Border.all(color: Colors.black.withValues(alpha: 0.08)),
                borderRadius: BorderRadius.circular(12),
              ),
              child: _show3d
                  ? Plan3DView(scene: scene!)
                  : Plan2DView(
                      appState: appState,
                      editMode: _editMode,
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
          trailing: Text(_editMode ? 'Editing' : 'View only',
              style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
              _PanelButton(
                icon: _showHazards ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                label: _showHazards ? 'Hide hazard markers' : 'Show hazard markers',
                onTap: () => setState(() => _showHazards = !_showHazards),
              ),
              if (appState.currentEscapePlan != null)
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
                rooms
                        .where((r) => r.roomId == appState.effectiveExitRoomId)
                        .map((r) => r.roomType)
                        .firstOrNull ??
                    'Auto-detected',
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
    Widget actions(List<Widget> buttons) => _editMode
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
        final isExit = app.effectiveExitRoomId == r.roomId;
        final wM = r.width / kPxPerMeter, hM = r.height / kPxPerMeter;
        return SectionCard(
          title: r.roomType,
          trailing: close,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _InfoLine('Size', '${wM.toStringAsFixed(2)} × ${hM.toStringAsFixed(2)} m'),
            _InfoLine('Area', '${(wM * hM).toStringAsFixed(1)} m²'),
            _InfoLine('Furniture', '${r.furniture.length} item(s)'),
            _InfoLine('Hazards', '${app.hazardsForRoom(r.roomId).length}'),
            if (isExit) const _InfoLine('Exit', 'Escape route ends here'),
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
        return SectionCard(
          title: def.name,
          trailing: close,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _InfoLine('Room', r.roomType),
            _InfoLine('Size',
                '${((f.widthM ?? def.w) * 100).round()} × ${((f.depthM ?? def.d) * 100).round()} × ${(def.h * 100).round()} cm'),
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
          title: d.roomBId == null ? 'Front door' : 'Door',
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

  void _renameRoom(BuildContext context, Room room) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit room'),
        content: DropdownButtonFormField<String>(
          initialValue: roomTypes.contains(room.roomType) ? room.roomType : roomTypes.first,
          items: roomTypes.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
          onChanged: (v) {
            if (v == null) return;
            room.roomType = v;
            context.read<AppState>().updateRoom(room);
            Navigator.pop(context);
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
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
        content: DropdownButtonFormField<String>(
          initialValue: type,
          items: roomTypes.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
          onChanged: (v) => type = v ?? type,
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
      backgroundColor: Colors.white,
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
        : (active ? AppColors.navy : const Color(0xFF1A2333));
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: active ? AppColors.gold.withValues(alpha: 0.14) : AppColors.offWhite,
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
  _PickedRoomPhoto(this.bytes, this.roomType);
}

class _GenerateFloorPlanDialog extends StatefulWidget {
  const _GenerateFloorPlanDialog();

  @override
  State<_GenerateFloorPlanDialog> createState() => _GenerateFloorPlanDialogState();
}

class _GenerateFloorPlanDialogState extends State<_GenerateFloorPlanDialog> {
  final List<_PickedRoomPhoto> _photos = [];
  bool _generating = false;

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
        final bytes = await files[i].readAsBytes();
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

  Future<void> _generate() async {
    if (_photos.isEmpty) return;
    setState(() => _generating = true);
    try {
      await context.read<AppState>().generateFloorPlan(
            _photos
                .map((p) => FloorPlanGeneratorInput(roomType: p.roomType, imageBytes: p.bytes))
                .toList(),
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _generating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not generate the floor plan: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Generate Floor Plan from Photos'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Add one photo per room, taken from the doorway facing into the '
              'room. HomeGuard AI estimates each room\'s size, detects its '
              'furniture and where it stands, and builds an editable 2D and 3D '
              'floor plan. Existing hazards are pinned onto the matching rooms.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textMuted),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _generating ? null : _pickPhotos,
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
              label: const Text('Add room photos'),
            ),
            const SizedBox(height: 10),
            if (_photos.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _photos.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = _photos[i];
                    return Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Image.memory(p.bytes, width: 44, height: 44, fit: BoxFit.cover),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: p.roomType,
                            items: roomTypes
                                .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                                .toList(),
                            onChanged: (v) => setState(() => p.roomType = v ?? p.roomType),
                            decoration: const InputDecoration(isDense: true),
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
              ),
          ],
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

int _photoCount(List<Room> rooms) =>
    rooms.where((r) => (r.photoBase64 ?? '').isNotEmpty).length;
