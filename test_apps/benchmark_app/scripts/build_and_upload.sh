#!/usr/bin/env bash
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2026-Present Datadog, Inc.
#
# Builds the benchmark app for Synthetics and, optionally, uploads it.
#
# Usage:
#   scripts/build_and_upload.sh android|ios [--upload]
#
# Reads credentials from benchmark_config.json (see benchmark_config.example.json).
#
# iOS needs signing: set EXPORT_OPTIONS_PLIST to an exportOptions.plist with a
# development or ad-hoc method, and have the certificate and provisioning
# profile for com.datadoghq.benchmarks.wonders installed.
#
# --upload needs the datadog-ci CLI and these environment variables:
#   DATADOG_API_KEY, DATADOG_APP_KEY  keys of the org running the Synthetics tests
#   S8S_ANDROID_APPLICATION_ID        Synthetics mobile application ID (Android)
#   S8S_IOS_APPLICATION_ID            Synthetics mobile application ID (iOS)
#
# The build is identified by BENCHMARK_BUILD_ID (default: short commit SHA),
# which is also the version name in Synthetics and the `build` metric tag.

set -euo pipefail

platform="${1:-}"
upload="${2:-}"
cd "$(dirname "$0")/.."

if [[ "$platform" != "android" && "$platform" != "ios" ]]; then
  echo "Usage: $0 android|ios [--upload]" >&2
  exit 1
fi

if [[ ! -f benchmark_config.json ]]; then
  echo "benchmark_config.json is missing. Copy benchmark_config.example.json and fill it in." >&2
  exit 1
fi

build_id="${BENCHMARK_BUILD_ID:-$(git rev-parse --short HEAD)}"
artifacts="artifacts"
mkdir -p "$artifacts"

# Always release mode: debug builds run Dart in JIT and measure nothing useful.
flutter_args=(
  --release
  --dart-define-from-file=benchmark_config.json
  --dart-define=BENCHMARK_BUILD_ID="$build_id"
  --build-name=1.0.0
)

if [[ "$platform" == "android" ]]; then
  # One universal APK: Synthetics can't install split APKs.
  flutter build apk "${flutter_args[@]}"
  app="$artifacts/benchmark-$build_id.apk"
  cp build/app/outputs/flutter-apk/app-release.apk "$app"
  application_id="${S8S_ANDROID_APPLICATION_ID:-}"
else
  : "${EXPORT_OPTIONS_PLIST:?Set EXPORT_OPTIONS_PLIST to an exportOptions.plist (development or ad-hoc)}"
  flutter build ipa "${flutter_args[@]}" --export-options-plist="$EXPORT_OPTIONS_PLIST"
  app="$artifacts/benchmark-$build_id.ipa"
  cp build/ios/ipa/*.ipa "$app"
  application_id="${S8S_IOS_APPLICATION_ID:-}"
fi
echo "Built $app"

if [[ "$upload" == "--upload" ]]; then
  : "${DATADOG_API_KEY:?}" "${DATADOG_APP_KEY:?}"
  if [[ -z "$application_id" ]]; then
    echo "Set S8S_ANDROID_APPLICATION_ID or S8S_IOS_APPLICATION_ID to upload." >&2
    exit 1
  fi
  datadog-ci synthetics upload-application \
    --mobileApp "$app" \
    --mobileApplicationId "$application_id" \
    --versionName "$build_id" \
    --latest
fi
