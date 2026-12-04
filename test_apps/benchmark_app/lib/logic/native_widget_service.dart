/// Facade for the iOS home screen widget.
///
/// Datadog benchmark: upstream Wonderous talks to an iOS widget extension
/// through the `home_widget` package. The benchmark app ships without the
/// extension (it needs its own App Group and provisioning profile to sign), so
/// this service is a no-op that keeps the upstream call sites unchanged.
class NativeWidgetService {
  final bool isSupported = false;

  Future<void> init() async {}

  Future<bool?> save<T>(String s, T value, {void Function(bool?)? onSaveComplete}) async => false;

  Future<bool?> markDirty() async => false;
}
