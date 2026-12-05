// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import 'flag_key_obfuscation.dart';

final _aad = utf8.encode('datadog.feature-flags.dependency-key.v1\u0000');
final _encryptionInfo = utf8.encode(
  'datadog.feature-flags.dependency-key.v1\u0000enc',
);
const _nonceLength = 12;
const _tagLength = 16;

/// Authenticates and decrypts a dependency key bound to [rootFlagKey].
String decryptDependencyFlagKey({
  required String encryptedFlagKey,
  required String rootFlagKey,
  required FlagKeyObfuscation obfuscation,
}) {
  try {
    final padding = '=' * ((4 - encryptedFlagKey.length % 4) % 4);
    final envelope = base64Url.decode('$encryptedFlagKey$padding');
    if (envelope.length < _nonceLength + _tagLength) {
      throw const FormatException();
    }
    final nonce = envelope.sublist(0, _nonceLength);
    final ciphertext = envelope.sublist(_nonceLength);
    final key = _deriveEncryptionKey(rootFlagKey, obfuscation.salt);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(
          KeyParameter(Uint8List.fromList(key)),
          _tagLength * 8,
          Uint8List.fromList(nonce),
          Uint8List.fromList(_aad),
        ),
      );
    return utf8.decode(cipher.process(Uint8List.fromList(ciphertext)));
  } on FormatException {
    throw const FormatException('Invalid encrypted dependency flag key');
  } on InvalidCipherTextException {
    throw const FormatException('Invalid encrypted dependency flag key');
  }
}

List<int> _deriveEncryptionKey(String rootFlagKey, String saltHex) {
  final salt = [
    for (var index = 0; index < saltHex.length; index += 2)
      int.parse(saltHex.substring(index, index + 2), radix: 16),
  ];
  final pseudoRandomKey = Hmac(sha256, salt).convert(utf8.encode(rootFlagKey));
  return Hmac(
    sha256,
    pseudoRandomKey.bytes,
  ).convert([..._encryptionInfo, 1]).bytes;
}
