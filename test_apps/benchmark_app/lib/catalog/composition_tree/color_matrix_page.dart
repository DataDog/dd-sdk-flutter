// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

/// A color matrix for `ColorFilter.matrix`: 4 rows (R, G, B, A outputs) of 5
/// values (R, G, B, A inputs, then an offset in 0..255).
typedef _ColorMatrix = List<List<double>>;

ColorFilter _filter(_ColorMatrix rows) {
  assert(rows.length == 4 && rows.every((row) => row.length == 5));
  return ColorFilter.matrix([for (final row in rows) ...row]);
}

const _ColorMatrix _grayscale = [
  [0.2126, 0.7152, 0.0722, 0, 0],
  [0.2126, 0.7152, 0.0722, 0, 0],
  [0.2126, 0.7152, 0.0722, 0, 0],
  [0, 0, 0, 1, 0],
];

const _ColorMatrix _invert = [
  [-1, 0, 0, 0, 255],
  [0, -1, 0, 0, 255],
  [0, 0, -1, 0, 255],
  [0, 0, 0, 1, 0],
];

/// Saturation matrix (same formula as SVG `feColorMatrix type="saturate"`).
_ColorMatrix _saturate(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  return [
    [r + (1 - r) * s, g - g * s, b - b * s, 0, 0],
    [r - r * s, g + (1 - g) * s, b - b * s, 0, 0],
    [r - r * s, g - g * s, b + (1 - b) * s, 0, 0],
    [0, 0, 0, 1, 0],
  ];
}

/// Adds [bias] (in -1..1) to R, G and B.
_ColorMatrix _brightness(double bias) {
  final o = bias * 255;
  return [
    [1, 0, 0, 0, o],
    [0, 1, 0, 0, o],
    [0, 0, 1, 0, o],
    [0, 0, 0, 1, 0],
  ];
}

class ColorMatrixPage extends StatelessWidget {
  const ColorMatrixPage({super.key});

  @override
  Widget build(BuildContext context) {
    return CatalogScreen(
      title: 'Color filters',
      children: [
        _matrixCase('cm_grayscale', 'Grayscale matrix', _grayscale),
        _matrixCase('cm_invert', 'Invert matrix (offset column)', _invert),
        _matrixCase('cm_saturate_0_2', 'Desaturate s=0.2', _saturate(0.2)),
        _matrixCase('cm_brightness_up', 'Brightness +0.3', _brightness(0.3)),
      ],
    );
  }

  static Widget _matrixCase(String id, String title, _ColorMatrix matrix) {
    return EffectCase(
      id: id,
      title: title,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          const SampleContent(width: 120, label: 'src'),
          ColorFiltered(
            colorFilter: _filter(matrix),
            child: const SampleContent(width: 120, label: 'fx'),
          ),
        ],
      ),
    );
  }
}
