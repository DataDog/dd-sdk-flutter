// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:json_annotation/json_annotation.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

part 'pr_resolution.g.dart';

/// The PR a contributing commit landed through -- see [resolvePr].
class ResolvedPr {
  final int number;
  final String title;

  const ResolvedPr({required this.number, required this.title});

  @override
  String toString() => '#$number $title';
}

/// A PR's full title and body -- richer LLM input than a commit message or
/// [ResolvedPr]'s bare title alone (see `llm/changelog.dart`). Fetched
/// separately from resolution itself: most commits resolve to a PR number
/// for free via the squash-merge suffix, but the LLM changelog pass needs
/// the body too, which only a `gh pr view` call provides (see
/// `GithubCommandWrapper.fetchPrDetails`).
class PrDetails {
  final int number;
  final String title;
  final String body;

  /// Package-relative paths this PR's contributing commit(s) touched under
  /// the package this changelog is being written for -- not a full diff,
  /// just names (see `git/git_history.dart`'s `filesChangedInCommit`). Empty
  /// when nothing is known (e.g. in tests that construct [PrDetails]
  /// directly rather than through `generateChangelogForPackage`).
  final List<String> touchedFiles;

  const PrDetails({
    required this.number,
    required this.title,
    required this.body,
    this.touchedFiles = const [],
  });
}

/// GitHub's squash-merge suffix, appended to the commit subject: `... (#N)`.
final _squashSuffixPattern = RegExp(r'^(?<title>.*)\(#(?<number>\d+)\)\s*$');

/// Strips a trailing squash-merge `(#N)` suffix from [description], for
/// display once the PR number's been pulled out and shown separately.
/// A no-op if there's no suffix to strip.
String stripSquashSuffix(String description) {
  final match = _squashSuffixPattern.firstMatch(description);
  return match == null ? description : match.namedGroup('title')!.trim();
}

/// Resolves the PR [subjectLine] (a commit's parsed description, or the raw
/// subject) landed through.
///
/// Tries the free, network-free path first: a squash-merge commit's subject
/// gets `(#N)` appended by GitHub, and it's a cheap check even though this
/// repo merges rather than squashes, so most commits fall through to
/// [searchBySha] (`gh pr list --search "{sha}"`) -- the fallback for a merge
/// commit, a rebase-and-merge, or the rare squash. It's injected here (see
/// `GithubCommandWrapper.searchMergedPrBySha`) so this stays testable
/// without shelling out to `gh`. Returns null if neither finds a PR -- a
/// direct push with no PR is rare, but real.
Future<ResolvedPr?> resolvePr(
  String sha,
  String subjectLine,
  Future<ResolvedPr?> Function(String sha) searchBySha,
) async {
  final match = _squashSuffixPattern.firstMatch(subjectLine);
  if (match != null) {
    return ResolvedPr(
      number: int.parse(match.namedGroup('number')!),
      title: match.namedGroup('title')!.trim(),
    );
  }

  return searchBySha(sha);
}

/// A merged PR that `gh pr list --search {sha}` returned for a commit.
@immutable
@JsonSerializable(createToJson: false)
final class PrSearchResult {
  final int number;
  final String title;
  final String baseRefName;

  const PrSearchResult({
    required this.number,
    required this.title,
    required this.baseRefName,
  });

  factory PrSearchResult.fromJson(Map<String, dynamic> json) =>
      _$PrSearchResultFromJson(json);

  ResolvedPr get resolved => ResolvedPr(number: number, title: title);
}

/// Picks the PR in [candidates] that commit [sha] landed through.
///
/// PRs in a stack merged from the top share one merge commit, so a search
/// for any of their commits returns every PR in the stack. The PR whose own
/// commits ([commitsOf]) include [sha] wins. Release PRs into `main` are
/// skipped, since they carry every feature commit in the release. When no
/// candidate lists [sha] (`gh` truncates long commit lists), this falls back
/// to the first candidate.
Future<ResolvedPr?> selectPrForSha(
  Logger logger,
  String sha,
  Iterable<PrSearchResult> candidates, {
  required Future<Set<String>> Function(int number) commitsOf,
}) async {
  final eligible = candidates.where((c) => c.baseRefName != 'main').toList();
  if (eligible.isEmpty) return null;
  if (eligible.length == 1) return eligible.single.resolved;

  final owners = <PrSearchResult>[];
  for (final candidate in eligible) {
    final commits = await commitsOf(candidate.number);
    if (commits.contains(sha)) owners.add(candidate);
  }
  if (owners.length == 1) return owners.single.resolved;

  final numbers = eligible.map((c) => '#${c.number}').join(', ');
  if (owners.isEmpty) {
    final fallback = eligible.first;
    logger.warning(
      '⚠️ None of $numbers lists commit $sha; crediting #${fallback.number}.',
    );
    return fallback.resolved;
  }

  final first = owners.first;
  logger.warning(
    '⚠️ Commit $sha is listed by more than one of $numbers; crediting '
    '#${first.number}.',
  );
  return first.resolved;
}
