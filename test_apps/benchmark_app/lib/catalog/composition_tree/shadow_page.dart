// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class ShadowPage extends StatelessWidget {
  const ShadowPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const CatalogScreen(
      title: 'Shadows',
      children: [
        EffectCase(
          id: 'shadow_box',
          title: 'BoxShadow',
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
          title: 'Colored shadow, rounded',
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
