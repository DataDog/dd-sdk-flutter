// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'datadog_profiling_configuration.dart';

/// Adds profiling to a [DatadogConfiguration].
extension DatadogProfilingExtension on DatadogConfiguration {
  /// Enables continuous profiling with the given [configuration].
  void enableProfiling(DatadogProfilingConfiguration configuration) =>
      addPlugin(DatadogProfilingPluginConfiguration(configuration));
}

/// Plugin configuration that creates a [DatadogProfilingPlugin].
final class DatadogProfilingPluginConfiguration
    extends DatadogPluginConfiguration {
  final DatadogProfilingConfiguration configuration;

  const DatadogProfilingPluginConfiguration(this.configuration);

  @override
  DatadogPlugin create(DatadogSdk instance) =>
      DatadogProfilingPlugin(instance, configuration);
}

/// Enables the native profilers on Android and iOS.
final class DatadogProfilingPlugin extends DatadogPlugin {
  final DatadogProfilingConfiguration _configuration;
  final MethodChannel _channel;

  DatadogProfilingPlugin(
    super.instance,
    this._configuration, {
    MethodChannel? channel,
  }) : _channel =
           channel ?? const MethodChannel('datadog_sdk_flutter.profiling');

  static bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initialize() {
    final logger = instance.internalLogger;
    if (!_isMobile) {
      logger.debug('Profiling is only supported on Android and iOS.');
      return;
    }

    final encoded = _configuration.toJson();
    for (final (name, input) in [
      (
        'applicationLaunchSampleRate',
        _configuration.applicationLaunchSampleRate,
      ),
      ('continuousSampleRate', _configuration.continuousSampleRate),
    ]) {
      if (input != null && input != encoded[name]) {
        final fallback = switch (encoded[name]) {
          final value? => '$value will be used',
          null => 'the native default will be used',
        };
        logger.warn('Profiling $name $input is out of range; $fallback.');
      }
    }

    unawaited(
      _channel.invokeMethod<void>('enable', encoded).catchError((Object e) {
        logger.error('Failed to enable profiling: $e');
      }),
    );
  }

  @override
  void initializeFromBackgroundIsolate() {}
}
