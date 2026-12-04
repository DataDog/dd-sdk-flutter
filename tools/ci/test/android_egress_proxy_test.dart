// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';
import 'dart:isolate';

import 'package:ci_helpers/android_helpers.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  group('androidEgressProxyDartDefine', () {
    final cases = <String, (Map<String, String>, String?)>{
      'maps a loopback proxy URL to the host alias': (
        {'HTTPS_PROXY': 'http://127.0.0.1:15002'},
        'DD_CI_HTTP_PROXY=10.0.2.2:15002',
      ),
      'maps a loopback proxy without a scheme to the host alias': (
        {'HTTPS_PROXY': 'localhost:3128'},
        'DD_CI_HTTP_PROXY=10.0.2.2:3128',
      ),
      'keeps a non-loopback proxy host': (
        {'HTTPS_PROXY': 'http://proxy.example:8080'},
        'DD_CI_HTTP_PROXY=proxy.example:8080',
      ),
      'is null without HTTPS_PROXY': ({}, null),
      'is null with an empty HTTPS_PROXY': ({'HTTPS_PROXY': ''}, null),
      'is null with a proxy without a port': (
        {'HTTPS_PROXY': 'http://proxy.example'},
        null,
      ),
    };
    for (final MapEntry(key: name, value: (environment, expected))
        in cases.entries) {
      test(name, () {
        expect(androidEgressProxyDartDefine(environment), expected);
      });
    }
  });

  test(
    'sets the CI egress proxy as the global proxy and reboots the emulator',
    () async {
      final root = await Directory.systemTemp.createTemp('android-proxy-');
      addTearDown(() => root.delete(recursive: true));
      final sdkPath = path.join(root.path, 'android sdk');

      final fakeExecutables = {
        'platform-tools/adb': r'''#!/bin/sh
case "$*" in
  devices)
    echo 'List of devices attached'
    if [ -f "$ANDROID_HOME/launched" ]; then
      printf 'emulator-5554\tdevice\n'
    fi
    ;;
  '-s emulator-5554 shell getprop sys.boot_completed') echo 1 ;;
  '-s emulator-5554 shell cat /proc/sys/kernel/random/boot_id')
    if [ -f "$ANDROID_HOME/rebooted" ]; then echo second; else echo first; fi
    ;;
  '-s emulator-5554 shell settings put global '*)
    [ -f "$ANDROID_HOME/rebooted" ] && exit 1
    echo "$7=$8" >> "$ANDROID_HOME/settings"
    ;;
  '-s emulator-5554 reboot') touch "$ANDROID_HOME/rebooted" ;;
  '-s emulator-5554 wait-for-device') ;;
  '-s emulator-5554 shell settings get global global_http_proxy_host')
    [ -f "$ANDROID_HOME/rebooted" ] || exit 1
    sed -n 's/^global_http_proxy_host=//p' "$ANDROID_HOME/settings"
    ;;
  *) exit 1 ;;
esac
''',
        'emulator/emulator': r'''#!/bin/sh
[ "$1" = '-accel-check' ] && exit 0
touch "$ANDROID_HOME/launched"
''',
      };
      for (final entry in fakeExecutables.entries) {
        final executable = File(path.join(sdkPath, entry.key));
        await executable.create(recursive: true);
        await executable.writeAsString(entry.value);
        final chmod = await Process.run('chmod', ['+x', executable.path]);
        expect(chmod.exitCode, 0, reason: chmod.stderr.toString());
      }

      final script = File(path.join(root.path, 'recover.dart'));
      await script.writeAsString('''
import 'package:ci_helpers/integration_test_platform.dart';

Future<void> main() => TestPlatform.android.recoverDevice!();
''');
      final packageConfig = (await Isolate.packageConfig)!;
      final result = await Process.run(
        Platform.resolvedExecutable,
        ['--packages=${packageConfig.toFilePath()}', script.path],
        workingDirectory: root.path,
        environment: {
          'ANDROID_HOME': sdkPath,
          'ANDROID_EMULATOR_SDK': '33',
          'CI_PROJECT_DIR': path.join(root.path, 'CI project'),
          'HTTPS_PROXY': 'http://127.0.0.1:15002',
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(await File(path.join(sdkPath, 'settings')).readAsLines(), [
        'global_http_proxy_host=10.0.2.2',
        'global_http_proxy_port=15002',
        'global_http_proxy_exclusion_list=localhost,127.0.0.1,10.0.2.2',
      ]);
      expect(await File(path.join(sdkPath, 'rebooted')).exists(), isTrue);
      expect(
        result.stdout,
        contains('emulator-5554 global_http_proxy_host after reboot: 10.0.2.2'),
      );
    },
    skip: Platform.isWindows,
  );
}
