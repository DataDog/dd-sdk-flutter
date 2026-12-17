// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// The folder, relative to the repository root, where the tool keeps its
/// cache.
const toolDirectory = '.build/external-data';

final class BlobHashMismatch implements Exception {
  BlobHashMismatch(this.expected, this.actual);

  final String expected;
  final String actual;

  @override
  String toString() => 'Expected content with sha256 $expected, got $actual';
}

/// Files by sha256, shared by every dataset, so switching branches or
/// datasets never downloads the same content twice.
final class BlobCache {
  /// The sha256 of [file]'s contents, in lowercase hex.
  static Future<String> sha256OfFile(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  /// The sha256 of [bytes], in lowercase hex.
  static String sha256OfBytes(List<int> bytes) =>
      sha256.convert(bytes).toString();

  BlobCache(this.directory);

  /// `<root>/.build/external-data/blobs`
  BlobCache.inRepository(Directory root)
    : this(
        Directory(
          p.joinAll([root.path, ...p.posix.split(toolDirectory), 'blobs']),
        ),
      );

  final Directory directory;

  File _blob(String hash) => File(p.join(directory.path, hash));

  bool contains(String hash) => _blob(hash).existsSync();

  /// Throws a [BlobHashMismatch], storing nothing, if [bytes] don't hash to
  /// [hash].
  Future<void> put(String hash, List<int> bytes) async {
    final actual = sha256OfBytes(bytes);
    if (actual != hash) throw BlobHashMismatch(hash, actual);
    if (contains(hash)) return;
    directory.createSync(recursive: true);
    final temporary = File(p.join(directory.path, '$hash.$pid.tmp'));
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(_blob(hash).path);
  }

  Future<void> copyTo(String hash, File target) async {
    if (!contains(hash)) throw StateError('No cached blob $hash');
    target.parent.createSync(recursive: true);
    await _blob(hash).copy(target.path);
  }
}
