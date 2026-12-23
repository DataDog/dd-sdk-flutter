// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

/// Effects whose parameters change over time, and layers that appear and
/// disappear. Exercises incremental `compositionTreeMutationData`: layer
/// updates keyed by stable layer id, adds and removes.
///
/// The pause button freezes every animation so a full snapshot can be taken at
/// a known state.
class AnimatedPage extends StatefulWidget {
  const AnimatedPage({super.key});

  @override
  State<AnimatedPage> createState() => _AnimatedPageState();
}

class _AnimatedPageState extends State<AnimatedPage> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  )..repeat(reverse: true);

  bool _showLayer = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _togglePause() {
    setState(() {
      _controller.isAnimating ? _controller.stop() : _controller.repeat(reverse: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return CatalogScreen(
      title: 'Animated',
      actions: [
        IconButton(
          key: const ValueKey('animated_pause'),
          tooltip: _controller.isAnimating ? 'Pause' : 'Resume',
          icon: Icon(_controller.isAnimating ? Icons.pause : Icons.play_arrow),
          onPressed: _togglePause,
        ),
      ],
      children: [
        EffectCase(
          id: 'anim_opacity',
          title: 'Opacity 0 → 1',
          child: FadeTransition(
            opacity: _controller,
            child: const SampleContent(),
          ),
        ),
        EffectCase(
          id: 'anim_blur',
          title: 'Blur σ 0 → 10',
          child: AnimatedBuilder(
            animation: _controller,
            builder: (_, child) {
              final sigma = _controller.value * 10;
              return ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: child,
              );
            },
            child: const SampleContent(),
          ),
        ),
        EffectCase(
          id: 'anim_clip_reveal',
          title: 'Circular reveal clip',
          child: AnimatedBuilder(
            animation: _controller,
            builder: (_, child) => ClipPath(
              clipper: _CircleRevealClipper(_controller.value),
              child: child,
            ),
            child: const SampleContent(width: 200),
          ),
        ),
        EffectCase(
          id: 'anim_layer_add_remove',
          title: 'Layer added / removed',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 100,
                child: _showLayer
                    ? Opacity(
                        key: const ValueKey('toggled_layer'),
                        opacity: 0.6,
                        child: ImageFiltered(
                          imageFilter: ui.ImageFilter.blur(sigmaX: 2, sigmaY: 2),
                          child: const SampleContent(height: 100),
                        ),
                      )
                    : const SampleContent(height: 100, label: 'plain'),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 32,
                child: FilledButton.tonal(
                  key: const ValueKey('toggle_layer_button'),
                  onPressed: () => setState(() => _showLayer = !_showLayer),
                  child: Text(_showLayer ? 'Remove layer' : 'Add layer'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CircleRevealClipper extends CustomClipper<Path> {
  _CircleRevealClipper(this.progress);

  final double progress;

  @override
  Path getClip(Size size) {
    final maxRadius = size.longestSide * 0.75;
    return Path()..addOval(
      Rect.fromCircle(
        center: size.center(Offset.zero),
        radius: math.max(1, maxRadius * progress),
      ),
    );
  }

  @override
  bool shouldReclip(_CircleRevealClipper oldClipper) => oldClipper.progress != progress;
}
