// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

@TestOn('vm')
library;

import 'package:datadog_common_test/datadog_common_test.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CiHttpProxyOverrides.findProxy', () {
    final overrides = CiHttpProxyOverrides('10.0.2.2:15002');
    final cases = {
      'http://localhost:2228/session': 'DIRECT',
      'http://127.0.0.1:2228/session': 'DIRECT',
      'http://10.0.2.2:8080/': 'DIRECT',
      'https://httpbingo.org/get': 'PROXY 10.0.2.2:15002',
      'https://placehold.co/75x75.png': 'PROXY 10.0.2.2:15002',
      'http://example.com/': 'PROXY 10.0.2.2:15002',
    };
    for (final MapEntry(key: url, value: expected) in cases.entries) {
      test('returns $expected for $url', () {
        expect(overrides.findProxy(Uri.parse(url)), expected);
      });
    }
  });
}
