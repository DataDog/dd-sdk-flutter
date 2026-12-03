// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:ffi' as ffi;

import 'package:datadog_flutter_plugin_desktop/src/desktop_platform.dart';
import 'package:datadog_flutter_plugin_desktop/src/ffi_bindings.dart';
import 'package:datadog_flutter_plugin_desktop/src/plugin_shim.dart';
import 'package:datadog_flutter_plugin_platform_interface/datadog_flutter_plugin_platform_interface.dart';
import 'package:datadog_flutter_plugin_platform_interface/datadog_internal.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockSdkFfi extends Mock implements DdSdkFfi {}

class MockPluginShim extends Mock implements PluginShim {}

void main() {
  final core = ffi.Pointer<dd_core_t>.fromAddress(0x1000);
  final rum = ffi.Pointer<dd_rum_t>.fromAddress(0x2000);
  final rumConfig = ffi.Pointer<dd_rum_config_t>.fromAddress(0x3000);
  final cache = ffi.Pointer<DdFlutterRumContext>.fromAddress(0x4000);
  final dd_rum_context_receiver_t receiver = ffi.Pointer.fromAddress(0x5000);

  late MockSdkFfi sdk;
  late MockPluginShim shim;
  late DatadogDesktopPlatform platform;
  late DdLogsPlatform originalLogsPlatform;
  late DdRumPlatform originalRumPlatform;

  DatadogConfiguration config({bool rum = true}) => DatadogConfiguration(
    clientToken: 'token',
    env: 'env',
    site: DatadogSite.us1,
    service: 'service',
    rumConfiguration: rum
        ? DatadogRumConfiguration(applicationId: 'app-id')
        : null,
  );

  Future<PlatformInitializationResult> initialize([
    DatadogConfiguration? configuration,
  ]) => platform.initialize(
    configuration ?? config(),
    TrackingConsent.granted,
    internalLogger: InternalLogger(),
  );

  /// Makes the shim report [sessionId], [userId] and [accountId], with `null`
  /// meaning the value isn't set.
  void stubRead({String? sessionId, String? userId, String? accountId}) {
    ffi.Pointer<ffi.Char> copy(String? value) =>
        value?.toNativeUtf8(allocator: malloc).cast() ?? ffi.nullptr;

    when(() => shim.rumContextRead(any(), any())).thenAnswer((invocation) {
      (invocation.positionalArguments[1]
              as ffi.Pointer<DdFlutterRumContextValues>)
          .ref
        ..sessionId = copy(sessionId)
        ..userId = copy(userId)
        ..accountId = copy(accountId);
    });
  }

  setUpAll(() {
    registerFallbackValue(ffi.nullptr.cast<dd_core_config_t>());
    registerFallbackValue(ffi.nullptr.cast<dd_core_t>());
    registerFallbackValue(ffi.nullptr.cast<dd_rum_config_t>());
    registerFallbackValue(ffi.nullptr.cast<ffi.Char>());
    registerFallbackValue(ffi.nullptr.cast<DdFlutterRumContext>());
    registerFallbackValue(ffi.nullptr.cast<DdFlutterRumContextValues>());
    registerFallbackValue(receiver);
  });

  setUp(() {
    originalLogsPlatform = DdLogsPlatform.instance;
    originalRumPlatform = DdRumPlatform.instance;
    sdk = MockSdkFfi();
    shim = MockPluginShim();
    platform = DatadogDesktopPlatform(sdk, openShim: () => shim);

    when(
      () => sdk.dd_core_config_create(any(), any(), any()),
    ).thenReturn(ffi.Pointer<dd_core_config_t>.fromAddress(0x6000));
    when(() => sdk.dd_rum_config_create(any())).thenReturn(rumConfig);
    when(() => sdk.dd_core_create(any(), any())).thenReturn(core);
    when(() => sdk.dd_rum_init(any(), any())).thenReturn(rum);
    when(() => sdk.dd_core_start(any())).thenReturn(true);

    when(() => shim.rumContextCreate()).thenReturn(cache);
    when(() => shim.rumContextReceiver).thenReturn(receiver);
    when(() => shim.rumContextValuesClear(any())).thenAnswer((invocation) {
      final values =
          (invocation.positionalArguments[0]
                  as ffi.Pointer<DdFlutterRumContextValues>)
              .ref;
      for (final value in [values.sessionId, values.userId, values.accountId]) {
        if (value != ffi.nullptr) malloc.free(value);
      }
    });
    stubRead();
  });

  tearDown(() async {
    await platform.flushAndDeinitialize();
    DdLogsPlatform.instance = originalLogsPlatform;
    DdRumPlatform.instance = originalRumPlatform;
  });

  group('context receiver registration', () {
    test('registers the shim receiver with the cache as userdata', () async {
      await initialize();

      verifyInOrder([
        () => sdk.dd_rum_config_set_context_receiver(rumConfig, receiver),
        () => sdk.dd_rum_config_set_context_receiver_userdata(
          rumConfig,
          cache.cast(),
        ),
        () => sdk.dd_rum_init(core, rumConfig),
      ]);
    });

    test('creates no cache without a RUM configuration', () async {
      await initialize(config(rum: false));

      verifyNever(() => shim.rumContextCreate());
      expect(platform.getContext(), isNull);
    });

    test('initializes RUM when the shim cannot be loaded', () async {
      platform = DatadogDesktopPlatform(
        sdk,
        openShim: () => throw ArgumentError('missing'),
      );

      final result = await initialize();

      expect(result.rum, isTrue);
      verifyNever(() => sdk.dd_rum_config_set_context_receiver(any(), any()));
      expect(platform.getContext(), isNull);
    });
  });

  group('cache lifetime', () {
    test('destroys the cache after stopping the core', () async {
      await initialize();

      await platform.flushAndDeinitialize();

      verifyInOrder([
        () => sdk.dd_core_stop(core),
        () => shim.rumContextDestroy(cache),
      ]);
      expect(platform.getContext(), isNull);
    });

    test('destroys the cache when RUM fails to initialize', () async {
      when(() => sdk.dd_rum_init(any(), any())).thenReturn(ffi.nullptr);

      await initialize();

      verify(() => shim.rumContextDestroy(cache)).called(1);
      expect(platform.getContext(), isNull);
    });

    test('destroys the cache when the core fails to start', () async {
      when(() => sdk.dd_core_start(any())).thenReturn(false);

      await initialize();

      verifyInOrder([
        () => sdk.dd_core_destroy(core),
        () => shim.rumContextDestroy(cache),
      ]);
      expect(platform.getContext(), isNull);
    });
  });

  group('getContext', () {
    const sessionId = '0f6e1c2a-5b9d-4c3e-8a7f-1d2e3f4a5b6c';
    final cases = <String, (String?, String?, String?)>{
      'all values': (sessionId, 'user', 'account'),
      'only a session': (sessionId, null, null),
      'only a user': (null, 'user', null),
      'only an account': (null, null, 'account'),
    };
    for (final MapEntry(key: name, value: (session, user, account))
        in cases.entries) {
      test('maps $name from the cache', () async {
        stubRead(sessionId: session, userId: user, accountId: account);
        await initialize();

        final context = platform.getContext();

        expect(context, isNotNull);
        expect(context!.sessionId, session);
        expect(context.userId, user);
        expect(context.accountId, account);
      });
    }

    test('returns null when nothing is set', () async {
      await initialize();

      expect(platform.getContext(), isNull);
    });

    test('reads the cache the receiver writes to', () async {
      await initialize();

      platform.getContext();

      verify(() => shim.rumContextRead(cache, any())).called(1);
    });

    test('clears the values it reads', () async {
      stubRead(sessionId: sessionId, userId: 'user', accountId: 'account');
      await initialize();

      platform.getContext();

      final values = verify(
        () => shim.rumContextRead(cache, captureAny()),
      ).captured.single;
      verify(() => shim.rumContextValuesClear(values)).called(1);
    });

    test('returns null when reading the cache throws', () async {
      when(
        () => shim.rumContextRead(any(), any()),
      ).thenThrow(StateError('read failed'));
      await initialize();

      expect(platform.getContext(), isNull);
    });
  });
}
