# Changelog

## 1.0.0-preview.2

### Features

- `DatadogRum.addViewLoadingTime()` now works on Flutter Web, recording the loading time for the current view and supporting the `override` parameter to replace a previously recorded value.
- RUM event mappers (`viewEventMapper`, `actionEventMapper`, `resourceEventMapper`, `errorEventMapper`, `longTaskEventMapper`) configured on `DatadogRumConfiguration` are now applied on Web, letting apps redact or drop RUM events before they are sent from the browser.
- Added support for disabling propagation of `session.id`, `user.id`, and `account.id` tracing baggage headers on Web, useful for avoiding CSP/CORS issues caused by unexpected headers.

### Fixes

- Fixed an issue on Flutter Web where RUM actions, errors, and resource errors reported right after starting a new view could be incorrectly attributed to the previous view due to using a mismatched clock for event timing.
- Fixed parsing of RUM events captured from the Browser SDK, which previously could throw due to missing fields for view crash count, connectivity interfaces, resource method, view service/version, and device type.

## 1.0.0-preview.1

### Features

- Initial release of `datadog_flutter_plugin_web`, split out of `datadog_flutter_plugin` as a federated plugin package.
- Integrates with v7 of the Datadog Browser SDK to provide RUM support on web.
- Requires Dart 3.10 and Flutter 3.38 or later.
