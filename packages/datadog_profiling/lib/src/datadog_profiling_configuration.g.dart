// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'datadog_profiling_configuration.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

Map<String, dynamic> _$DatadogProfilingConfigurationToJson(
  DatadogProfilingConfiguration instance,
) => <String, dynamic>{
  'applicationLaunchSampleRate': ?_clampSampleRate(
    instance.applicationLaunchSampleRate,
  ),
  'continuousSampleRate': ?_clampSampleRate(instance.continuousSampleRate),
  'customEndpoint': ?instance.customEndpoint,
  'enableAnrTrigger': ?instance.enableAnrTrigger,
};
