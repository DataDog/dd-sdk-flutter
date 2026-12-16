import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

/// Flutter `ColorFilter.matrix` uses a row-major 4x5 matrix where the offset
/// column is in 0..255 (unlike CoreImage / SVG, where it is 0..1).
const _grayscale = <double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];

const _invert = <double>[
  -1, 0, 0, 0, 255, //
  0, -1, 0, 0, 255,
  0, 0, -1, 0, 255,
  0, 0, 0, 1, 0,
];

/// Saturation matrix (same formula as SVG `feColorMatrix type="saturate"`).
List<double> _saturate(double s) {
  const r = 0.2126, g = 0.7152, b = 0.0722;
  return [
    r + (1 - r) * s, g - g * s, b - b * s, 0, 0, //
    r - r * s, g + (1 - g) * s, b - b * s, 0, 0,
    r - r * s, g - g * s, b + (1 - b) * s, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// Adds a signed bias to RGB. [bias] is in -1..1 (schema units); Flutter wants
/// 0..255 offsets.
List<double> _brightness(double bias) {
  final o = bias * 255;
  return [
    1, 0, 0, 0, o, //
    0, 1, 0, 0, o,
    0, 0, 1, 0, o,
    0, 0, 0, 1, 0,
  ];
}

class ColorMatrixPage extends StatelessWidget {
  const ColorMatrixPage({super.key});

  @override
  Widget build(BuildContext context) {
    return EffectPage(
      title: 'Color filters',
      cases: [
        _matrixCase('cm_grayscale', 'Grayscale matrix', 'colorMatrix', _grayscale),
        _matrixCase(
          'cm_invert',
          'Invert matrix (offset column)',
          'colorMatrix with offsets: check 0..255 vs 0..1 conversion',
          _invert,
        ),
        _matrixCase(
          'cm_saturate_0_2',
          'Desaturate s=0.2',
          'saturate(0.2) if recognised, otherwise colorMatrix',
          _saturate(0.2),
        ),
        _matrixCase(
          'cm_brightness_up',
          'Brightness +0.3',
          'brightnessBias(0.3) if recognised, otherwise colorMatrix',
          _brightness(0.3),
        ),
      ],
    );
  }

  static Widget _matrixCase(
    String id,
    String title,
    String expected,
    List<double> matrix,
  ) {
    return EffectCase(
      id: id,
      title: title,
      expected: expected,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          const SampleContent(width: 120, label: 'src'),
          ColorFiltered(
            colorFilter: ColorFilter.matrix(matrix),
            child: const SampleContent(width: 120, label: 'fx'),
          ),
        ],
      ),
    );
  }
}
