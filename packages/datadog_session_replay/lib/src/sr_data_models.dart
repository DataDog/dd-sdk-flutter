// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2025-Present Datadog, Inc.

/// The Session Replay data models, generated from rum-events-format, and
/// what the SDK adds to them.
library;

import 'generated/sr_data_models.dart';

export 'generated/sr_data_models.dart';

const String srTransparentColorString = '#ffffff00';

T? _ifChanged<T>(T? current, T? old) => current == old ? null : current;

/// What the processor needs to send a wireframe as an incremental update.
extension WireframeMutations on SRWireframe {

  bool isDifferent(SRWireframe old) => this != old;

  /// The update that turns [old] into this wireframe, with only the
  /// properties that changed. Both must have the same id and kind.
  SRIncrementalUpdate mutationsFrom(SRWireframe old) => switch ((this, old)) {
    (final SRShapeWireframe n, final SRShapeWireframe o) when n.id == o.id =>
      SRShapeWireframeUpdate(
        id: n.id,
        x: _ifChanged(n.x, o.x),
        y: _ifChanged(n.y, o.y),
        width: _ifChanged(n.width, o.width),
        height: _ifChanged(n.height, o.height),
        clip: _ifChanged(n.clip, o.clip),
        shapeStyle: _ifChanged(n.shapeStyle, o.shapeStyle),
        border: _ifChanged(n.border, o.border),
      ),
    (final SRTextWireframe n, final SRTextWireframe o) when n.id == o.id =>
      SRTextWireframeUpdate(
        id: n.id,
        x: _ifChanged(n.x, o.x),
        y: _ifChanged(n.y, o.y),
        width: _ifChanged(n.width, o.width),
        height: _ifChanged(n.height, o.height),
        clip: _ifChanged(n.clip, o.clip),
        shapeStyle: _ifChanged(n.shapeStyle, o.shapeStyle),
        border: _ifChanged(n.border, o.border),
        text: _ifChanged(n.text, o.text),
        textStyle: _ifChanged(n.textStyle, o.textStyle),
        textPosition: _ifChanged(n.textPosition, o.textPosition),
      ),
    (final SRImageWireframe n, final SRImageWireframe o) when n.id == o.id =>
      SRImageWireframeUpdate(
        id: n.id,
        x: _ifChanged(n.x, o.x),
        y: _ifChanged(n.y, o.y),
        width: _ifChanged(n.width, o.width),
        height: _ifChanged(n.height, o.height),
        clip: _ifChanged(n.clip, o.clip),
        shapeStyle: _ifChanged(n.shapeStyle, o.shapeStyle),
        border: _ifChanged(n.border, o.border),
        base64: _ifChanged(n.base64, o.base64),
        resourceId: _ifChanged(n.resourceId, o.resourceId),
        mimeType: _ifChanged(n.mimeType, o.mimeType),
        isEmpty: _ifChanged(n.isEmpty, o.isEmpty),
      ),
    (final SRPlaceholderWireframe n, final SRPlaceholderWireframe o)
        when n.id == o.id =>
      SRPlaceholderWireframeUpdate(
        id: n.id,
        x: _ifChanged(n.x, o.x),
        y: _ifChanged(n.y, o.y),
        width: _ifChanged(n.width, o.width),
        height: _ifChanged(n.height, o.height),
        clip: _ifChanged(n.clip, o.clip),
        label: _ifChanged(n.label, o.label),
      ),
    (final SRWebviewWireframe n, final SRWebviewWireframe o)
        when n.id == o.id =>
      SRWebviewWireframeUpdate(
        id: n.id,
        x: _ifChanged(n.x, o.x),
        y: _ifChanged(n.y, o.y),
        width: _ifChanged(n.width, o.width),
        height: _ifChanged(n.height, o.height),
        clip: _ifChanged(n.clip, o.clip),
        shapeStyle: _ifChanged(n.shapeStyle, o.shapeStyle),
        border: _ifChanged(n.border, o.border),
        slotId: n.slotId,
        isVisible: _ifChanged(n.isVisible, o.isVisible),
      ),
    (final SREmbeddedContentWireframe n, final SREmbeddedContentWireframe o)
        when n.id == o.id =>
      SREmbeddedContentWireframeUpdate(
        id: n.id,
        x: _ifChanged(n.x, o.x),
        y: _ifChanged(n.y, o.y),
        width: _ifChanged(n.width, o.width),
        height: _ifChanged(n.height, o.height),
        clip: _ifChanged(n.clip, o.clip),
        shapeStyle: _ifChanged(n.shapeStyle, o.shapeStyle),
        border: _ifChanged(n.border, o.border),
        slotId: n.slotId,
        isVisible: _ifChanged(n.isVisible, o.isVisible),
      ),
    _ => throw ArgumentError(
      'Cannot build an update from ${old.runtimeType} ${old.id} to '
      '$runtimeType $id',
    ),
  };
}
