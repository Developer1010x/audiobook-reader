import 'dart:math' as math;

import 'package:audiobook_reader/core/brand.dart';
import 'package:flutter/material.dart';

export 'package:audiobook_reader/core/brand.dart';

/// The mark: a waveform rising from an open book.
///
/// Drawn in code rather than loaded as an image, so it can be animated: [open]
/// opens the book from its spine and [rise] raises the waveform, each from 0
/// to 1.
class AudierMark extends StatelessWidget {
  const AudierMark({super.key, this.size = 96, this.open = 1, this.rise = 1});

  final double size;
  final double open;
  final double rise;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(open: open, rise: rise),
      );
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.open, required this.rise});

  final double open;
  final double rise;

  // Bar heights, centre first, in the icon's 512-unit grid.
  static const _bars = [(0.0, 164.0), (-64.0, 112.0), (64.0, 112.0), (-128.0, 64.0), (128.0, 64.0)];

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 512;
    canvas.scale(s);

    // The waveform, each bar a little after the one inside it.
    final voice = Paint()
      ..shader = Brand.voiceGradient.createShader(const Rect.fromLTWH(0, 96, 512, 164));
    for (final (i, (dx, h)) in _bars.indexed) {
      final start = (i == 0 ? 0 : (i + 1) ~/ 2) * 0.18;
      final t = Curves.easeOutBack.transform(((rise - start) / (1 - start)).clamp(0.0, 1.0));
      if (t <= 0) continue;
      final height = math.max(40.0, h * t);
      final cx = 256 + dx;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, 178), width: 40, height: height),
          const Radius.circular(20),
        ),
        voice,
      );
    }

    // The book, opening from the spine.
    if (open <= 0) return;
    final page = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Color(0xFFDCD8FF)],
      ).createShader(const Rect.fromLTWH(84, 272, 344, 146));
    final w = 172 * Curves.easeOutCubic.transform(open.clamp(0.0, 1.0));
    for (final side in [-1.0, 1.0]) {
      final edge = 256 + side * w;
      final path = Path()
        ..moveTo(256, 418)
        ..cubicTo(256 + side * w * 0.29, 392, 256 + side * w * 0.65, 384, edge, 394)
        ..lineTo(edge, 284)
        ..cubicTo(256 + side * w * 0.65, 272, 256 + side * w * 0.29, 280, 256, 308)
        ..close();
      canvas.drawPath(path, page);
    }
    canvas.drawLine(
      const Offset(256, 308),
      const Offset(256, 418),
      Paint()
        ..color = Brand.night.withValues(alpha: 0.28)
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.open != open || old.rise != rise;
}
