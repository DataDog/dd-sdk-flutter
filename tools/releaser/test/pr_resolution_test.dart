// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:logging/logging.dart';
import 'package:releaser/pr_resolution.dart';
import 'package:test/test.dart';

Future<ResolvedPr?> _neverCalled(String sha) =>
    throw StateError('searchBySha should not have been called: $sha');

void main() {
  group('resolvePr', () {
    test(
      'parses a squash-merge (#N) suffix without calling searchBySha',
      () async {
        final resolved = await resolvePr(
          'deadbeef',
          'add frustration signal tracking (#482)',
          _neverCalled,
        );

        expect(resolved?.number, 482);
        expect(resolved?.title, 'add frustration signal tracking');
      },
    );

    test('falls back to searchBySha when there is no suffix', () async {
      final resolved = await resolvePr(
        'deadbeef',
        'add frustration signal tracking',
        (sha) async {
          expect(sha, 'deadbeef');
          return const ResolvedPr(number: 17, title: 'From search');
        },
      );

      expect(resolved?.number, 17);
      expect(resolved?.title, 'From search');
    });

    test('returns null when searchBySha finds nothing', () async {
      final resolved = await resolvePr(
        'deadbeef',
        'add frustration signal tracking',
        (sha) async => null,
      );

      expect(resolved, isNull);
    });
  });

  group('selectPrForSha', () {
    // #1256 -> develop, #1257 -> #1256's branch, #1259 -> #1257's branch,
    // merged together through #1259, plus the release PR that later carried
    // them into main. A search for any stack commit returns all four.
    const stack = [
      PrSearchResult(number: 1257, title: 'Middle', baseRefName: 'stack-1'),
      PrSearchResult(number: 1259, title: 'Top', baseRefName: 'stack-2'),
      PrSearchResult(number: 1256, title: 'Bottom', baseRefName: 'develop'),
      PrSearchResult(number: 1323, title: 'Release', baseRefName: 'main'),
    ];
    const commitsByPr = {
      1256: {'aaa', 'bbb'},
      1257: {'ccc'},
      1259: {'ddd'},
      1323: {'aaa', 'bbb', 'ccc', 'ddd'},
    };
    Future<Set<String>> commitsOf(int number) async => commitsByPr[number]!;

    late List<String> warnings;
    late Logger logger;
    setUp(() {
      warnings = [];
      logger = Logger.detached('test')
        ..onRecord.listen((r) => warnings.add(r.message));
    });

    for (final (sha, expected) in [
      ('aaa', 1256),
      ('bbb', 1256),
      ('ccc', 1257),
      ('ddd', 1259),
    ]) {
      test('credits stack commit $sha to #$expected', () async {
        final resolved = await selectPrForSha(
          logger,
          sha,
          stack,
          commitsOf: commitsOf,
        );

        expect(resolved?.number, expected);
        expect(warnings, isEmpty);
      });
    }

    test(
      'returns a lone non-release candidate without fetching commits',
      () async {
        final resolved = await selectPrForSha(
          logger,
          'aaa',
          [stack[2], stack[3]],
          commitsOf: (number) => throw StateError(
            'commitsOf should not have been called: $number',
          ),
        );

        expect(resolved?.number, 1256);
        expect(warnings, isEmpty);
      },
    );

    test('returns null when only release PRs match', () async {
      final resolved = await selectPrForSha(logger, 'aaa', [
        stack[3],
      ], commitsOf: commitsOf);

      expect(resolved, isNull);
      expect(warnings, isEmpty);
    });

    test(
      'falls back to the first candidate with a warning when none lists the sha',
      () async {
        final resolved = await selectPrForSha(
          logger,
          'eee',
          stack,
          commitsOf: commitsOf,
        );

        expect(resolved?.number, 1257);
        expect(warnings, hasLength(1));
      },
    );

    test(
      'takes the first owner with a warning when several list the sha',
      () async {
        final resolved = await selectPrForSha(
          logger,
          'ccc',
          stack,
          commitsOf: (number) async => {'ccc'},
        );

        expect(resolved?.number, 1257);
        expect(warnings, hasLength(1));
      },
    );
  });

  group('stripSquashSuffix', () {
    test('strips a trailing (#N)', () {
      expect(
        stripSquashSuffix('add frustration signal tracking (#482)'),
        'add frustration signal tracking',
      );
    });

    test('is a no-op when there is no suffix', () {
      expect(
        stripSquashSuffix('add frustration signal tracking'),
        'add frustration signal tracking',
      );
    });
  });
}
