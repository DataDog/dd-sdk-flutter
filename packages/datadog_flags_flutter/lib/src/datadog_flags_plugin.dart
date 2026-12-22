// Legacy API compatibility until the next major release.
// ignore_for_file: deprecated_member_use

// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:flutter/foundation.dart';

/// Convenience access to the Flutter-integrated Datadog Flags plugin.
@Deprecated(
  'Use OpenFeatureAPI and DatadogRumHook. Removal is planned for the next major version.',
)
extension DatadogSdkFlagsExtension on DatadogSdk {
  /// Returns the configured flags plugin, or `null` when flags integration was
  /// not added to [DatadogConfiguration].
  DatadogFlagsPlugin? get flags => getPlugin<DatadogFlagsPlugin>();
}

/// Adds Flutter SDK integration for the standalone `datadog_flags` package.
///
/// Register this configuration with [DatadogConfiguration.addPlugin] to derive
/// Flags SDK account metadata from the initialized [DatadogSdk] and to add
/// successful flag evaluations to the active RUM view.
@Deprecated(
  'Use DatadogProvider and DatadogRumHook. Removal is planned for the next major version.',
)
class DatadogFlagsPluginConfiguration extends DatadogPluginConfiguration {
  /// Optional Flags SDK configuration overrides.
  ///
  /// When [DatadogFlagsConfiguration.datadogConfig] is omitted, the plugin
  /// derives it from [DatadogConfiguration].
  final DatadogFlagsConfiguration flagsConfiguration;

  /// Whether successful flag evaluations should be added to the active RUM
  /// view through [DatadogRum.addFeatureFlagEvaluation]. Evaluations whose
  /// context opted out of evaluation telemetry are not added.
  final bool rumIntegrationEnabled;

  /// Creates Flutter integration configuration for `datadog_flags`.
  const DatadogFlagsPluginConfiguration({
    this.flagsConfiguration = const DatadogFlagsConfiguration(),
    this.rumIntegrationEnabled = true,
  });

  @override
  DatadogPlugin create(DatadogSdk datadogInstance) {
    return DatadogFlagsPlugin(
      datadogInstance,
      flagsConfiguration: flagsConfiguration,
      rumIntegrationEnabled: rumIntegrationEnabled,
    );
  }
}

/// Flutter integration plugin for Datadog feature flags.
///
/// Use [sharedClient] to evaluate flags with the same API as the standalone
/// `datadog_flags` package. Successful evaluations still emit exposure and
/// flag-evaluation telemetry through `datadog_flags`, except flag-evaluation
/// telemetry for contexts that opted out; this plugin only adds the
/// Flutter-specific setup and RUM feature flag tagging.
@Deprecated(
  'Use DatadogProvider and DatadogRumHook. Removal is planned for the next major version.',
)
class DatadogFlagsPlugin extends DatadogPlugin {
  final DatadogFlagsConfiguration _flagsConfiguration;
  final bool _rumIntegrationEnabled;
  final DatadogFlags _flags;
  final Map<String, DatadogFlutterFlagsClient> _clients = {};

  Future<void> _ready = Future<void>.value();

  /// Creates a Flutter flags integration plugin.
  DatadogFlagsPlugin(
    super.instance, {
    required DatadogFlagsConfiguration flagsConfiguration,
    required bool rumIntegrationEnabled,
    @visibleForTesting DatadogFlags? flags,
  }) : _flagsConfiguration = flagsConfiguration,
       _rumIntegrationEnabled = rumIntegrationEnabled,
       _flags = flags ?? DatadogFlags.instance;

  /// Completes when the underlying `datadog_flags` SDK has been configured.
  Future<void> get ready => _ready;

  @override
  void initialize() {
    _ready = _enableFlags();
  }

  /// Returns a named feature flag client.
  ///
  /// Call [DatadogFlutterFlagsClient.initialize] before evaluating flags for a
  /// subject. The client waits for this plugin's [ready] future before fetching
  /// assignments.
  DatadogFlutterFlagsClient sharedClient({
    String name = DatadogFlags.defaultClientName,
  }) {
    if (_clients[name]?._isShutdown ?? false) _clients.remove(name);
    return _clients.putIfAbsent(
      name,
      () => DatadogFlutterFlagsClient(
        name: name,
        resolveDelegate: () async {
          await ready;
          return _flags.sharedClient(name: name);
        },
        addRumFeatureFlagEvaluation: _rumIntegrationEnabled
            ? _addRumFeatureFlagEvaluation
            : null,
        enableEvaluationTelemetryOptOutParameter:
            _flagsConfiguration.enableEvaluationTelemetryOptOutParameter,
      ),
    );
  }

  /// Clears in-memory and stored assignments for all integrated clients.
  Future<void> reset() {
    for (final client in _clients.values) {
      client._resetTelemetryPolicy();
    }
    return _flags.reset();
  }

  @override
  void shutdown() {
    final clients = _clients.values.toList();
    _clients.clear();
    for (final client in clients) {
      unawaited(client.shutdown());
    }
    unawaited(_flags.disable());
  }

  Future<void> _enableFlags() async {
    final datadogConfiguration = instance.configuration;
    if (datadogConfiguration == null) {
      return;
    }

    final flagsSite = datadogFlagsSiteFor(datadogConfiguration.site);
    if (flagsSite == null && _flagsConfiguration.datadogConfig == null) {
      return;
    }

    await _flags.enable(
      configuration: _configurationFor(
        datadogConfiguration: datadogConfiguration,
        flagsSite: flagsSite,
      ),
    );
  }

  DatadogFlagsConfiguration _configurationFor({
    required DatadogConfiguration datadogConfiguration,
    required DatadogFlagsSite? flagsSite,
  }) {
    final flagsDatadogConfig =
        _flagsConfiguration.datadogConfig ??
        DatadogFlagsConfig(
          clientToken: datadogConfiguration.clientToken,
          env: datadogConfiguration.env,
          site: flagsSite!,
          applicationId: datadogConfiguration.rumConfiguration?.applicationId,
          service: datadogConfiguration.service,
          version: datadogConfiguration.versionTag,
        );

    return DatadogFlagsConfiguration(
      customFlagsEndpoint: _flagsConfiguration.customFlagsEndpoint,
      customFlagsHeaders: _flagsConfiguration.customFlagsHeaders,
      initializationTimeout: _flagsConfiguration.initializationTimeout,
      customExposureEndpoint: _flagsConfiguration.customExposureEndpoint,
      trackExposures: _flagsConfiguration.trackExposures,
      customEvaluationEndpoint: _flagsConfiguration.customEvaluationEndpoint,
      trackEvaluations: _flagsConfiguration.trackEvaluations,
      enableEvaluationTelemetryOptOutParameter:
          _flagsConfiguration.enableEvaluationTelemetryOptOutParameter,
      evaluationFlushInterval: _flagsConfiguration.evaluationFlushInterval,
      httpClient: _flagsConfiguration.httpClient,
      datadogConfig: flagsDatadogConfig,
      store: _flagsConfiguration.store,
      dateProvider: _flagsConfiguration.dateProvider,
      flagSelection: _flagsConfiguration.flagSelection,
    );
  }

  void _addRumFeatureFlagEvaluation(String key, Object value) {
    instance.rum?.addFeatureFlagEvaluation(key, value);
  }
}

/// A feature flag client integrated with Flutter RUM feature flag tracking.
@Deprecated(
  'Use OpenFeatureClient. Removal is planned for the next major version.',
)
class DatadogFlutterFlagsClient implements DatadogFlagsClient {
  final Future<DatadogFlagsClient> Function() _resolveDelegate;
  final void Function(String key, Object value)? _addRumFeatureFlagEvaluation;
  final bool _enableEvaluationTelemetryOptOutParameter;
  bool _evaluationTelemetryOptedOut = false;

  DatadogFlagsClient? _delegate;
  Future<DatadogFlagsClient>? _pendingResolve;
  bool _isShutdown = false;
  Future<void>? _shutdownOperation;

  @override
  final String name;

  /// Creates a Flutter-integrated feature flag client.
  @visibleForTesting
  DatadogFlutterFlagsClient({
    required this.name,
    required Future<DatadogFlagsClient> Function() resolveDelegate,
    required void Function(String key, Object value)?
    addRumFeatureFlagEvaluation,
    bool enableEvaluationTelemetryOptOutParameter = false,
  }) : _resolveDelegate = resolveDelegate,
       _enableEvaluationTelemetryOptOutParameter =
           enableEvaluationTelemetryOptOutParameter,
       _addRumFeatureFlagEvaluation = addRumFeatureFlagEvaluation;

  @override
  Future<void> initialize(FlagsEvaluationContext context) async {
    final control =
        context.attributes[FlagsEvaluationContext.evaluationTelemetryOptOutKey];
    _evaluationTelemetryOptedOut =
        _enableEvaluationTelemetryOptOutParameter && control is bool && control;
    final delegate = _resolvedDelegate ?? await _delegateOrResolve();
    if (!_isShutdown) await delegate.initialize(context);
  }

  @override
  FlagDetails<bool> getBooleanDetails({
    required String key,
    required bool defaultValue,
  }) {
    final delegate = _delegate;
    if (delegate == null) {
      return _providerNotReady(key: key, defaultValue: defaultValue);
    }
    return _trackRumEvaluation(
      delegate.getBooleanDetails(key: key, defaultValue: defaultValue),
    );
  }

  @override
  FlagDetails<String> getStringDetails({
    required String key,
    required String defaultValue,
  }) {
    final delegate = _delegate;
    if (delegate == null) {
      return _providerNotReady(key: key, defaultValue: defaultValue);
    }
    return _trackRumEvaluation(
      delegate.getStringDetails(key: key, defaultValue: defaultValue),
    );
  }

  @override
  FlagDetails<int> getIntegerDetails({
    required String key,
    required int defaultValue,
  }) {
    final delegate = _delegate;
    if (delegate == null) {
      return _providerNotReady(key: key, defaultValue: defaultValue);
    }
    return _trackRumEvaluation(
      delegate.getIntegerDetails(key: key, defaultValue: defaultValue),
    );
  }

  @override
  FlagDetails<double> getDoubleDetails({
    required String key,
    required double defaultValue,
  }) {
    final delegate = _delegate;
    if (delegate == null) {
      return _providerNotReady(key: key, defaultValue: defaultValue);
    }
    return _trackRumEvaluation(
      delegate.getDoubleDetails(key: key, defaultValue: defaultValue),
    );
  }

  @override
  FlagDetails<Object?> getObjectDetails({
    required String key,
    required Object? defaultValue,
  }) {
    final delegate = _delegate;
    if (delegate == null) {
      return _providerNotReady(key: key, defaultValue: defaultValue);
    }
    return _trackRumEvaluation(
      delegate.getObjectDetails(key: key, defaultValue: defaultValue),
    );
  }

  @override
  Future<void> reset() async {
    _evaluationTelemetryOptedOut = false;
    final delegate = _resolvedDelegate ?? await _delegateOrResolve();
    if (!_isShutdown) await delegate.reset();
  }

  @override
  Future<void> shutdown() => _shutdownOperation ??= _shutdown();

  Future<void> _shutdown() async {
    _isShutdown = true;
    _evaluationTelemetryOptedOut = false;
    final delegate = _delegate;
    _delegate = null;
    await delegate?.shutdown();
  }

  void _resetTelemetryPolicy() {
    _evaluationTelemetryOptedOut = false;
  }

  // Preserve call order while initial delegate resolution is still pending.
  DatadogFlagsClient? get _resolvedDelegate =>
      _pendingResolve == null ? _delegate : null;

  Future<DatadogFlagsClient> _delegateOrResolve() {
    if (_isShutdown) {
      throw StateError('This client is shut down. Create a new client.');
    }
    final existing = _delegate;
    if (existing != null) return Future.value(existing);
    return _pendingResolve ??= _resolveDelegate()
        .then((resolved) async {
          if (_isShutdown) {
            // Release late delegates before initialization.
            await resolved.shutdown();
            return resolved;
          }
          _delegate = resolved;
          return resolved;
        })
        .whenComplete(() => _pendingResolve = null);
  }

  FlagDetails<T> _trackRumEvaluation<T>(FlagDetails<T> details) {
    final variant = details.variant;
    if (!_evaluationTelemetryOptedOut &&
        !details.evaluationTelemetryOptedOut &&
        details.error == null &&
        variant != null) {
      _addRumFeatureFlagEvaluation?.call(details.key, variant);
    }
    if (!_evaluationTelemetryOptedOut || details.evaluationTelemetryOptedOut) {
      return details;
    }
    // An unconfigured core does not know this client's opt-out decision.
    return FlagDetails(
      key: details.key,
      value: details.value,
      variant: details.variant,
      reason: details.reason,
      error: details.error,
      evaluationTelemetryOptedOut: true,
      flagMetadata: details.flagMetadata,
    );
  }

  FlagDetails<T> _providerNotReady<T>({
    required String key,
    required T defaultValue,
  }) {
    return FlagDetails(
      key: key,
      value: defaultValue,
      error: FlagEvaluationError.providerNotReady,
      evaluationTelemetryOptedOut: _evaluationTelemetryOptedOut,
    );
  }
}

/// Returns the Flags SDK site matching a Datadog Flutter SDK [site].
///
/// Some Datadog Flutter SDK sites, such as FedRAMP, do not currently have a
/// matching Datadog Flags endpoint.
DatadogFlagsSite? datadogFlagsSiteFor(DatadogSite site) =>
    DatadogFlagsSite.values.asNameMap()[site.name];
