// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'lockfile.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Lockfile _$LockfileFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    allowedKeys: const [
      'repo',
      'kind',
      'branch',
      'commit',
      'source',
      'prefix',
      'dest',
      'files',
    ],
    requiredKeys: const ['repo', 'kind', 'dest', 'files'],
  );
  return Lockfile(
    repo: json['repo'] as String,
    kind: $enumDecode(_$DatasetKindEnumMap, json['kind']),
    branch: json['branch'] as String?,
    commit: json['commit'] as String?,
    source: json['source'] as String?,
    prefix: json['prefix'] as String?,
    dest: json['dest'] as String,
    files: Map<String, String>.from(json['files'] as Map),
  );
}

Map<String, dynamic> _$LockfileToJson(Lockfile instance) => <String, dynamic>{
  'repo': instance.repo,
  'kind': _$DatasetKindEnumMap[instance.kind]!,
  'branch': ?instance.branch,
  'commit': ?instance.commit,
  'source': ?instance.source,
  'prefix': ?instance.prefix,
  'dest': instance.dest,
  'files': instance.files,
};

const _$DatasetKindEnumMap = {
  DatasetKind.consumer: 'consumer',
  DatasetKind.producer: 'producer',
};
