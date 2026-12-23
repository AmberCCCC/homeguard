// Inspection photo with every hazard marked where it is in the image
// (Use Cases 4.3.2 / 4.3.3): a numbered, severity-coloured box per hazard,
// numbered to match the hazard list. The whole photo is always shown
// (never cropped), so each box lines up with what's in the picture.
//
// When [onBoxChanged] is given, the homeowner can also mark or correct a
// hazard's location: select it, then tap the photo to move it there, drag
// the box, or drag its bottom-right corner to resize.

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/ai_vision_service.dart';
import '../services/image_header.dart';
import '../theme/app_theme.dart';

Color hazardColor(Hazard h) => AppColors.forSeverityLabel(h.severity.label);

class HazardPhotoView extends StatefulWidget {
  final Uint8List bytes;
  final List<Hazard> hazards;
  final String? selectedId;
  final ValueChanged<String?>? onSelect;
  final void Function(String hazardId, List<double> box)? onBoxChanged;
  final double maxHeight;

  const HazardPhotoView({
    super.key,
    required this.bytes,
    required this.hazards,
    this.selectedId,
    this.onSelect,
    this.onBoxChanged,
    this.maxHeight = 420,
  });

  @override
  State<HazardPhotoView> createState() => _HazardPhotoViewState();
}

class _HazardPhotoViewState extends State<HazardPhotoView> {
  double? _aspect;
  List<double>? _dragBox; // preview while dragging the selected box
  Offset? _dragStart;
  List<double>? _dragOrigin;
  bool _resizing = false;

  @override
  void initState() {
    super.initState();
    _readAspect();
  }

  @override
  void didUpdateWidget(covariant HazardPhotoView old) {
    super.didUpdateWidget(old);
    if (!identical(old.bytes, widget.bytes)) _readAspect();
  }

  Future<void> _readAspect() async {
    final header = readImageHeader(widget.bytes);
    if (header != null && header.height > 0) {
      setState(() => _aspect = header.width / header.height);
      return;
    }
    try {
      final img = await decodeImageFromList(widget.bytes);
      if (mounted) setState(() => _aspect = img.width / img.height);
    } catch (_) {
      if (mounted) setState(() => _aspect = 4 / 3);
    }
  }

  List<double>? _boxOf(Hazard h) =>
      h.hazardId == widget.selectedId && _dragBox != null ? _dragBox : h.imageBox;

  Hazard? _selected() =>
      widget.hazards.where((h) => h.hazardId == widget.selectedId).firstOrNull;

  /// The smallest box containing [p] (in 0..1 photo coordinates).
  Hazard? _hit(Offset p) {
    Hazard? best;
    var bestArea = double.infinity;
    for (final h in widget.hazards) {
      final b = h.imageBox;
      if (b == null) continue;
      if (p.dx >= b[0] && p.dx <= b[2] && p.dy >= b[1] && p.dy <= b[3]) {
        final area = (b[2] - b[0]) * (b[3] - b[1]);
        if (area < bestArea) {
          bestArea = area;
          best = h;
        }
      }
    }
    return best;
  }

  static List<double> _clampBox(List<double> b) {
    final w = (b[2] - b[0]).clamp(0.02, 1.0);
    final h = (b[3] - b[1]).clamp(0.02, 1.0);
    final x0 = b[0].clamp(0.0, 1.0 - w);
    final y0 = b[1].clamp(0.0, 1.0 - h);
    return [x0, y0, x0 + w, y0 + h];
  }

  void _onTap(Offset p) {
    final hit = _hit(p);
    final sel = _selected();
    if (hit != null && hit.hazardId != sel?.hazardId) {
      widget.onSelect?.call(hit.hazardId);
      return;
    }
    if (widget.onBoxChanged != null && sel != null) {
      // Move the selected hazard here (or mark it, if not located yet).
      final b = sel.imageBox;
      final w = b == null ? 0.16 : b[2] - b[0];
      final h = b == null ? 0.16 : b[3] - b[1];
      widget.onBoxChanged!(
          sel.hazardId, _clampBox([p.dx - w / 2, p.dy - h / 2, p.dx + w / 2, p.dy + h / 2]));
      return;
    }
    widget.onSelect?.call(hit?.hazardId);
  }

  @override
  Widget build(BuildContext context) {
    final aspect = _aspect;
    if (aspect == null) {
      return SizedBox(
          height: min(widget.maxHeight, 260),
          child: const Center(child: CircularProgressIndicator()));
    }
    return LayoutBuilder(builder: (context, c) {
      var w = c.maxWidth;
      var h = w / aspect;
      if (h > widget.maxHeight) {
        h = widget.maxHeight;
        w = h * aspect;
      }
      final size = Size(w, h);
      Offset rel(Offset local) =>
          Offset((local.dx / w).clamp(0.0, 1.0), (local.dy / h).clamp(0.0, 1.0));
      final editable = widget.onBoxChanged != null;

      return Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox.fromSize(
            size: size,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
                // Measure drags from where the finger went down, so the
                // dragged item stays under it.
                dragStartBehavior: DragStartBehavior.down,
              onTapUp: (d) => _onTap(rel(d.localPosition)),
              onPanStart: !editable
                  ? null
                  : (d) {
                      final sel = _selected();
                      final b = sel?.imageBox;
                      if (b == null) return;
                      final p = rel(d.localPosition);
                      final corner = Offset(b[2] * w, b[3] * h);
                      _resizing = (d.localPosition - corner).distance <= 22;
                      if (!_resizing &&
                          !(p.dx >= b[0] && p.dx <= b[2] && p.dy >= b[1] && p.dy <= b[3])) {
                        return;
                      }
                      _dragStart = p;
                      _dragOrigin = b;
                    },
              onPanUpdate: !editable
                  ? null
                  : (d) {
                      final start = _dragStart, o = _dragOrigin;
                      if (start == null || o == null) return;
                      final p = rel(d.localPosition);
                      final dx = p.dx - start.dx, dy = p.dy - start.dy;
                      setState(() {
                        _dragBox = _resizing
                            ? _clampBox([o[0], o[1], max(o[0] + 0.02, o[2] + dx), max(o[1] + 0.02, o[3] + dy)])
                            : _clampBox([o[0] + dx, o[1] + dy, o[2] + dx, o[3] + dy]);
                      });
                    },
              onPanEnd: !editable
                  ? null
                  : (_) {
                      final box = _dragBox, sel = _selected();
                      setState(() {
                        _dragBox = null;
                        _dragStart = null;
                        _dragOrigin = null;
                      });
                      if (box != null && sel != null) widget.onBoxChanged!(sel.hazardId, box);
                    },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(widget.bytes, fit: BoxFit.fill, gaplessPlayback: true),
                  CustomPaint(
                    painter: _BoxesPainter(
                      hazards: widget.hazards,
                      boxOf: _boxOf,
                      selectedId: widget.selectedId,
                      showHandle: editable,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _BoxesPainter extends CustomPainter {
  final List<Hazard> hazards;
  final List<double>? Function(Hazard) boxOf;
  final String? selectedId;
  final bool showHandle;

  _BoxesPainter({
    required this.hazards,
    required this.boxOf,
    required this.selectedId,
    required this.showHandle,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Draw the selected box last so it sits on top.
    final order = [
      for (var i = 0; i < hazards.length; i++) i,
    ]..sort((a, b) => (hazards[a].hazardId == selectedId ? 1 : 0)
        .compareTo(hazards[b].hazardId == selectedId ? 1 : 0));

    for (final i in order) {
      final hz = hazards[i];
      final b = boxOf(hz);
      if (b == null) continue;
      final selected = hz.hazardId == selectedId;
      final dim = selectedId != null && !selected;
      final color = hazardColor(hz);
      final rect = Rect.fromLTRB(
          b[0] * size.width, b[1] * size.height, b[2] * size.width, b[3] * size.height);
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(6));

      canvas.drawRRect(rr,
          Paint()..color = color.withValues(alpha: selected ? 0.22 : (dim ? 0.04 : 0.12)));
      // A thin white halo keeps the outline readable on any photo.
      canvas.drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 5 : 3.5
            ..color = Colors.white.withValues(alpha: dim ? 0.35 : 0.85));
      canvas.drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 3 : 2
            ..color = color.withValues(alpha: dim ? 0.45 : 1));

      // Number tag, matching the hazard list.
      final tp = TextPainter(
        text: TextSpan(
            text: '${i + 1}',
            style: const TextStyle(
                color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
        textDirection: TextDirection.ltr,
      )..layout();
      final tagW = max(22.0, tp.width + 12);
      const tagH = 22.0;
      var tagTop = rect.top - tagH - 3;
      if (tagTop < 2) tagTop = rect.top + 3;
      final tag = Rect.fromLTWH(
          rect.left.clamp(2.0, max(2.0, size.width - tagW - 2)), tagTop, tagW, tagH);
      canvas.drawRRect(RRect.fromRectAndRadius(tag.inflate(1.5), const Radius.circular(12)),
          Paint()..color = Colors.white.withValues(alpha: dim ? 0.5 : 1));
      canvas.drawRRect(RRect.fromRectAndRadius(tag, const Radius.circular(11)),
          Paint()..color = color.withValues(alpha: dim ? 0.55 : 1));
      tp.paint(canvas, tag.center - Offset(tp.width / 2, tp.height / 2));

      if (selected && showHandle) {
        final c = rect.bottomRight;
        canvas.drawCircle(c, 8, Paint()..color = Colors.white);
        canvas.drawCircle(c, 6, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BoxesPainter old) => true;
}

/// One hazard in a numbered list that goes with [HazardPhotoView]: tap to
/// highlight it on the photo.
class HazardListItem extends StatelessWidget {
  final int number;
  final Hazard hazard;
  final bool selected;
  final VoidCallback? onTap;

  /// Marks the hazard as fixed (true) or not (false). Null hides the
  /// button, e.g. for family members who can only view.
  final void Function(bool fixed)? onSetFixed;

  const HazardListItem({
    super.key,
    required this.number,
    required this.hazard,
    this.selected = false,
    this.onTap,
    this.onSetFixed,
  });

  @override
  Widget build(BuildContext context) {
    final color = hazardColor(hazard);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: selected ? color.withValues(alpha: 0.10) : AppColors.offWhite,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: selected ? color : Colors.transparent, width: 1.5),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  child: Text('$number',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(hazard.type,
                                style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: hazard.isFixed ? AppColors.textMuted : null,
                                    decoration:
                                        hazard.isFixed ? TextDecoration.lineThrough : null)),
                          ),
                          if (hazard.isFixed) const _FixedTag() else _SeverityTag(hazard: hazard),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(hazard.description, style: const TextStyle(fontSize: 12.5)),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.lightbulb_outline_rounded,
                              size: 15, color: AppColors.gold),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(hazard.recommendation,
                                style: const TextStyle(
                                    fontSize: 12, color: AppColors.textMuted)),
                          ),
                        ],
                      ),
                      if (onSetFixed != null || hazard.isFixed) ...[
                        const SizedBox(height: 4),
                        _FixedRow(hazard: hazard, onSetFixed: onSetFixed),
                      ],
                      if (hazard.imageBox == null && !hazard.isFixed) ...[
                        const SizedBox(height: 6),
                        const Row(children: [
                          Icon(Icons.location_off_outlined, size: 14, color: AppColors.textMuted),
                          SizedBox(width: 4),
                          Flexible(
                            child: Text('No specific spot in the photo',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textMuted,
                                    fontStyle: FontStyle.italic)),
                          ),
                        ]),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SeverityTag extends StatelessWidget {
  final Hazard hazard;
  const _SeverityTag({required this.hazard});

  @override
  Widget build(BuildContext context) {
    final color = hazardColor(hazard);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(hazard.severity.label,
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }
}

/// Banner explaining where the hazard positions came from.
class HazardSourceNote extends StatelessWidget {
  final String? analysedBy;

  /// The exact model that answered (Inspection.analysedModel).
  final String? model;
  final bool anyUnlocated;
  final bool editable;
  final String? failure;

  /// A backup model (or the offline engine) answered instead of the main
  /// model: shows a notice with [onReanalyse] to try the main model again.
  final bool backup;

  /// Readable name of the main model, for the notice.
  final String? mainModelName;
  final VoidCallback? onReanalyse;
  final bool reanalysing;

  const HazardSourceNote({
    super.key,
    required this.analysedBy,
    required this.anyUnlocated,
    this.model,
    this.editable = false,
    this.failure,
    this.backup = false,
    this.mainModelName,
    this.onReanalyse,
    this.reanalysing = false,
  });

  @override
  Widget build(BuildContext context) {
    final live = const {'claude', 'gemini', 'groq'}.contains(analysedBy);
    final engine = aiModelName(analysedBy, model);
    final verified = live && !backup; // the main model answered
    final lines = <String>[
      if (live)
        'Analysed by $engine${backup ? ' (backup)' : ''}. It detected the '
            'hazards and their positions.'
      else if (analysedBy == 'offline-demo')
        'Analysed by the offline demo engine, which cannot see the photo: '
            'its hazards are typical examples for this room type, not '
            'detections, so it cannot mark where they are.',
      if (failure != null) 'Live AI was not used: $failure',
      if (editable && anyUnlocated)
        'To mark a hazard yourself, select it in the list, then tap where it '
            'is on the photo. Drag a box to move it, or its corner to resize.'
      else if (editable)
        'Select a hazard to adjust its box: tap a new spot, drag the box, or '
            'drag its corner.',
    ];
    if (lines.isEmpty && !backup) return const SizedBox.shrink();
    final note = Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: (verified ? AppColors.low : AppColors.gold).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(verified ? Icons.verified_outlined : Icons.info_outline_rounded,
              size: 16, color: verified ? AppColors.low : AppColors.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Text(lines.join('\n'),
                style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
          ),
        ],
      ),
    );
    if (!backup) return note;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (lines.isNotEmpty) note,
        _BackupNotice(
          mainModelName: mainModelName,
          offline: analysedBy == 'offline-demo',
          onReanalyse: onReanalyse,
          reanalysing: reanalysing,
        ),
      ],
    );
  }
}

/// "A backup model answered" notice with a button to re-analyse on the
/// main model once it is free again.
class _BackupNotice extends StatelessWidget {
  final String? mainModelName;
  final bool offline;
  final VoidCallback? onReanalyse;
  final bool reanalysing;

  const _BackupNotice({
    required this.mainModelName,
    required this.offline,
    required this.onReanalyse,
    required this.reanalysing,
  });

  @override
  Widget build(BuildContext context) {
    final main = mainModelName ?? 'the main AI model';
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.hourglass_bottom_rounded, size: 16, color: AppColors.gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  offline
                      ? '$main was not available, so this result is not a real '
                          'detection. Re-analyse in a few minutes.'
                      : '$main was busy or too slow, so a smaller backup model analysed '
                          'this photo and may have missed some hazards. '
                          'Re-analyse in a few minutes for a fuller check.',
                  style: const TextStyle(fontSize: 12, color: AppColors.ink2, height: 1.4),
                ),
              ),
            ],
          ),
          if (onReanalyse != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: reanalysing ? null : onReanalyse,
                icon: reanalysing
                    ? const SizedBox(
                        width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded, size: 16),
                label: Text(reanalysing ? 'Analysing…' : 'Re-analyse'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FixedTag extends StatelessWidget {
  const _FixedTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.low.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.check_rounded, size: 13, color: AppColors.low),
        SizedBox(width: 3),
        Text('Fixed', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.low)),
      ]),
    );
  }
}

/// "Mark as fixed", or "Fixed on 22 Dec · Undo".
class _FixedRow extends StatelessWidget {
  final Hazard hazard;
  final void Function(bool fixed)? onSetFixed;
  const _FixedRow({required this.hazard, required this.onSetFixed});

  @override
  Widget build(BuildContext context) {
    final at = hazard.fixedAt;
    if (at == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            foregroundColor: AppColors.low,
          ),
          onPressed: () => onSetFixed?.call(true),
          icon: const Icon(Icons.task_alt_rounded, size: 16),
          label: const Text('Mark as fixed', style: TextStyle(fontSize: 12)),
        ),
      );
    }
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return Row(children: [
      Flexible(
        child: Text('Fixed on ${at.day} ${months[at.month - 1]} ${at.year} — no longer counted in the score',
            style: const TextStyle(fontSize: 11.5, color: AppColors.low)),
      ),
      if (onSetFixed != null)
        TextButton(
          style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
          onPressed: () => onSetFixed!(false),
          child: const Text('Undo', style: TextStyle(fontSize: 12)),
        ),
    ]);
  }
}
