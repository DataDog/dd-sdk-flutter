// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/datadog_flags_internal.dart';
import 'package:datadog_flags/src/dependency_key_encryption.dart';
import 'package:datadog_flags/src/flag_key_obfuscation.dart';
import 'package:datadog_flags/src/flags_store.dart'
    show InMemoryDatadogFlagsStore;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

const _ciphertext =
    'tATBHdKpF-zxZ2Fr70UGwTMfPcXSdulh78uKYPpNzVBoSlNnB6qMCTtI1o8';
const _secondCiphertext = 'AAECAwQFBgcICQoLaJOzJhWOaMwvJ271K3AR6aqbLMGAF86t7JI';
const _descriptor = <String, Object?>{
  'scheme': 'flag-key-sha256-v1',
  'salt': '000102030405060708090a0b0c0d0e0f',
  'dependencyKeyEncryption': {
    'scheme': 'dependency-key-hkdf-sha256-aes-256-gcm-v1',
  },
};

void main() {
  test('decrypts the fixed dependency vector and rejects another root', () {
    final obfuscation = FlagKeyObfuscation.fromJson(_descriptor);
    expect(
      decryptDependencyFlagKey(
        encryptedFlagKey: _ciphertext,
        rootFlagKey: 'checkout-redesign',
        obfuscation: obfuscation,
      ),
      'new-payment-flow',
    );
    expect(
      () => decryptDependencyFlagKey(
        encryptedFlagKey: _ciphertext,
        rootFlagKey: 'another-root',
        obfuscation: obfuscation,
      ),
      throwsFormatException,
    );
    expect(
      () => decryptDependencyFlagKey(
        encryptedFlagKey:
            '${_ciphertext.substring(0, _ciphertext.length - 1)}A',
        rootFlagKey: 'checkout-redesign',
        obfuscation: obfuscation,
      ),
      throwsFormatException,
    );
  });

  test('rejects malformed base64 dependency ciphertext', () {
    final obfuscation = FlagKeyObfuscation.fromJson(_descriptor);
    expect(
      () => decryptDependencyFlagKey(
        encryptedFlagKey: 'not base64!',
        rootFlagKey: 'checkout-redesign',
        obfuscation: obfuscation,
      ),
      throwsFormatException,
    );
  });

  test('rejects a short dependency ciphertext envelope', () {
    final obfuscation = FlagKeyObfuscation.fromJson(_descriptor);
    expect(
      () => decryptDependencyFlagKey(
        encryptedFlagKey: 'AA',
        rootFlagKey: 'checkout-redesign',
        obfuscation: obfuscation,
      ),
      throwsFormatException,
    );
  });

  test('decrypts, hashes, and restores an obfuscated dependency graph', () async {
    final store = InMemoryDatadogFlagsStore();
    final response = jsonEncode({
      'data': {
        'attributes': {
          'obfuscated': true,
          'obfuscation': _descriptor,
          'flags': {
            '48b7d4159a8d76fdedfe394963458bd62c086678150cc050f78fafd2a401ceb2':
                {
                  ..._assignment('root-on'),
                  'dependencyEvaluations': [
                    {'flagKey': _ciphertext, 'isPresentInAssignment': true},
                  ],
                },
            '759237c770620cac2495dcc9dc7e4ac5a1093cda7c1eb976f065e9066d55618a':
                _assignment('parent-on'),
          },
        },
      },
    });
    final first = await _owner(
      store,
      MockClient((_) async => http.Response(response, 200)),
    );
    addTearDown(first.disable);
    final firstClient = first.sharedClient();
    await firstClient.initialize(
      const FlagsEvaluationContext(targetingKey: 'subject'),
    );
    expect(
      firstClient
          .getBooleanDetails(key: 'checkout-redesign', defaultValue: false)
          .variant,
      'root-on',
    );
    await first.disable();

    final restored = await _owner(
      store,
      MockClient((_) async => http.Response('{}', 503)),
    );
    addTearDown(restored.disable);
    final restoredClient = restored.sharedClient();
    await restoredClient.initialize(
      const FlagsEvaluationContext(targetingKey: 'subject'),
    );
    final restoredDetails = restoredClient.getBooleanDetails(
      key: 'checkout-redesign',
      defaultValue: false,
    );
    expect(restoredDetails.variant, 'root-on');
    expect(restoredDetails.reason, 'CACHED');
    final restoredParent = rehydrateEvaluationDetails(
      normalizeNativeEvaluationDetails(restoredDetails),
      restoredDetails.flagMetadata,
    ).parentEvaluations.single;
    expect(restoredParent.flagKey, 'new-payment-flow');
    expect(restoredParent.variant, 'parent-on');
  });

  test('restores an obfuscated failed root and ordered dependencies', () async {
    final store = InMemoryDatadogFlagsStore();
    final response = jsonEncode({
      'data': {
        'attributes': {
          'obfuscated': true,
          'obfuscation': _descriptor,
          'flags': {
            '759237c770620cac2495dcc9dc7e4ac5a1093cda7c1eb976f065e9066d55618a':
                _assignment('parent-on'),
            'fb8401fdaf436070b188a4045aa491de5cdf0f7ea861e4d566f0757e89a6dc4f':
                _assignment('risk-on'),
          },
          'flagEvaluationErrors': {
            '48b7d4159a8d76fdedfe394963458bd62c086678150cc050f78fafd2a401ceb2':
                {
                  'reason': 'ERROR',
                  'errorCode': 'GENERAL',
                  'errorMessage': 'safe root failure',
                  'dependencyEvaluations': [
                    {'flagKey': _ciphertext, 'isPresentInAssignment': true},
                    {
                      'flagKey': _secondCiphertext,
                      'isPresentInAssignment': true,
                    },
                  ],
                },
          },
        },
      },
    });
    final first = await _owner(
      store,
      MockClient((_) async => http.Response(response, 200)),
    );
    addTearDown(first.disable);
    final firstClient = first.sharedClient();
    await firstClient.initialize(
      const FlagsEvaluationContext(targetingKey: 'subject'),
    );
    expect(
      firstClient
          .getBooleanDetails(key: 'checkout-redesign', defaultValue: false)
          .error,
      FlagEvaluationError.general,
    );
    await first.disable();

    final restored = await _owner(
      store,
      MockClient((_) async => http.Response('{}', 503)),
    );
    addTearDown(restored.disable);
    final restoredClient = restored.sharedClient();
    await restoredClient.initialize(
      const FlagsEvaluationContext(targetingKey: 'subject'),
    );
    final restoredDetails = restoredClient.getBooleanDetails(
      key: 'checkout-redesign',
      defaultValue: false,
    );
    final extended = rehydrateEvaluationDetails(
      normalizeNativeEvaluationDetails(restoredDetails),
      restoredDetails.flagMetadata,
    );

    expect(restoredDetails.reason, 'ERROR');
    expect(restoredDetails.error, FlagEvaluationError.general);
    expect(restoredDetails.errorMessage, 'safe root failure');
    expect(
      extended.parentEvaluations
          .map((parent) => (parent.flagKey, parent.variant))
          .toList(),
      [('new-payment-flow', 'parent-on'), ('risk-score', 'risk-on')],
    );
  });

  test('an unauthenticated dependency key invalidates the root graph', () async {
    final tampered = '${_ciphertext.substring(0, _ciphertext.length - 1)}A';
    final response = jsonEncode({
      'data': {
        'attributes': {
          'obfuscated': true,
          'obfuscation': _descriptor,
          'flags': {
            '48b7d4159a8d76fdedfe394963458bd62c086678150cc050f78fafd2a401ceb2':
                {
                  ..._assignment('root-on'),
                  'dependencyEvaluations': [
                    {'flagKey': tampered, 'isPresentInAssignment': true},
                  ],
                },
          },
        },
      },
    });
    final owner = await _owner(
      InMemoryDatadogFlagsStore(),
      MockClient((_) async => http.Response(response, 200)),
    );
    addTearDown(owner.disable);
    final client = owner.sharedClient();
    await client.initialize(
      const FlagsEvaluationContext(targetingKey: 'subject'),
    );

    final details = client.getBooleanDetails(
      key: 'checkout-redesign',
      defaultValue: false,
    );
    expect(details.value, isFalse);
    expect(details.reason, 'ERROR');
    expect(details.error, FlagEvaluationError.general);
  });
}

Future<DatadogFlags> _owner(
  DatadogFlagsStore store,
  http.Client httpClient,
) async {
  final owner = DatadogFlags();
  await owner.enable(
    configuration: DatadogFlagsConfiguration(
      datadogConfig: const DatadogFlagsConfig(
        clientToken: 'token',
        env: 'test',
        site: DatadogFlagsSite.us1,
      ),
      httpClient: httpClient,
      store: store,
      trackEvaluations: false,
      trackExposures: false,
    ),
  );
  return owner;
}

Map<String, Object?> _assignment(String variationKey) => {
  'allocationKey': 'allocation',
  'variationKey': variationKey,
  'variationType': 'boolean',
  'variationValue': true,
  'reason': 'TARGETING_MATCH',
  'doLog': true,
};
