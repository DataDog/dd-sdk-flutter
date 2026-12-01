// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2025-Present Datadog, Inc.

import 'dart:io';
import 'dart:typed_data';

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_session_replay/datadog_session_replay.dart';
import 'package:datadog_session_replay/src/capture/recorder.dart';
import 'package:datadog_session_replay/src/processor/processor_worker.dart';
import 'package:datadog_session_replay/src/sr_data_models.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/capture/simple_test_capture.dart';
import 'snapshot_renderer.dart';

typedef TestActions = Future<void> Function();

/// Where the golden images are, relative to this folder.
///
/// The images are git-ignored: they're stored in
/// DataDog/dd-mobile-session-replay-snapshots, and only the pointers to them
/// in `_snapshots_/pointers` are committed. See `tools/sr_snapshots.sh`.
const goldensPath = '_snapshots_/png';

/// Tolerant file comparator pulled directly from the documentation
/// for goldens.  Allows a certain amount of tolerance on golden images,
/// which can happen if images are generated on a different version OS,
/// or on different versions of the same OS.
///
/// Because our goldens are very simple, small differences are unlikely to
/// be flagging an actual bug.
class _TolerantGoldenFileComparator extends LocalFileComparator {
  _TolerantGoldenFileComparator(
    super.testFile, {
    required double precisionTolerance,
  }) : assert(
         0 <= precisionTolerance && precisionTolerance <= 1,
         'precisionTolerance must be between 0 and 1',
       ),
       _precisionTolerance = precisionTolerance;

  /// How much the golden image can differ from the test image.
  ///
  /// It is expected to be between 0 and 1. Where 0 is no difference (the same image)
  /// and 1 is the maximum difference (completely different images).
  final double _precisionTolerance;

  @override
  Future<List<int>> getGoldenBytes(Uri golden) async {
    final file = File.fromUri(basedir.resolveUri(golden));
    if (!file.existsSync()) {
      throw FlutterError(
        'Golden file ${file.path} does not exist. Goldens are stored in '
        'DataDog/dd-mobile-session-replay-snapshots: run '
        '`melos sr_snapshots:pull` to download them, or '
        '`flutter test golden_test --update-goldens` then '
        '`melos sr_snapshots:push` to add a new one.',
      );
    }
    return file.readAsBytes();
  }

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final ComparisonResult result = await GoldenFileComparator.compareLists(
      imageBytes,
      await getGoldenBytes(golden),
    );
    final bool passed =
        result.passed || result.diffPercent <= _precisionTolerance;
    if (passed) {
      result.dispose();
      return true;
    }
    final String error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

Future<void> snapshotTest(
  WidgetTester tester,
  SessionReplayRecorder recorder,
  Widget fixture, {
  TestActions? testActions,
  FontFamilyTransformConfig fontFamilyTransform =
      const FontFamilyTransformConfig(),
}) async {
  DatadogSdk.instance.sdkVerbosity = CoreLoggerLevel.debug;
  final processor = ProcessorWorker(fontFamilyTransform: fontFamilyTransform);
  await tester.pumpWidget(
    SimpleTestCapture(key: Key('key'), recorder: recorder, child: fixture),
  );
  await tester.pumpAndSettle();
  await testActions?.call();
  final previousGoldenFileComparator = goldenFileComparator;
  goldenFileComparator = _TolerantGoldenFileComparator(
    Uri.parse('golden_test/golden_test_helpers.dart'),
    // Allow about a 1% difference. More than that and something broke.
    precisionTolerance: 0.01,
  );
  addTearDown(() => goldenFileComparator = previousGoldenFileComparator);

  List<SRWireframe> wireframes = [];
  await tester.runAsync(() async {
    final capture = await recorder.performCapture();
    // This is a test so safe to ignore invalid use lint
    // ignore: invalid_use_of_visible_for_testing_member
    wireframes = processor.generateWireframes(capture!);
  });

  await tester.pumpWidget(
    CustomPaint(painter: WireframeCustomPainter(wireframes)),
  );
  await tester.pumpAndSettle();
  final goldenName = tester.testDescription.toLowerSnakeCase();
  await expectLater(
    find.byType(CustomPaint),
    matchesGoldenFile('$goldensPath/$goldenName.png'),
  );
}

extension on String {
  String toLowerSnakeCase() {
    return toLowerCase().replaceAll(' ', '_');
  }
}
