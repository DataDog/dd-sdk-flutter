import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class BlurPage extends StatelessWidget {
  const BlurPage({super.key});

  @override
  Widget build(BuildContext context) {
    return EffectPage(
      title: 'Gaussian blur',
      cases: [
        EffectCase(
          id: 'blur_image_filtered_4',
          title: 'ImageFiltered blur σ=4',
          expected: 'layer + gaussianBlur(radius: 4)',
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
            child: const SampleContent(),
          ),
        ),
        EffectCase(
          id: 'blur_anisotropic',
          title: 'Anisotropic blur σx=10 σy=0',
          expected:
              'schema has a single radius: documents the lossy case '
              '(expect max/avg or skipped)',
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 0),
            child: const SampleContent(),
          ),
        ),
        EffectCase(
          id: 'blur_backdrop',
          title: 'BackdropFilter (frosted glass)',
          expected:
              'backdrop blur: blurs what is BEHIND, not the child. '
              'Not expressible as a layer modifier; record what the recorder does',
          child: const _FrostedGlass(),
        ),
      ],
    );
  }
}

class _FrostedGlass extends StatelessWidget {
  const _FrostedGlass();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 260,
      height: 130,
      child: Stack(
        children: [
          const Positioned.fill(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                SampleContent(width: 100, height: 100, label: 'A'),
                SampleContent(
                  width: 100,
                  height: 100,
                  label: 'B',
                  colors: [Color(0xFF009688), Color(0xFFFF9800)],
                ),
              ],
            ),
          ),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                child: Container(
                  width: 160,
                  height: 70,
                  color: Colors.white.withValues(alpha: 0.25),
                  alignment: Alignment.center,
                  child: const Text('Frosted', style: TextStyle(fontSize: 20)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
