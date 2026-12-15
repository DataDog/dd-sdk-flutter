import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class ClipPage extends StatelessWidget {
  const ClipPage({super.key});

  @override
  Widget build(BuildContext context) {
    return EffectPage(
      title: 'Clipping',
      cases: [
        const EffectCase(
          id: 'clip_rrect',
          title: 'ClipRRect radius 24',
          expected: 'clip path with arcs/curves for rounded corners',
          child: ClipRRect(
            borderRadius: BorderRadius.all(Radius.circular(24)),
            child: SampleContent(),
          ),
        ),
        const EffectCase(
          id: 'clip_oval',
          title: 'ClipOval',
          expected: 'clip path ellipse',
          child: ClipOval(child: SampleContent()),
        ),
        const EffectCase(
          id: 'clip_path_star',
          title: 'ClipPath star',
          expected: 'clip with arbitrary polygon path, fillRule nonzero',
          child: ClipPath(clipper: _StarClipper(), child: SampleContent()),
        ),
        const EffectCase(
          id: 'clip_path_evenodd',
          title: 'ClipPath donut (evenOdd)',
          expected: 'clip path with fillRule: evenodd (hole in the middle)',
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
