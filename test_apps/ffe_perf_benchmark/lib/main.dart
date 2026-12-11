// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/widgets.dart';

import 'src/bench.dart';

/// Gets one job from the host driver, runs it, and posts the result.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Status('running'));
  final host = BenchHost.forPlatform();
  try {
    final job = await host.fetchJob();
    final result = await runJob(job);
    await host.postResult(result);
    runApp(const _Status('done'));
  } on Object catch (error, stackTrace) {
    await host.postResult({'error': '$error', 'stack': '$stackTrace'});
    runApp(_Status('failed: $error'));
  }
}

class _Status extends StatelessWidget {
  final String text;

  const _Status(this.text);

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: Text('ffe_perf_benchmark: $text')),
  );
}
