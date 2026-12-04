import 'package:wonders/common_libs.dart';
import 'package:wonders/logic/data/wonder_data.dart';
import 'package:wonders/ui/common/controls/app_header.dart';
import 'package:wonders/ui/common/static_map_placeholder.dart';

/// Datadog benchmark: upstream shows a Google Maps platform view here, which
/// needs an API key and network tiles. A static placeholder keeps the screen
/// deterministic between benchmark runs.
class FullscreenMapsViewer extends StatelessWidget {
  const FullscreenMapsViewer({super.key, required this.type});
  final WonderType type;

  WonderData get data => wondersLogic.getData(type);

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        SafeArea(
          top: false,
          child: StaticMapPlaceholder(lat: data.lat, lng: data.lng),
        ),
        AppHeader(isTransparent: true),
      ],
    );
  }
}
