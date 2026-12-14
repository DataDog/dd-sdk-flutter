// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

/// Unsupported implementation APIs shared by Datadog Flags packages.
library;

export 'src/evaluation_details.dart';
export 'src/extended_evaluation_details.dart';
export 'src/flags_client.dart'
    show
        datadogInternalAllocationKeyMetadata,
        datadogInternalDoLogMetadata,
        datadogSerialIdMetadata,
        datadogVariationTypeMetadata;
