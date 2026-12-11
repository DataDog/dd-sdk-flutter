// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:datadog_session_replay/src/sr_data_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const clip = SRContentClip(top: 1, bottom: 2, left: 3, right: 4);
  const style = SRShapeStyle(backgroundColor: '#ff0000ff', cornerRadius: 2);

  // Kind -> (the old wireframe, the new one, the update between them).
  final updates = <String, (SRWireframe, SRWireframe, Map<String, Object?>)>{
    'shape': (
      const SRShapeWireframe(id: 1, x: 0, y: 0, width: 10, height: 10),
      const SRShapeWireframe(
        id: 1,
        x: 5,
        y: 0,
        width: 10,
        height: 10,
        shapeStyle: style,
      ),
      {'id': 1, 'x': 5, 'shapeStyle': style.toJson(), 'type': 'shape'},
    ),
    'text': (
      const SRTextWireframe(
        id: 2,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        text: 'a',
        textStyle: SRTextStyle(family: 'a', size: 12, color: '#000000ff'),
      ),
      const SRTextWireframe(
        id: 2,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        text: 'b',
        textStyle: SRTextStyle(family: 'a', size: 12, color: '#000000ff'),
      ),
      {'id': 2, 'type': 'text', 'text': 'b'},
    ),
    'image': (
      const SRImageWireframe(id: 3, x: 0, y: 0, width: 10, height: 10),
      const SRImageWireframe(
        id: 3,
        x: 0,
        y: 0,
        width: 20,
        height: 10,
        resourceId: 'r',
      ),
      {'id': 3, 'width': 20, 'type': 'image', 'resourceId': 'r'},
    ),
    'placeholder': (
      const SRPlaceholderWireframe(id: 4, x: 0, y: 0, width: 10, height: 10),
      const SRPlaceholderWireframe(
        id: 4,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        clip: clip,
        label: 'a',
      ),
      {'id': 4, 'clip': clip.toJson(), 'type': 'placeholder', 'label': 'a'},
    ),
    'webview': (
      const SRWebviewWireframe(
        id: 5,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        slotId: 's',
        isVisible: true,
      ),
      const SRWebviewWireframe(
        id: 5,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        slotId: 's',
        isVisible: false,
      ),
      // slotId is required in every webview update.
      {'id': 5, 'type': 'webview', 'slotId': 's', 'isVisible': false},
    ),
    'embedded content': (
      const SREmbeddedContentWireframe(
        id: 6,
        x: 0,
        y: 0,
        width: 10,
        height: 10,
        slotId: 's',
      ),
      const SREmbeddedContentWireframe(
        id: 6,
        x: 0,
        y: 7,
        width: 10,
        height: 10,
        slotId: 's',
      ),
      {'id': 6, 'y': 7, 'type': 'embedded_content', 'slotId': 's'},
    ),
  };

  for (final MapEntry(key: kind, value: (old, current, update))
      in updates.entries) {
    group('a $kind wireframe', () {
      test('is different from its previous version', () {
        expect(current.isDifferent(old), isTrue);
      });

      test('updates only what changed', () {
        expect(current.mutationsFrom(old).toJson(), update);
      });
    });
  }

  test('a wireframe is not different from an equal one', () {
    const wireframe = SRShapeWireframe(
      id: 1,
      x: 0,
      y: 0,
      width: 10,
      height: 10,
      clip: clip,
    );
    expect(
      wireframe.isDifferent(
        const SRShapeWireframe(
          id: 1,
          x: 0,
          y: 0,
          width: 10,
          height: 10,
          clip: clip,
        ),
      ),
      isFalse,
    );
  });

  test('there is no update between two kinds of wireframes', () {
    const shape = SRShapeWireframe(id: 1, x: 0, y: 0, width: 1, height: 1);
    const image = SRImageWireframe(id: 1, x: 0, y: 0, width: 1, height: 1);
    expect(() => image.mutationsFrom(shape), throwsArgumentError);
  });
}
