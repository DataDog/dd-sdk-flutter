// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:ffi' as ffi;

import 'package:datadog_flutter_plugin_desktop/src/ffi_bindings.dart';
import 'package:datadog_flutter_plugin_desktop/src/rum_desktop_platform.dart';
import 'package:datadog_flutter_plugin_platform_interface/datadog_flutter_plugin_platform_interface.dart';
import 'package:datadog_flutter_plugin_platform_interface/datadog_internal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'ffi_test_helpers.dart';

class MockSdkFfi extends Mock implements DdSdkFfi {}

void main() {
  final rum = ffi.Pointer<dd_rum_t>.fromAddress(0x3000);

  late MockSdkFfi sdk;
  late DdRumDesktopPlatform platform;
  late Completer<void> firstFrame;

  setUpAll(() {
    registerFallbackValue(ffi.nullptr.cast<dd_rum_t>());
    registerFallbackValue(ffi.nullptr.cast<dd_attribute_t>());
    registerFallbackValue(ffi.nullptr.cast<ffi.Char>());
  });

  setUp(() {
    sdk = MockSdkFfi();
    firstFrame = Completer<void>();
    platform = DdRumDesktopPlatform(
      sdk,
      rum,
      waitForFirstFrame: () => firstFrame.future,
    );
  });

  Future<void> enable() => platform.enable(
    InternalLogger(),
    DatadogRumConfiguration(applicationId: 'application-id'),
  );

  group('addFeatureFlagEvaluation', () {
    final cases = <({Object value, void Function(MockSdkFfi) verifySet})>[
      (
        value: true,
        verifySet: (sdk) =>
            verify(() => sdk.dd_attribute_set_bool(any(), true)).called(1),
      ),
      (
        value: 42,
        verifySet: (sdk) =>
            verify(() => sdk.dd_attribute_set_int(any(), 42)).called(1),
      ),
      (
        value: 1.5,
        verifySet: (sdk) =>
            verify(() => sdk.dd_attribute_set_double(any(), 1.5)).called(1),
      ),
      (
        value: 'variant-a',
        verifySet: (sdk) =>
            verify(() => sdk.dd_attribute_set_string(any(), any())).called(1),
      ),
    ];

    for (final c in cases) {
      test(
        'passes the flag name and ${c.value.runtimeType} value to the C SDK',
        () async {
          String? name;
          ffi.Pointer<dd_attribute_t>? value;
          when(
            () => sdk.dd_rum_add_feature_flag_evaluation(any(), any(), any()),
          ).thenAnswer((invocation) {
            name = nativeString(invocation.positionalArguments[1]);
            value =
                invocation.positionalArguments[2]
                    as ffi.Pointer<dd_attribute_t>;
          });

          await platform.addFeatureFlagEvaluation('my-flag', c.value);

          verify(
            () => sdk.dd_rum_add_feature_flag_evaluation(rum, any(), any()),
          ).called(1);
          expect(name, 'my-flag');
          expect(value?.address, isNot(0));
          c.verifySet(sdk);
        },
      );
    }

    test('does not reach the C SDK after deinitialize', () async {
      await platform.deinitialize();

      await platform.addFeatureFlagEvaluation('my-flag', true);

      verifyNever(
        () => sdk.dd_rum_add_feature_flag_evaluation(any(), any(), any()),
      );
    });
  });

  test(
    'enable reports app display initialized after the first frame',
    () async {
      await enable();
      verifyNever(() => sdk.dd_rum_report_app_display_initialized(any()));

      firstFrame.complete();
      await pumpEventQueue();

      verify(() => sdk.dd_rum_report_app_display_initialized(rum)).called(1);
    },
  );

  test(
    'enable does not report app display initialized after deinitialize',
    () async {
      await enable();
      await platform.deinitialize();

      firstFrame.complete();
      await pumpEventQueue();

      verifyNever(() => sdk.dd_rum_report_app_display_initialized(any()));
    },
  );

  test('reportAppFullyDisplayed reports to native rum', () async {
    await platform.reportAppFullyDisplayed();

    verify(() => sdk.dd_rum_report_app_fully_displayed(rum)).called(1);
  });

  test('reportAppFullyDisplayed does nothing after deinitialize', () async {
    await platform.deinitialize();

    await platform.reportAppFullyDisplayed();

    verifyNever(() => sdk.dd_rum_report_app_fully_displayed(any()));
  });
}
