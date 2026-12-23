// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class OpacityPage extends StatelessWidget {
  const OpacityPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const CatalogScreen(
      title: 'Opacity',
      children: [
        EffectCase(
          id: 'opacity_half',
          title: 'Opacity(0.5)',
          child: Opacity(opacity: 0.5, child: SampleContent()),
        ),
        EffectCase(
          id: 'opacity_group_overlap',
          title: 'Group opacity over overlapping children',
          child: Opacity(opacity: 0.5, child: _OverlappingCircles()),
        ),
        EffectCase(
          id: 'opacity_nested',
          title: 'Nested Opacity(0.7) > Opacity(0.5)',
          child: Opacity(
            opacity: 0.7,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SampleContent(width: 100, label: '.7'),
                SizedBox(width: 12),
                Opacity(
                  opacity: 0.5,
                  child: SampleContent(width: 100, label: '.35'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OverlappingCircles extends StatelessWidget {
  const _OverlappingCircles();

  @override
  Widget build(BuildContext context) {
    Widget circle(Color c) => Container(
      width: 90,
      height: 90,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle),
    );
    return SizedBox(
      width: 150,
      height: 120,
      child: Stack(
        children: [
          Positioned(left: 0, top: 0, child: circle(Colors.red)),
          Positioned(left: 60, top: 0, child: circle(Colors.blue)),
          Positioned(left: 30, top: 30, child: circle(Colors.green)),
        ],
      ),
    );
  }
}
