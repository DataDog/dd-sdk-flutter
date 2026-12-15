// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:benchmark_app/benchmark/benchmark.dart';
import 'package:benchmark_app/benchmark/datadog_setup.dart';
import 'package:benchmark_app/catalog/catalog.dart';
import 'package:flutter/widgets.dart';

/// The run (scenario + baseline/instrumented) comes from the launch arguments
/// Synthetics passes, or from `--dart-define` locally; see README.md.
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Benchmark.run(
    app: (launch, navigatorObservers) => BenchmarkAppRoot(
      launch: launch,
      child: CatalogApp(title: 'Catalog', navigatorObservers: navigatorObservers),
    ),
  );
}
