// Datadog benchmark addition (not part of upstream Wonderous).
//
// Upstream Wonderous shows Google Maps platform views. Those need an API key,
// download tiles from the network and render natively, so their cost would
// vary between benchmark runs. This widget draws a static, map-like surface in
// Flutter instead: a graticule, the wonder's coordinates and the location pin.

import 'package:wonders/common_libs.dart';

class StaticMapPlaceholder extends StatelessWidget {
  const StaticMapPlaceholder({
    super.key,
    required this.lat,
    required this.lng,
    this.compact = false,
  });

  final double lat;
  final double lng;

  /// Smaller pin and label, for the editorial thumbnail.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final pinSize = compact ? 32.0 : 48.0;
    return ColoredBox(
      color: $styles.colors.greyStrong,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _GraticulePainter(
              lineColor: $styles.colors.accent2.withValues(alpha: 0.18),
              equatorColor: $styles.colors.accent1.withValues(alpha: 0.45),
              lat: lat,
              lng: lng,
            ),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  '${ImagePaths.common}/location-pin.png',
                  width: pinSize,
                  height: pinSize,
                  excludeFromSemantics: true,
                ),
                Gap($styles.insets.xxs),
                Text(
                  _formatCoordinates(lat, lng),
                  style: (compact ? $styles.text.caption : $styles.text.bodySmallBold).copyWith(
                    color: $styles.colors.offWhite,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _formatCoordinates(double lat, double lng) {
    String fmt(double v, String pos, String neg) => '${v.abs().toStringAsFixed(4)}° ${v >= 0 ? pos : neg}';
    return '${fmt(lat, 'N', 'S')}  ${fmt(lng, 'E', 'W')}';
  }
}

/// Draws latitude/longitude lines every 10°, centered on the wonder.
class _GraticulePainter extends CustomPainter {
  _GraticulePainter({
    required this.lineColor,
    required this.equatorColor,
    required this.lat,
    required this.lng,
  });

  final Color lineColor;
  final Color equatorColor;
  final double lat;
  final double lng;

  // Pixels per degree; enough to show a few lines around the pin.
  static const double _scale = 14;
  static const double _step = 10;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = lineColor
      ..strokeWidth = 1;
    final equator = Paint()
      ..color = equatorColor
      ..strokeWidth = 1.5;
    final center = size.center(Offset.zero);

    // Longitudes (vertical lines).
    final firstLng = ((lng - size.width / 2 / _scale) / _step).floor() * _step;
    for (var l = firstLng; l <= lng + size.width / 2 / _scale; l += _step) {
      final x = center.dx + (l - lng) * _scale;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), l == 0 ? equator : line);
    }

    // Latitudes (horizontal lines, north is up).
    final firstLat = ((lat - size.height / 2 / _scale) / _step).floor() * _step;
    for (var l = firstLat; l <= lat + size.height / 2 / _scale; l += _step) {
      final y = center.dy - (l - lat) * _scale;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), l == 0 ? equator : line);
    }
  }

  @override
  bool shouldRepaint(_GraticulePainter oldDelegate) =>
      oldDelegate.lat != lat || oldDelegate.lng != lng || oldDelegate.lineColor != lineColor;
}
