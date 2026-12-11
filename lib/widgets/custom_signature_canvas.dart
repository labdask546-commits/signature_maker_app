import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../models/signature_stroke.dart';

class SignatureCanvasController {
  final GlobalKey boundaryKey = GlobalKey();
  final List<SignatureStroke> strokes = [];
  List<Offset> _currentPoints = [];

  bool get isEmpty => strokes.isEmpty && _currentPoints.isEmpty;

  void startStroke(Offset point) {
    _currentPoints = [point];
  }

  void updateStroke(Offset point) {
    _currentPoints.add(point);
  }

  void endStroke(Color color, double strokeWidth) {
    if (_currentPoints.isNotEmpty) {
      strokes.add(
        SignatureStroke(
          points: List.from(_currentPoints),
          color: color,
          strokeWidth: strokeWidth,
        ),
      );
      _currentPoints = [];
    }
  }

  bool undo() {
    if (strokes.isNotEmpty) {
      strokes.removeLast();
      return true;
    }
    return false;
  }

  void clear() {
    strokes.clear();
    _currentPoints = [];
  }

  Future<Uint8List?> exportToPng({double pixelRatio = 3.0}) async {
    try {
      final boundary = boundaryKey.currentContext?.findRenderObject()
      as RenderRepaintBoundary?;
      if (boundary == null) return null;

      final ui.Image image = await boundary.toImage(pixelRatio: pixelRatio);
      final ByteData? byteData =
      await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } catch (e) {
      debugPrint('PNG export error: $e');
      return null;
    }
  }
}

class CustomSignatureCanvas extends StatefulWidget {
  final SignatureCanvasController controller;
  final Color penColor;
  final double strokeWidth;
  final bool isTransparent;
  final Color solidBackgroundColor;

  const CustomSignatureCanvas({
    super.key,
    required this.controller,
    required this.penColor,
    required this.strokeWidth,
    required this.isTransparent,
    this.solidBackgroundColor = Colors.white,
  });

  @override
  State<CustomSignatureCanvas> createState() => _CustomSignatureCanvasState();
}

class _CustomSignatureCanvasState extends State<CustomSignatureCanvas> {
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade400, width: 1.5),
        borderRadius: BorderRadius.circular(12),
        // Checkerboard feel ke liye light grey hint jab transparent mode on ho
        color: widget.isTransparent
            ? Colors.grey.shade100
            : widget.solidBackgroundColor,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: GestureDetector(
          onPanStart: (details) {
            setState(() {
              widget.controller.startStroke(details.localPosition);
            });
          },
          onPanUpdate: (details) {
            setState(() {
              widget.controller.updateStroke(details.localPosition);
            });
          },
          onPanEnd: (_) {
            setState(() {
              widget.controller.endStroke(widget.penColor, widget.strokeWidth);
            });
          },
          child: RepaintBoundary(
            key: widget.controller.boundaryKey,
            child: Container(
              width: double.infinity,
              height: double.infinity,
              // Transparent mode mein background bilkul transparent export hoga
              color: widget.isTransparent
                  ? Colors.transparent
                  : widget.solidBackgroundColor,
              child: CustomPaint(
                painter: _SignaturePainter(
                  strokes: widget.controller.strokes,
                  currentPoints: widget.controller._currentPoints,
                  currentColor: widget.penColor,
                  currentWidth: widget.strokeWidth,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignaturePainter extends CustomPainter {
  final List<SignatureStroke> strokes;
  final List<Offset> currentPoints;
  final Color currentColor;
  final double currentWidth;

  _SignaturePainter({
    required this.strokes,
    required this.currentPoints,
    required this.currentColor,
    required this.currentWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _drawStroke(canvas, stroke.points, stroke.color, stroke.strokeWidth);
    }
    if (currentPoints.isNotEmpty) {
      _drawStroke(canvas, currentPoints, currentColor, currentWidth);
    }
  }

  void _drawStroke(
      Canvas canvas, List<Offset> points, Color color, double width) {
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width
      ..style = PaintingStyle.stroke;

    if (points.length == 1) {
      canvas.drawCircle(points.first, width / 2, paint..style = PaintingStyle.fill);
      return;
    }

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}
