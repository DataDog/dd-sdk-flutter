// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

/// Layers composited into their parent with a non-default blend mode.
///
/// The schema's `compositeOperation` has: sourceOver, destinationIn,
/// destinationOut, plusDarker. Flutter equivalents: BlendMode.srcOver, dstIn,
/// dstOut, and (approximately) multiply/plusDarker-like modes. Each case uses
/// a `saveLayer` with the blend mode so a recorder sees an isolated group.
class CompositePage extends StatelessWidget {
  const CompositePage({super.key});

  @override
  Widget build(BuildContext context) {
    return const CatalogScreen(
      title: 'Composite operations',
      children: [
        EffectCase(
          id: 'composite_source_over',
          title: 'srcOver (default)',
          child: _BlendDemo(BlendMode.srcOver),
        ),
        EffectCase(
          id: 'composite_destination_in',
          title: 'dstIn: keep backdrop where circle is',
          child: _BlendDemo(BlendMode.dstIn),
        ),
        EffectCase(
          id: 'composite_destination_out',
          title: 'dstOut: punch a hole',
          child: _BlendDemo(BlendMode.dstOut),
        ),
        EffectCase(
          id: 'composite_multiply',
          title: 'multiply (closest to plusDarker)',
          child: _BlendDemo(BlendMode.multiply),
        ),
      ],
    );
  }
}

/// Draws a gradient square (destination) then a circle group composited with
/// [mode] (source), inside an isolated saveLayer.
class _BlendDemo extends StatelessWidget {
  const _BlendDemo(this.mode);

  final BlendMode mode;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(160, 130),
      painter: _BlendPainter(mode),
    );
  }
}

class _BlendPainter extends CustomPainter {
  const _BlendPainter(this.mode);

  final BlendMode mode;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.saveLayer(bounds, Paint());

    final square = Rect.fromLTWH(0, 0, size.width * 0.7, size.height * 0.75);
    canvas.drawRect(
      square,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF3F51B5), Color(0xFF00BCD4)],
        ).createShader(square),
    );

    canvas.saveLayer(bounds, Paint()..blendMode = mode);
    canvas.drawCircle(
      Offset(size.width * 0.62, size.height * 0.6),
      size.height * 0.38,
      Paint()..color = const Color(0xFFE91E63),
    );
    canvas.restore();

    canvas.restore();
  }

  @override
  bool shouldRepaint(_BlendPainter oldDelegate) => oldDelegate.mode != mode;
}
