// A room photo with a labelled box around every piece of furniture the AI
// recognised in it -- so the homeowner can check what the floor plan's
// furniture was built from.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/furniture_catalog.dart';

class DetectedFurniturePhoto extends StatefulWidget {
  final Uint8List bytes;
  final List<FurniturePlacement> furniture;
  final String? selectedId;
  final ValueChanged<String?>? onSelect;
  final double maxHeight;

  const DetectedFurniturePhoto({
    super.key,
    required this.bytes,
    required this.furniture,
    this.selectedId,
    this.onSelect,
    this.maxHeight = 360,
  });

  @override
  State<DetectedFurniturePhoto> createState() => _DetectedFurniturePhotoState();
}

class _DetectedFurniturePhotoState extends State<DetectedFurniturePhoto> {
  late Future<ui.Image> _image = decodeImageFromList(widget.bytes);

  @override
  void didUpdateWidget(DetectedFurniturePhoto old) {
    super.didUpdateWidget(old);
    if (!identical(old.bytes, widget.bytes)) _image = decodeImageFromList(widget.bytes);
  }

  @override
  Widget build(BuildContext context) {
    final boxed = widget.furniture.where((f) => f.imageBox != null).toList();
    return FutureBuilder<ui.Image>(
      future: _image,
      builder: (context, snap) {
        final img = snap.data;
        if (img == null) {
          return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
        }
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: AspectRatio(
            aspectRatio: img.width / img.height,
            child: LayoutBuilder(builder: (context, c) {
              final size = c.biggest;
              return GestureDetector(
                onTapUp: (d) {
                  final p = Offset(d.localPosition.dx / size.width, d.localPosition.dy / size.height);
                  // Smallest box under the finger, so items on a worktop
                  // can be picked out of the worktop's box.
                  FurniturePlacement? hit;
                  double best = double.infinity;
                  for (final f in boxed) {
                    final b = f.imageBox!;
                    if (p.dx < b[0] || p.dx > b[2] || p.dy < b[1] || p.dy > b[3]) continue;
                    final area = (b[2] - b[0]) * (b[3] - b[1]);
                    if (area < best) {
                      best = area;
                      hit = f;
                    }
                  }
                  widget.onSelect?.call(hit?.furnitureId);
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.memory(widget.bytes, fit: BoxFit.fill, gaplessPlayback: true),
                    CustomPaint(painter: _BoxesPainter(boxed, widget.selectedId)),
                  ]),
                ),
              );
            }),
          ),
        );
      },
    );
  }
}

class _BoxesPainter extends CustomPainter {
  final List<FurniturePlacement> items;
  final String? selectedId;

  _BoxesPainter(this.items, this.selectedId);

  static const _colors = [
    Color(0xFF2563EB),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFF7C3AED),
    Color(0xFFDB2777),
    Color(0xFF0891B2),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // Selected box last, so it is drawn on top.
    final ordered = [
      ...items.where((f) => f.furnitureId != selectedId),
      ...items.where((f) => f.furnitureId == selectedId),
    ];
    for (final f in ordered) {
      final b = f.imageBox!;
      final selected = f.furnitureId == selectedId;
      final dim = selectedId != null && !selected;
      final color = _colors[items.indexOf(f) % _colors.length].withValues(alpha: dim ? 0.45 : 1);
      final r = Rect.fromLTRB(
          b[0] * size.width, b[1] * size.height, b[2] * size.width, b[3] * size.height);
      canvas.drawRect(
          r,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 3 : 1.6);
      if (selected) canvas.drawRect(r, Paint()..color = color.withValues(alpha: 0.15));

      final tp = TextPainter(
        text: TextSpan(
          text: ' ${furnitureName(f)} ',
          style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: size.width - 4);
      final ly = r.top - tp.height >= 0 ? r.top - tp.height : r.top;
      final lx = r.left.clamp(0.0, size.width - tp.width).toDouble();
      canvas.drawRect(Rect.fromLTWH(lx, ly, tp.width, tp.height), Paint()..color = color);
      tp.paint(canvas, Offset(lx, ly));
    }
  }

  @override
  bool shouldRepaint(_BoxesPainter old) => old.items != items || old.selectedId != selectedId;
}
