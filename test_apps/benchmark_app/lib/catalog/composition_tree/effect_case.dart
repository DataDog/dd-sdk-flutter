// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:benchmark_app/assets.dart';

/// One labelled effect. The case is framed on a photo ([background], picked from [id] by default)
/// so transparency, blending and backdrop blur are visible against real
/// image content.
class EffectCase extends StatelessWidget {
  const EffectCase({
    super.key,
    required this.id,
    required this.title,
    required this.child,
    this.height = 160,
    this.background,
  });

  final String id;
  final String title;
  final Widget child;
  final double height;

  /// Asset path of the backdrop photo. Defaults to [Photos.forKey] of [id].
  final String? background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        SizedBox(
          height: height,
          width: double.infinity,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(background ?? Photos.forKey(id), fit: BoxFit.cover),
                Center(child: child),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Subject of every effect: a gradient tile with a label and some shapes.
class SampleContent extends StatelessWidget {
  const SampleContent({
    super.key,
    this.width = 140,
    this.height = 120,
    this.label = 'Aa',
    this.colors = const [Color(0xFF3F51B5), Color(0xFFE91E63)],
  });

  final double width;
  final double height;
  final String label;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 10,
            top: 10,
            child: Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(
                color: Color(0xFFFFEB3B),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            right: 10,
            bottom: 10,
            child: Container(width: 36, height: 18, color: const Color(0xFF4CAF50)),
          ),
          Center(
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 32,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Five-pointed star path, used for clips and shaped shadows.
Path starPath(Size size, {int points = 5, double innerRatio = 0.45}) {
  final center = size.center(Offset.zero);
  final outer = math.min(size.width, size.height) / 2;
  final inner = outer * innerRatio;
  final path = Path();
  for (var i = 0; i < points * 2; i++) {
    final r = i.isEven ? outer : inner;
    final a = -math.pi / 2 + i * math.pi / points;
    final p = center + Offset(math.cos(a) * r, math.sin(a) * r);
    i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
  }
  return path..close();
}
