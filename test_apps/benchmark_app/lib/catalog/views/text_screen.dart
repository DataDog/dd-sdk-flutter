// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/material.dart';

import 'package:benchmark_app/catalog/catalog.dart';

class TextScreen extends StatelessWidget {
  const TextScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return CatalogScreen(
      title: 'Text',
      children: [
        CatalogGroup(
          label: 'Type scale',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Headline', style: t.headlineMedium),
              Text('Title', style: t.titleLarge),
              Text('Body', style: t.bodyLarge),
              Text('Label', style: t.labelSmall),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Weights',
          child: Wrap(
            spacing: 12,
            children: [
              for (final w in [FontWeight.w100, FontWeight.w400, FontWeight.w700, FontWeight.w900])
                Text('w${w.value}', style: TextStyle(fontSize: 18, fontWeight: w)),
            ],
          ),
        ),
        const CatalogGroup(
          label: 'Styles & decorations',
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            children: [
              Text('Italic', style: TextStyle(fontStyle: FontStyle.italic)),
              Text('Underline', style: TextStyle(decoration: TextDecoration.underline)),
              Text('Line through', style: TextStyle(decoration: TextDecoration.lineThrough)),
              Text(
                'Wavy',
                style: TextStyle(
                  decoration: TextDecoration.underline,
                  decorationStyle: TextDecorationStyle.wavy,
                  decorationColor: Colors.red,
                ),
              ),
              Text(
                'Shadow',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  shadows: [Shadow(color: Colors.black38, offset: Offset(2, 2), blurRadius: 3)],
                ),
              ),
              Text(
                'Monospace',
                style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo']),
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Colors',
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('Indigo', style: TextStyle(color: Colors.indigo, fontSize: 18)),
              Text('Highlighted', style: TextStyle(fontSize: 18, backgroundColor: Colors.yellow.shade300)),
              Text(
                'Gradient',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  foreground: Paint()
                    ..shader = const LinearGradient(
                      colors: [Colors.indigo, Colors.pink],
                    ).createShader(const Rect.fromLTWH(0, 0, 110, 30)),
                ),
              ),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Alignment',
          child: Column(
            children: [
              for (final align in [TextAlign.left, TextAlign.center, TextAlign.right])
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 4),
                  padding: const EdgeInsets.all(4),
                  color: Colors.indigo.withValues(alpha: 0.06),
                  child: Text('Short line\nA noticeably longer line', textAlign: align),
                ),
            ],
          ),
        ),
        const CatalogGroup(
          label: 'Overflow',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_long, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(_long, maxLines: 2, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        CatalogGroup(
          label: 'Rich text',
          child: Text.rich(
            TextSpan(
              style: const TextStyle(fontSize: 16, color: Colors.black87),
              children: [
                const TextSpan(text: 'Mixed '),
                const TextSpan(
                  text: 'bold',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const TextSpan(text: ', '),
                const TextSpan(
                  text: 'colored',
                  style: TextStyle(color: Colors.indigo),
                ),
                const TextSpan(text: ', '),
                const TextSpan(text: 'large', style: TextStyle(fontSize: 24)),
                const TextSpan(text: ' spans and an inline icon '),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Icon(Icons.star, color: Colors.amber.shade700, size: 20),
                ),
              ],
            ),
          ),
        ),
        const CatalogGroup(
          label: 'Scripts & direction',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Español: ¿Dónde está la biblioteca?'),
              Text('日本語: こんにちは世界'),
              Text('العربية: مرحبا بالعالم', textDirection: TextDirection.rtl),
            ],
          ),
        ),
      ],
    );
  }
}

const _long =
    'The quick brown fox jumps over the lazy dog, and then it keeps going '
    'and going well past the edge of the screen.';
