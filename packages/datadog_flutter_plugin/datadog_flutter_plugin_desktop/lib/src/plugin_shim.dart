// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:datadog_flutter_plugin_platform_interface/datadog_internal.dart';
import 'package:ffi/ffi.dart';

import 'ffi_bindings.dart';

/// The shim's cache of the latest RUM context (`dd_flutter_rum_context`).
final class DdFlutterRumContext extends ffi.Opaque {}

typedef DiagnosticListenerNative =
    ffi.Void Function(ffi.Int32 level, ffi.Pointer<ffi.Char> text);

/// Copies of the cached RUM context values, filled in by
/// [PluginShim.rumContextRead]. Each field is `nullptr` if the value isn't set.
///
/// Mirrors `dd_flutter_rum_context_values` in `src/plugin_stub.cpp`, so keep
/// the two in sync.
final class DdFlutterRumContextValues extends ffi.Struct {
  external ffi.Pointer<ffi.Char> sessionId;
  external ffi.Pointer<ffi.Char> userId;
  external ffi.Pointer<ffi.Char> accountId;
}

/// Functions exported by the plugin's native shim library
/// (`src/plugin_stub.cpp`), which handles C SDK callbacks that run on SDK
/// threads.
class PluginShim {
  static const _libraryName = 'datadog_flutter_plugin_desktop_plugin';

  final ffi.DynamicLibrary _lib;

  PluginShim(this._lib);

  /// Opens the shim library bundled with the app. Throws an [ArgumentError] if
  /// it can't be loaded.
  factory PluginShim.open() => PluginShim(
    ffi.DynamicLibrary.open(
      Platform.isWindows ? '$_libraryName.dll' : 'lib$_libraryName.so',
    ),
  );

  late final _free = _lib
      .lookupFunction<
        ffi.Void Function(ffi.Pointer<ffi.Void>),
        void Function(ffi.Pointer<ffi.Void>)
      >('dd_flutter_free');

  late final _setDiagnosticListener = _lib
      .lookupFunction<
        ffi.Void Function(
          ffi.Pointer<ffi.NativeFunction<DiagnosticListenerNative>>,
        ),
        void Function(ffi.Pointer<ffi.NativeFunction<DiagnosticListenerNative>>)
      >('dd_flutter_set_diagnostic_listener');

  late final _rumContextCreate = _lib
      .lookupFunction<
        ffi.Pointer<DdFlutterRumContext> Function(),
        ffi.Pointer<DdFlutterRumContext> Function()
      >('dd_flutter_rum_context_create');

  late final _rumContextDestroy = _lib
      .lookupFunction<
        ffi.Void Function(ffi.Pointer<DdFlutterRumContext>),
        void Function(ffi.Pointer<DdFlutterRumContext>)
      >('dd_flutter_rum_context_destroy');

  late final _rumContextRead = _lib
      .lookupFunction<
        ffi.Void Function(
          ffi.Pointer<DdFlutterRumContext>,
          ffi.Pointer<DdFlutterRumContextValues>,
        ),
        void Function(
          ffi.Pointer<DdFlutterRumContext>,
          ffi.Pointer<DdFlutterRumContextValues>,
        )
      >('dd_flutter_rum_context_read');

  late final _rumContextValuesClear = _lib
      .lookupFunction<
        ffi.Void Function(ffi.Pointer<DdFlutterRumContextValues>),
        void Function(ffi.Pointer<DdFlutterRumContextValues>)
      >('dd_flutter_rum_context_values_clear');

  /// Frees the diagnostic text passed to the diagnostic listener.
  void free(ffi.Pointer<ffi.Void> ptr) => _free(ptr);

  /// Sets the function that receives copies of diagnostic messages, which it
  /// must release with [free].
  void setDiagnosticListener(
    ffi.Pointer<ffi.NativeFunction<DiagnosticListenerNative>> listener,
  ) => _setDiagnosticListener(listener);

  /// A `dd_diagnostic_handler_t` that forwards to the diagnostic listener.
  late final dd_diagnostic_handler_t diagnosticHandler = _lib.lookup(
    'dd_flutter_diagnostic_handler',
  );

  /// A `dd_rum_context_receiver_t` that stores each message in the cache
  /// passed as its userdata.
  late final dd_rum_context_receiver_t rumContextReceiver = _lib.lookup(
    'dd_flutter_rum_context_receiver',
  );

  /// Creates an empty RUM context cache.
  ffi.Pointer<DdFlutterRumContext> rumContextCreate() => _rumContextCreate();

  void rumContextDestroy(ffi.Pointer<DdFlutterRumContext> context) =>
      _rumContextDestroy(context);

  /// Fills [values] with copies of the cached values, which must be released
  /// with [rumContextValuesClear].
  void rumContextRead(
    ffi.Pointer<DdFlutterRumContext> context,
    ffi.Pointer<DdFlutterRumContextValues> values,
  ) => _rumContextRead(context, values);

  /// Frees the strings in [values] and sets each field to `nullptr`.
  void rumContextValuesClear(ffi.Pointer<DdFlutterRumContextValues> values) =>
      _rumContextValuesClear(values);
}

/// A RUM context cache and the `dd_rum_context_receiver_t` that writes to it.
typedef RumContextReceiver = ({
  ffi.Pointer<DdFlutterRumContext> cache,
  dd_rum_context_receiver_t function,
});

/// RUM context helpers built on the [PluginShim] primitives.
extension RumContextShim on PluginShim {
  /// Creates a RUM context cache and returns it with the receiver that writes
  /// to it. Returns `null` and logs a warning if the shim can't provide them.
  RumContextReceiver? createContextReceiver(InternalLogger internalLogger) {
    try {
      final function = rumContextReceiver;
      final cache = rumContextCreate();
      if (cache == ffi.nullptr) return null;
      return (cache: cache, function: function);
    } catch (e, st) {
      internalLogger.warn('Could not create the RUM context receiver.');
      internalLogger.sendToDatadog(
        'Error creating the RUM context receiver: $e',
        st,
        e.runtimeType.toString(),
      );
      return null;
    }
  }

  /// Reads the latest values from [context], or returns `null` if none are
  /// set.
  DatadogContext? readRumContext(ffi.Pointer<DdFlutterRumContext> context) =>
      using((arena) {
        final values = arena<DdFlutterRumContextValues>();
        rumContextRead(context, values);
        try {
          return values.ref.toDatadogContext();
        } finally {
          rumContextValuesClear(values);
        }
      });
}

extension on DdFlutterRumContextValues {
  DatadogContext? toDatadogContext() {
    String? read(ffi.Pointer<ffi.Char> value) =>
        value == ffi.nullptr ? null : value.cast<Utf8>().toDartString();

    final context = DatadogContext(
      sessionId: read(sessionId),
      userId: read(userId),
      accountId: read(accountId),
    );
    return context.sessionId == null &&
            context.userId == null &&
            context.accountId == null
        ? null
        : context;
  }
}
