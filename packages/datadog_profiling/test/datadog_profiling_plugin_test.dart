// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_flutter_plugin/datadog_internal.dart';
import 'package:datadog_profiling/datadog_profiling.dart';
import 'package:datadog_profiling/src/datadog_profiling_plugin.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockMethodChannel extends Mock implements MethodChannel {}

class MockDatadogSdk extends Mock implements DatadogSdk {}

class MockInternalLogger extends Mock implements InternalLogger {}

void main() {
  late MockMethodChannel channel;
  late MockDatadogSdk sdk;
  late MockInternalLogger logger;

  setUp(() {
    channel = MockMethodChannel();
    logger = MockInternalLogger();
    sdk = MockDatadogSdk();
    when(() => sdk.internalLogger).thenReturn(logger);
    when(
      () => channel.invokeMethod<void>(any(), any()),
    ).thenAnswer((_) async {});
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  DatadogProfilingPlugin createPlugin([
    DatadogProfilingConfiguration configuration =
        const DatadogProfilingConfiguration(continuousSampleRate: 100),
  ]) => DatadogProfilingPlugin(sdk, configuration, channel: channel);

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test(
      'enables native profiling with encoded configuration on $platform',
      () {
        debugDefaultTargetPlatformOverride = platform;

        createPlugin().initialize();

        verify(
          () => channel.invokeMethod<void>('enable', {
            'continuousSampleRate': 100.0,
          }),
        ).called(1);
      },
      skip: kIsWeb,
    );
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.fuchsia,
  ]) {
    test('is a no-op on $platform', () {
      debugDefaultTargetPlatformOverride = platform;

      createPlugin().initialize();

      verifyNever(() => channel.invokeMethod<void>(any(), any()));
    });
  }

  for (final error in <Object>[
    MissingPluginException(),
    PlatformException(code: 'x'),
  ]) {
    test('logs and swallows channel errors: ${error.runtimeType}', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      when(
        () => channel.invokeMethod<void>(any(), any()),
      ).thenAnswer((_) => Future<void>.error(error));
      final uncaught = <Object>[];

      await runZonedGuarded(() async {
        createPlugin().initialize();
        await Future<void>.delayed(Duration.zero);
      }, (e, _) => uncaught.add(e));

      expect(uncaught, isEmpty);
      verify(
        () => logger.error(any(that: contains('Failed to enable profiling'))),
      ).called(1);
    }, skip: kIsWeb);
  }

  test('background isolate does not enable', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    createPlugin().initializeFromBackgroundIsolate();

    verifyNever(() => channel.invokeMethod<void>(any(), any()));
  });

  test('enableProfiling adds one plugin configuration', () {
    final config = DatadogConfiguration(
      clientToken: 'token',
      service: 'service',
      env: 'env',
      site: DatadogSite.us1,
    )..enableProfiling(const DatadogProfilingConfiguration());

    expect(
      config.additionalPlugins.single,
      isA<DatadogProfilingPluginConfiguration>(),
    );
  });

  test('warns when a sample rate is clamped', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    createPlugin(
      const DatadogProfilingConfiguration(continuousSampleRate: 150),
    ).initialize();

    verify(
      () => logger.warn(
        any(
          that: allOf(
            contains('continuousSampleRate 150.0'),
            contains('100.0 will be used'),
          ),
        ),
      ),
    ).called(1);
    verify(
      () =>
          channel.invokeMethod<void>('enable', {'continuousSampleRate': 100.0}),
    ).called(1);
  }, skip: kIsWeb);

  test('warns that the native default is used for a NaN sample rate', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    createPlugin(
      const DatadogProfilingConfiguration(
        applicationLaunchSampleRate: double.nan,
      ),
    ).initialize();

    verify(
      () => logger.warn(
        any(
          that: allOf(
            contains('applicationLaunchSampleRate NaN'),
            contains('out of range; the native default will be used.'),
          ),
        ),
      ),
    ).called(1);
  }, skip: kIsWeb);

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('is a no-op on web with $platform target platform', () {
      debugDefaultTargetPlatformOverride = platform;

      createPlugin().initialize();

      verifyNever(() => channel.invokeMethod<void>(any(), any()));
    }, skip: !kIsWeb);
  }
}
