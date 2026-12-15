import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

const _grayscale = <double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
];

/// Effects stacked on one subtree. Order matters (blur-then-clip differs from
/// clip-then-blur), so these check that modifier order / layer nesting is
/// preserved as the schema requires ("applied in array order").
class CombinedPage extends StatelessWidget {
  const CombinedPage({super.key});

  @override
  Widget build(BuildContext context) {
    return EffectPage(
      title: 'Combined & nested',
      cases: [
        EffectCase(
          id: 'combo_clip_then_blur',
          title: 'Blur(ClipOval(content))',
          expected: 'clip applied first, then blur: edges of the oval are soft',
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
            child: const ClipOval(child: SampleContent()),
          ),
        ),
        EffectCase(
          id: 'combo_blur_then_clip',
          title: 'ClipOval(Blur(content))',
          expected: 'blur applied first, then clip: edges of the oval are sharp',
          child: ClipOval(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              child: const SampleContent(),
            ),
          ),
        ),
        EffectCase(
          id: 'combo_deep_nesting',
          title: '5-level nesting',
          expected:
              'clip > opacity > blur > colorMatrix > mask: deep layer tree, '
              'stable ids',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Opacity(
              opacity: 0.85,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5),
                child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix(_grayscale),
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (rect) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black, Colors.transparent],
                    ).createShader(rect),
                    child: const SampleContent(width: 200),
                  ),
                ),
              ),
            ),
          ),
        ),
        EffectCase(
          id: 'combo_siblings',
          title: 'Sibling layers with different effects',
          expected: 'one parent, three child layers in back-to-front order',
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              const Opacity(
                opacity: 0.5,
                child: SampleContent(width: 90, height: 90, label: 'α'),
              ),
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                child: const SampleContent(width: 90, height: 90, label: 'σ'),
              ),
              const ClipOval(
                child: SampleContent(width: 90, height: 90, label: '○'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
