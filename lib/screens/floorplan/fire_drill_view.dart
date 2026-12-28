// Fire Drill simulation screen (Home Safety Inspection System distinctive feature).
//
// Pick the room a fire starts in, then press play: fire and smoke spread
// outward through the floor plan one doorway at a time
// (FireSimulationService), and at every moment the suggested escape route
// is re-planned around the rooms that are already alight -- so you watch
// the safe way out change in real time, and see which rooms get boxed in.
//
// It reuses everything the AI Floor Plan & Escape Planner already builds:
// the same room/door geometry, the same adjacency graph the escape route
// walks, and the same 2D painter (PlanPainter) that draws the plan -- here
// driven with its optional fire overlay switched on.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../providers/app_state.dart';
import '../../services/escape_route_service.dart';
import '../../services/fire_simulation_service.dart';
import '../../services/floor_plan_service.dart';
import '../../theme/app_theme.dart';
import 'plan_2d_view.dart';

/// Opens the full-screen Fire Drill simulation for the current floor plan.
Future<void> showFireDrill(BuildContext context, AppState appState) {
  // Root navigator: cover the app shell's header and bottom bar, so the plan
  // gets the whole window.
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => FireDrillScreen(appState: appState),
  ));
}

class FireDrillScreen extends StatefulWidget {
  final AppState appState;
  const FireDrillScreen({super.key, required this.appState});

  @override
  State<FireDrillScreen> createState() => _FireDrillScreenState();
}

class _FireDrillScreenState extends State<FireDrillScreen> {
  /// Illustrative seconds each spread step represents (for the clock).
  static const int _secondsPerStep = 30;

  /// Below this body height the status bar and controls would squeeze the
  /// plan to nothing, so the page scrolls and the plan keeps a minimum size.
  static const double _shortBody = 640;
  static const double _minPlanHeight = 220;

  final _controller = TransformationController();
  Size? _fittedTo;

  late String _ignitionRoomId;
  late FireSimulation _sim;
  double _t = 0;
  Timer? _timer;
  bool _notified = false; // one family alert per drill run

  @override
  void initState() {
    super.initState();
    final rooms = widget.appState.currentRooms;
    // Start the drill in the kitchen (the most common origin of home
    // fires), or the first room if there's no kitchen.
    _ignitionRoomId =
        (rooms.where((r) => r.roomType == 'Kitchen').firstOrNull ?? rooms.first)
            .roomId;
    _recompute();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _recompute() {
    _sim = FireSimulationService.compute(
      widget.appState.currentRooms,
      widget.appState.currentFloorPlan?.doors ?? const [],
      _ignitionRoomId,
    );
  }

  double get _maxT => _sim.maxStep + 1.5;

  void _setIgnition(String roomId) {
    _stop();
    setState(() {
      _ignitionRoomId = roomId;
      _t = 0;
      _notified = false;
      _recompute();
    });
  }

  void _reset() {
    _stop();
    setState(() {
      _t = 0;
      _notified = false;
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  void _togglePlay() {
    if (_timer != null) {
      setState(_stop);
      return;
    }
    if (_t >= _maxT) _t = 0;
    setState(() {
      _timer = Timer.periodic(const Duration(milliseconds: 110), (t) {
        if (!mounted) return t.cancel();
        setState(() {
          _t += 0.08;
          if (_t >= _maxT) {
            _t = _maxT;
            _stop();
          }
        });
      });
    });
  }

  /// Turns this drill's finding into a real household Alert that every
  /// Family Member's device receives (Use Case 4.3.15).
  Future<void> _notifyFamily(Set<String> cutOff, bool exitBlocked,
      Map<String, String> names) async {
    final app = widget.appState;
    final messenger = ScaffoldMessenger.of(context);
    final origin = names[_ignitionRoomId] ?? 'a room';
    final String message;
    if (exitBlocked) {
      message = 'Fire drill (origin: $origin): the exit itself would be cut '
          'off by fire — the household needs a second way out.';
    } else {
      final trapped = cutOff.map((id) => names[id] ?? '?').toList()..sort();
      message = 'Fire drill (origin: $origin): '
          '${trapped.join(', ')} would be cut off with no safe exit. '
          'Review the escape plan together.';
    }
    await app.addFireDrillAlert(message);
    if (!mounted) return;
    setState(() => _notified = true);
    messenger.showSnackBar(const SnackBar(
        content: Text('Alert sent to your Family Group.')));
  }

  void _fit(Size viewport, PlanScene scene) {
    final b = scene.bounds;
    if (b == null) return;
    const pad = 70.0;
    final w = b.right - b.left + pad * 2;
    final h = b.bottom - b.top + pad * 2;
    final s = (viewport.width / w)
        .clamp(0.0, viewport.height / h)
        .clamp(0.05, 3.0);
    final cx = (b.left + b.right) / 2;
    final cy = (b.top + b.bottom) / 2;
    _controller.value = Matrix4.identity()
      ..translateByDouble(viewport.width / 2 - cx * s, viewport.height / 2 - cy * s, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
    _fittedTo = viewport;
  }

  String _clock(double t) {
    final secs = (t.clamp(0, _maxT) * _secondsPerStep).round();
    final m = secs ~/ 60;
    final s = secs % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// Display names for the ignition picker, disambiguating duplicates
  /// ("Bedroom", "Bedroom 2").
  Map<String, String> _roomNames(List<Room> rooms) {
    final seen = <String, int>{};
    final out = <String, String>{};
    for (final r in rooms) {
      final n = (seen[r.roomType] ?? 0) + 1;
      seen[r.roomType] = n;
      out[r.roomId] = n == 1 ? r.roomType : '${r.roomType} $n';
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.appState;
    final rooms = app.currentRooms;
    final doors = app.currentFloorPlan?.doors ?? const <Door>[];
    final exitId = app.effectiveExitRoomId;
    final names = _roomNames(rooms);

    final blocked = _sim.blockedAt(_t);
    final fireByRoom = {
      for (final r in rooms) r.roomId: _sim.intensity(r.roomId, _t),
    };
    final route = exitId == null
        ? null
        : FireSimulationService.routeAround(rooms, doors, exitId, blocked);
    final cutOff = exitId == null
        ? <String>{}
        : FireSimulationService.cutOffRooms(rooms, doors, exitId, blocked);

    final onFire = blocked.length;
    final exitBlocked = exitId != null &&
        EscapeRouteService.exitRooms(rooms, exitId, doors: doors).every(blocked.contains);
    // Rooms whose usual way out is on fire but that have another.
    final rerouted = exitId == null || blocked.isEmpty
        ? 0
        : FireSimulationService.reroutedRooms(rooms, doors, exitId, blocked).length;
    final safeRooms = rooms.length - onFire - cutOff.length;

    final scene = PlanScene.build(appState: app, showHazards: false);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Fire Drill Simulation'),
      ),
      body: LayoutBuilder(builder: (context, body) {
        final short = body.maxHeight < _shortBody;
        final status =
            _statusBar(onFire, rooms.length, safeRooms, cutOff, exitBlocked, rerouted, names);
        final plan = _planView(scene, fireByRoom, cutOff, route);
        final controls = _controls(context, rooms, names, compact: short);
        if (!short) {
          return Column(children: [status, Expanded(child: plan), controls]);
        }
        return SingleChildScrollView(
          child: Column(children: [
            status,
            SizedBox(
              height: math.max(_minPlanHeight, body.maxHeight - 260),
              child: plan,
            ),
            controls,
          ]),
        );
      }),
    );
  }

  Widget _planView(PlanScene scene, Map<String, double> fireByRoom,
      Set<String> cutOff, EscapeRouteGeometry? route) {
    return LayoutBuilder(builder: (context, c) {
      final viewport = Size(c.maxWidth, c.maxHeight);
      if (_fittedTo == null ||
          (_fittedTo!.width - viewport.width).abs() > 40 ||
          (_fittedTo!.height - viewport.height).abs() > 40) {
        _fit(viewport, scene);
      }
      return Container(
        color: PlanTheme.background,
        child: InteractiveViewer(
          transformationController: _controller,
          constrained: false,
          boundaryMargin: const EdgeInsets.all(double.infinity),
          minScale: 0.05,
          maxScale: 6,
          child: SizedBox(
            width: kCanvasWidth,
            height: kCanvasHeight,
            child: CustomPaint(
              size: const Size(kCanvasWidth, kCanvasHeight),
              painter: PlanPainter(
                scene: scene,
                fireActive: true,
                fireByRoom: fireByRoom,
                ignitionRoomId: _ignitionRoomId,
                cutOffRooms: cutOff,
                fireRoute: route,
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _statusBar(int onFire, int total, int safe, Set<String> cutOff,
      bool exitBlocked, int rerouted, Map<String, String> names) {
    final trapped = cutOff.length;
    final headline = exitBlocked
        ? 'Every exit is cut off by fire'
        : trapped > 0
            ? '$trapped room(s) trapped — close the door and signal at a window'
            : onFire == 0
                ? 'Press play to start the drill'
                : rerouted > 0
                    ? '$rerouted room(s) sent the next shortest way out'
                    : 'Every room still has its shortest way out';
    final headlineColor = exitBlocked || trapped > 0
        ? AppColors.critical
        : onFire == 0
            ? AppColors.textMuted
            : AppColors.good;
    final danger = exitBlocked || trapped > 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      color: AppColors.inset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_fire_department_rounded,
                  size: 18, color: AppColors.critical),
              const SizedBox(width: 8),
              Text('T+ ${_clock(_t)}',
                  style: AppFonts.displayStyle(18, color: AppColors.ink)),
              const Spacer(),
              Flexible(
                child: Text(headline,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: headlineColor)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _stat('On fire', '$onFire', AppColors.critical),
              _stat('Trapped', '$trapped', AppColors.moderate),
              _stat('Safe', '${safe < 0 ? 0 : safe}', AppColors.good),
              _stat('Rooms', '$total', AppColors.textMuted),
              if (danger)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.critical,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  onPressed: _notified ? null : () => _notifyFamily(cutOff, exitBlocked, names),
                  icon: Icon(_notified ? Icons.check_rounded : Icons.notifications_active_outlined,
                      size: 16),
                  label: Text(_notified ? 'Family notified' : 'Notify family'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line2),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Text(value,
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w800, color: color)),
        const SizedBox(width: 6),
        Text(label,
            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
      ]),
    );
  }

  Widget _controls(BuildContext context, List<Room> rooms, Map<String, String> names,
      {required bool compact}) {
    final playing = _timer != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: const BoxDecoration(
        color: AppColors.card,
        border: Border(top: BorderSide(color: AppColors.line2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _ignitionRoomId,
                isDense: true,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Fire starts in',
                  isDense: true,
                  prefixIcon: Icon(Icons.local_fire_department_outlined, size: 18),
                ),
                items: rooms
                    .map((r) => DropdownMenuItem(
                        value: r.roomId, child: Text(names[r.roomId] ?? r.roomType)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) _setIgnition(v);
                },
              ),
            ),
            const SizedBox(width: 12),
            IconButton.outlined(
              tooltip: 'Reset',
              onPressed: _reset,
              icon: const Icon(Icons.replay_rounded),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _togglePlay,
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              label: Text(playing ? 'Pause' : (_t >= _maxT ? 'Replay' : 'Play')),
            ),
          ]),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              overlayShape: SliderComponentShape.noOverlay,
              activeTrackColor: AppColors.critical,
              thumbColor: AppColors.critical,
            ),
            child: Slider(
              value: _t.clamp(0, _maxT),
              min: 0,
              max: _maxT,
              onChanged: (v) {
                _stop();
                setState(() => _t = v);
              },
            ),
          ),
          Wrap(spacing: 16, runSpacing: 6, children: const [
            _Legend(color: AppColors.critical, label: 'On fire / smoke'),
            _Legend(color: AppColors.good, label: 'Live escape route'),
            _Legend(color: AppColors.moderate, label: 'Trapped (no exit)'),
          ]),
          if (!compact) const SizedBox(height: 4),
          if (!compact) const Text(
            'Fire spreads one doorway at a time through the floor plan; the '
            'green route is the shortest safe walk to the nearest exit and '
            're-plans around every room already alight. Tip: add '
            'or remove doors in the Floor Plan Editor and run the drill again '
            'to see how an extra exit changes who gets out.',
            style: TextStyle(
                fontSize: 11, color: AppColors.textMuted, fontStyle: FontStyle.italic),
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  const _Legend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 6),
      Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
    ]);
  }
}
