// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'github_cmd_wrapper.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GithubRelease _$GithubReleaseFromJson(Map<String, dynamic> json) =>
    GithubRelease(
      isLatest: json['isLatest'] as bool,
      name: json['name'] as String,
      tagName: json['tagName'] as String,
    );

Map<String, dynamic> _$GithubReleaseToJson(GithubRelease instance) =>
    <String, dynamic>{
      'isLatest': instance.isLatest,
      'name': instance.name,
      'tagName': instance.tagName,
    };

GithubPrCommits _$GithubPrCommitsFromJson(Map<String, dynamic> json) =>
    GithubPrCommits(
      commits: (json['commits'] as List<dynamic>)
          .map((e) => GithubPrCommit.fromJson(e as Map<String, dynamic>))
          .toList(),
    );

GithubPrCommit _$GithubPrCommitFromJson(Map<String, dynamic> json) =>
    GithubPrCommit(oid: json['oid'] as String);
