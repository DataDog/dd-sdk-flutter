// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

library;

import 'dart:io' show Platform;

import 'src/is_web.dart';

export 'src/ci_http_proxy.dart';
export 'src/data_helpers.dart';
export 'src/decoder_helpers.dart';
export 'src/decoders/log_decoder.dart';
export 'src/decoders/rum_decoder.dart';
export 'src/decoders/span_decoder.dart';
export 'src/mock_http_sever.dart';
export 'src/request_log.dart';
export 'src/testing_configuration.dart';

bool isDdSdkCppPlatform() {
  if (!testIsWeb()) {
    return Platform.isWindows || Platform.isLinux;
  }
  return false;
}
