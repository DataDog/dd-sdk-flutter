// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'lockfile.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Lockfile _$LockfileFromJson(
  Map<String, dynamic> json,
) => $checkedCreate('Lockfile', json, ($checkedConvert) {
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
  final val = Lockfile(
    repo: $checkedConvert('repo', (v) => v as String),
    kind: $checkedConvert('kind', (v) => $enumDecode(_$DatasetKindEnumMap, v)),
    branch: $checkedConvert('branch', (v) => v as String?),
    commit: $checkedConvert('commit', (v) => v as String?),
    source: $checkedConvert('source', (v) => v as String?),
    prefix: $checkedConvert('prefix', (v) => v as String?),
    dest: $checkedConvert('dest', (v) => v as String),
    files: $checkedConvert('files', (v) => Map<String, String>.from(v as Map)),
  );
  return val;
});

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
