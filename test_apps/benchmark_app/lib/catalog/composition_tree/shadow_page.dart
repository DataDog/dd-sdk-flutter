import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class ShadowPage extends StatelessWidget {
  const ShadowPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const EffectPage(
      title: 'Shadows',
      cases: [
        EffectCase(
          id: 'shadow_box',
          title: 'BoxShadow',
          expected: 'shadow(#00000066, offset 0,8, radius 12) with rect path',
          child: _ShadowBox(
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Color(0x66000000),
                  offset: Offset(0, 8),
                  blurRadius: 12,
                ),
              ],
            ),
          ),
        ),
        EffectCase(
          id: 'shadow_colored_rounded',
          title: 'Coloured shadow, rounded',
          expected: 'shadow colour #E91E6399, rrect path',
          child: _ShadowBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.all(Radius.circular(20)),
              boxShadow: [
                BoxShadow(
                  color: Color(0x99E91E63),
                  offset: Offset(6, 6),
                  blurRadius: 16,
                ),
              ],
            ),
          ),
        ),
        EffectCase(
          id: 'shadow_multiple',
          title: 'Multiple BoxShadows',
          expected: 'two shadow modifiers (or two layers), back-to-front order',
          child: _ShadowBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.all(Radius.circular(12)),
              boxShadow: [
                BoxShadow(
                  color: Color(0x40000000),
                  offset: Offset(0, 1),
                  blurRadius: 3,
                ),
                BoxShadow(
                  color: Color(0x264CAF50),
                  offset: Offset(0, 16),
                  blurRadius: 24,
                ),
              ],
            ),
          ),
        ),
        EffectCase(
          id: 'shadow_physical_model',
          title: 'PhysicalModel elevation 12, circle',
          expected: 'PhysicalModelLayer: elevation shadow with oval path',
          child: PhysicalModel(
            color: Colors.white,
            elevation: 12,
            shape: BoxShape.circle,
            shadowColor: Colors.black,
            child: SizedBox(width: 110, height: 110),
          ),
        ),
      ],
    );
  }
}

class _ShadowBox extends StatelessWidget {
  const _ShadowBox({required this.decoration});

  final BoxDecoration decoration;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 140,
      height: 90,
      decoration: decoration,
      alignment: Alignment.center,
      child: const Text('Box'),
    );
  }
}
