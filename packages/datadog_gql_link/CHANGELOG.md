# Changelog

## 2.3.0-preview.1

### Breaking Changes

- The minimum supported Dart SDK is now 3.10 and the minimum supported Flutter SDK is now 3.38.

### Features

- Adds support for disabling propagation of tracing baggage headers (session.id, user.id, account.id) alongside existing distributed tracing headers, useful for avoiding CSP/CORS issues on web.

### Fixes

- GraphQL errors now report a stable `error.type` even in obfuscated builds, so grouping, facets, and monitors based on `error.type` no longer change on every build.
- Resource errors reported via `addError` without an explicit `errorType` now use a resolved, meaningful error type for known GraphQL exceptions instead of a generic default, which may change grouping for those errors.

## 2.2.0

### Features

- The version constraint on `datadog_flutter_plugin` has been loosened to allow both v3 and v4.

### Fixes

- GraphQL error properties that are absent are now omitted from the reported attributes instead of being sent as `null`, preventing deserialization failures on Android.

## 2.1.0

* Add HTTP request and response header capture for RUM resources.
* Support payload capture for GraphQL Link.

## 2.0.2

* Fix generating mismatched TracingContexts preventing correlation between APM and RUM.

## 2.0.1

* Add GraphQL errors to resource events.
* Catch errors on tracing header creation. See [#979](https://github.com/DataDog/dd-sdk-flutter/issues/979)

## 2.0.0

* Support RUM context in trace headers.
* Support consistent sampling based on session ID.
* Support deterministic sampling decisions on distributed traces.

## 1.2.0

* Fix `GqlErrors` causing an `ArgumentError` on `stopResource`. See [#850](https://github.com/DataDog/dd-sdk-flutter/issues/850)
* Add configurable trace header injection.

* Add support for `TraceContextInjection` configuration.

## 1.1.1

* Fix an exception when attempting to `jsonEncode` unencodable variables.

## 1.1.0

* Support 128-bit trace ids in distributed tracing.

## 1.0.1

* Constrain compatible `datadog_flutter_plugin` to <2.5.0

## 1.0.0

* Initial release of datadog_gql_link
