// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class ClipPage extends StatelessWidget {
  const ClipPage({super.key});

  @override
  Widget build(BuildContext context) {
    return CatalogScreen(
      title: 'Clipping',
      children: [
        const EffectCase(
          id: 'clip_rrect',
          title: 'ClipRRect radius 24',
          child: ClipRRect(
            borderRadius: BorderRadius.all(Radius.circular(24)),
            child: SampleContent(),
          ),
        ),
        const EffectCase(
          id: 'clip_oval',
          title: 'ClipOval',
          child: ClipOval(child: SampleContent()),
        ),
        const EffectCase(
          id: 'clip_path_star',
          title: 'ClipPath star',
          child: ClipPath(clipper: _StarClipper(), child: SampleContent()),
        ),
        const EffectCase(
          id: 'clip_path_evenodd',
          title: 'ClipPath donut (evenOdd)',
          child: ClipPath(clipper: _DonutClipper(), child: SampleContent()),
        ),
      ],
    );
  }
}

class _StarClipper extends CustomClipper<Path> {
  const _StarClipper();

  @override
  Path getClip(Size size) => starPath(size);

  @override
  bool shouldReclip(_StarClipper oldClipper) => false;
}

class _DonutClipper extends CustomClipper<Path> {
  const _DonutClipper();

  @override
  Path getClip(Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: c, radius: r))
      ..addOval(Rect.fromCircle(center: c, radius: r * 0.45));
  }

  @override
  bool shouldReclip(_DonutClipper oldClipper) => false;
}
