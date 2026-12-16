import 'package:flutter/material.dart';

class SignatureStroke {
  final List<Offset> points;
  final Color color;
  final double strokeWidth;

  SignatureStroke({
    required this.points,
    required this.color,
    required this.strokeWidth,
  });
}
