import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:benchmark_app/assets.dart';

/// Scaffold shared by every composition tree page: a scrollable list of [EffectCase]s.
class EffectPage extends StatelessWidget {
  const EffectPage({super.key, required this.title, required this.cases});

  final String title;
  final List<Widget> cases;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final c in cases) ...[c, const SizedBox(height: 16)],
        ],
      ),
    );
  }
}

/// One labelled test case. [id] becomes the widget key (`case_<id>`) so tests
/// can locate it, and [expected] documents what the recorder should emit.
///
/// The case is framed on a photo ([background], picked from [id] by default)
/// so transparency, blending and backdrop blur are visible against real
/// image content.
class EffectCase extends StatelessWidget {
  const EffectCase({
    super.key,
    required this.id,
    required this.title,
    required this.expected,
    required this.child,
    this.height = 160,
    this.background,
  });

  final String id;
  final String title;
  final String expected;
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
        Text(
          expected,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
        ),
        const SizedBox(height: 8),
        SizedBox(
          key: ValueKey('case_$id'),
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
