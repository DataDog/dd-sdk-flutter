// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

/// Bundled images (from Wonderous, MIT — see WONDEROUS_LICENSE).
///
/// Downsized to stay under Session Replay's default ~800x800 decoded pixel
/// budget, so they are uploaded rather than replaced by a "Large Image"
/// placeholder.
abstract final class Photos {
  static const petra = 'assets/photos/petra.jpg';
  static const machuPicchu = 'assets/photos/machu_picchu.jpg';
  static const colosseum = 'assets/photos/colosseum.jpg';
  static const tajMahal = 'assets/photos/taj_mahal.jpg';
  static const greatWall = 'assets/photos/great_wall_of_china.jpg';
  static const pyramids = 'assets/photos/pyramids.jpg';

  static const all = [petra, machuPicchu, colosseum, tajMahal, greatWall, pyramids];

  /// Same photo for the same [key] on every run (String.hashCode isn't
  /// guaranteed stable, so sum the code units).
  static String forKey(String key) => all[key.codeUnits.fold(0, (a, b) => a + b) % all.length];
}

/// Transparent PNG illustration.
abstract final class Cutouts {
  static const colosseum = 'assets/cutouts/colosseum.png';
}
