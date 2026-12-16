// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:benchmark_app/catalog/catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('menu lists every section', (tester) async {
    await tester.pumpWidget(const CatalogApp(title: 'Catalog'));
    expect(find.text('Controls'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Composition Tree'), 200);
    expect(find.text('Composition Tree'), findsOneWidget);
  });

  for (final section in catalogSections) {
    for (final item in section.items) {
      testWidgets('${section.title} / ${item.title} builds', (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(MaterialApp(home: Builder(builder: item.builder)));
        await tester.pump(const Duration(milliseconds: 100));

        // Scroll through so every lazily built child is built.
        final scrollable = find.byType(Scrollable);
        if (scrollable.evaluate().isNotEmpty) {
          for (var i = 0; i < 30; i++) {
            await tester.drag(scrollable.first, const Offset(0, -300));
            await tester.pump(const Duration(milliseconds: 50));
          }
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
