import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/composition_tree/effect_case.dart';

class MaskPage extends StatefulWidget {
  const MaskPage({super.key});

  @override
  State<MaskPage> createState() => _MaskPageState();
}

class _MaskPageState extends State<MaskPage> {
  /// Procedurally generated mask image, so the mask-image case needs no assets.
  ui.Image? _stripes;

  @override
  void initState() {
    super.initState();
    _buildStripes().then((img) {
      if (mounted) setState(() => _stripes = img);
    });
  }

  @override
  void dispose() {
    _stripes?.dispose();
    super.dispose();
  }

  static Future<ui.Image> _buildStripes() {
    const size = 32;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, size / 2, size * 1.0),
      Paint()..color = Colors.black,
    );
    canvas.drawRect(
      const Rect.fromLTWH(size / 2, 0, size / 2, size * 1.0),
      Paint()..color = const Color(0x33000000),
    );
    return recorder.endRecording().toImage(size, size);
  }

  @override
  Widget build(BuildContext context) {
    return EffectPage(
      title: 'Masks',
      cases: [
        EffectCase(
          id: 'mask_linear_fade',
          title: 'ShaderMask linear fade (dstIn)',
          expected: 'maskImage with alpha gradient, or child layer destinationIn',
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              colors: [Colors.black, Colors.transparent],
            ).createShader(rect),
            child: const SampleContent(width: 200),
          ),
        ),
        EffectCase(
          id: 'mask_radial_vignette',
          title: 'ShaderMask radial vignette',
          expected: 'maskImage with radial alpha',
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const RadialGradient(
              colors: [Colors.black, Colors.black, Colors.transparent],
              stops: [0, 0.5, 1],
            ).createShader(rect),
            child: const SampleContent(width: 200),
          ),
        ),
        EffectCase(
          id: 'mask_image_stripes',
          title: 'ShaderMask with ImageShader',
          expected: 'maskImage referencing an image resource (stripes)',
          child: _stripes == null
              ? const SizedBox(width: 200, height: 120)
              : ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (_) => ImageShader(
                    _stripes!,
                    TileMode.repeated,
                    TileMode.repeated,
                    Matrix4.identity().storage,
                  ),
                  child: const SampleContent(width: 200),
                ),
        ),
      ],
    );
  }
}
