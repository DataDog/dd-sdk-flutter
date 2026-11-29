// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:datadog_flutter_plugin_platform_interface/datadog_flutter_plugin_platform_interface.dart';
import 'package:datadog_flutter_plugin_platform_interface/datadog_internal.dart';

import '../web_helpers.dart';

/// Runs the RUM event mappers of a [DatadogRumConfiguration] from the Browser
/// SDK's `beforeSend` callback.
///
/// The Browser SDK keeps changes to a fixed set of fields, so only these are
/// copied back to the event: the view name, URL and referrer, `context`, the
/// action target name, the resource URL, and the error message, stack,
/// fingerprint and resource URL.
///
/// Events of a type without a mapper are not converted to Dart. If a mapper
/// throws, or an event can't be read, the event is sent unmapped.
final class RumWebEventMapper {
  final RumViewEventMapper? _viewEventMapper;
  final RumActionEventMapper? _actionEventMapper;
  final RumResourceEventMapper? _resourceEventMapper;
  final RumErrorEventMapper? _errorEventMapper;
  final RumLongTaskEventMapper? _longTaskEventMapper;
  final InternalLogger _logger;
  final Set<String> _reportedFailures = {};

  RumWebEventMapper(DatadogRumConfiguration configuration, this._logger)
    : _viewEventMapper = configuration.viewEventMapper,
      _actionEventMapper = configuration.actionEventMapper,
      _resourceEventMapper = configuration.resourceEventMapper,
      _errorEventMapper = configuration.errorEventMapper,
      _longTaskEventMapper = configuration.longTaskEventMapper {
    if (configuration.vitalOperationStepEventMapper != null) {
      _logger.warn(
        'vitalOperationStepEventMapper is not supported on Web and is ignored.',
      );
    }
  }

  /// Whether any mapper supported on Web is set.
  bool get hasMappers =>
      _viewEventMapper != null ||
      _actionEventMapper != null ||
      _resourceEventMapper != null ||
      _errorEventMapper != null ||
      _longTaskEventMapper != null;

  /// Maps [event] in place. Returns false if the event should be discarded.
  ///
  /// Matches the signature of the Browser SDK's `beforeSend` option.
  bool beforeSend(JSObject event, JSAny? context) {
    final type = event.getProperty<JSString?>('type'.toJS)?.toDart;
    try {
      return switch (type) {
        'view' => _mapView(event),
        'action' => _mapAction(event),
        'resource' => _mapResource(event),
        'error' => _mapError(event),
        'long_task' => _mapLongTask(event),
        _ => true,
      };
    } catch (e) {
      if (_reportedFailures.add(type ?? '')) {
        _logger.error(
          'Mapping a RUM $type event threw an exception: $e. Events that '
          'fail mapping are sent unmapped.',
        );
      }
      return true;
    }
  }

  bool _mapView(JSObject event) {
    final mapper = _viewEventMapper;
    if (mapper == null) return true;

    final mapped = mapper(RumViewEvent.fromJson(event._toDart()));
    final view = mapped.view;
    event._writeCommon(mapped.context, view.name, view.url, view.referrer);
    return true;
  }

  bool _mapAction(JSObject event) {
    final mapper = _actionEventMapper;
    if (mapper == null) return true;

    final mapped = mapper(RumActionEvent.fromJson(event._toDart()));
    if (mapped == null) return false;

    final view = mapped.view;
    event._writeCommon(mapped.context, view.name, view.url, view.referrer);
    event
        ._child('action')
        ?._child('target')
        ?._setString('name', mapped.action.target?.name);
    return true;
  }

  bool _mapResource(JSObject event) {
    final mapper = _resourceEventMapper;
    if (mapper == null) return true;

    final mapped = mapper(RumResourceEvent.fromJson(event._toDart()));
    if (mapped == null) return false;

    final view = mapped.view;
    event._writeCommon(mapped.context, view?.name, view?.url, view?.referrer);
    event._child('resource')?._setString('url', mapped.resource.url);
    return true;
  }

  bool _mapError(JSObject event) {
    final mapper = _errorEventMapper;
    if (mapper == null) return true;

    final mapped = mapper(RumErrorEvent.fromJson(event._toDart()));
    if (mapped == null) return false;

    final view = mapped.view;
    event._writeCommon(mapped.context, view.name, view.url, view.referrer);
    if (event._child('error') case final error?) {
      final mappedError = mapped.error;
      error
        .._setString('message', mappedError.message)
        .._setString('stack', mappedError.stack)
        .._setString('fingerprint', mappedError.fingerprint);
      error._child('resource')?._setString('url', mappedError.resource?.url);
    }
    return true;
  }

  bool _mapLongTask(JSObject event) {
    final mapper = _longTaskEventMapper;
    if (mapper == null) return true;

    final mapped = mapper(RumLongTaskEvent.fromJson(event._toDart()));
    if (mapped == null) return false;

    final view = mapped.view;
    event._writeCommon(mapped.context, view.name, view.url, view.referrer);
    return true;
  }
}

extension on JSObject {
  Map<Object?, Object?> _toDart() => dartify() as Map<Object?, Object?>;

  JSObject? _child(String key) => getProperty<JSObject?>(key.toJS);

  void _setString(String key, String? value) {
    if (value != null) {
      setProperty(key.toJS, value.toJS);
    }
  }

  /// Writes the fields every event type can change. [context] is converted
  /// first, so a conversion failure leaves the event unchanged.
  void _writeCommon(
    Map<String, Object?> context,
    String? viewName,
    String? viewUrl,
    String? viewReferrer,
  ) {
    final jsContext = valueToJs(context, 'context');
    setProperty('context'.toJS, jsContext);
    _child('view')
      ?.._setString('name', viewName)
      .._setString('url', viewUrl)
      .._setString('referrer', viewReferrer);
  }
}
