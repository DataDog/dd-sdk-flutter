// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:releaser/llm/ai_gateway.dart';
import 'package:test/test.dart';

void main() {
  group('AnthropicMessageResponse.fromJson', () {
    test('parses a real-shaped Messages API response', () {
      final response = AnthropicMessageResponse.fromJson(
        jsonDecode('''
{
  "model": "claude-sonnet-4-6",
  "content": [{"type": "text", "text": "{\\"greeting\\": \\"hello\\"}"}],
  "usage": {"input_tokens": 100, "output_tokens": 50}
}
'''),
      );

      expect(response.model, 'claude-sonnet-4-6');
      expect(response.content.single.text, '{"greeting": "hello"}');
      expect(response.usage.inputTokens, 100);
      expect(response.usage.outputTokens, 50);
    });

    test('parses an adaptive-thinking response with a thinking block '
        'ahead of the text block', () {
      final response = AnthropicMessageResponse.fromJson(
        jsonDecode('''
{
  "model": "claude-sonnet-5",
  "content": [
    {"type": "thinking", "thinking": "reasoning about the answer..."},
    {"type": "text", "text": "{\\"greeting\\": \\"hello\\"}"}
  ],
  "usage": {"input_tokens": 100, "output_tokens": 50}
}
'''),
      );

      expect(response.content, hasLength(2));
      expect(response.content[0].type, 'thinking');
      expect(response.content[0].text, isNull);
      expect(response.content[1].type, 'text');
      expect(response.content[1].text, '{"greeting": "hello"}');
    });
  });

  group('AnthropicMessageResponse.text', () {
    AnthropicMessageResponse response(String content, {String? stopReason}) =>
        AnthropicMessageResponse.fromJson({
          'model': 'claude-sonnet-5',
          'content': jsonDecode(content),
          'usage': {'input_tokens': 100, 'output_tokens': 4096},
          'stop_reason': ?stopReason,
        });

    test('returns the text block that follows a thinking block', () {
      final parsed = response(
        '[{"type": "thinking", "thinking": "..."}, '
        '{"type": "text", "text": "{}"}]',
        stopReason: 'end_turn',
      );

      expect(parsed.stopReason, 'end_turn');
      expect(parsed.text, '{}');
    });

    test('throws when the response was cut off, even with text present', () {
      final parsed = response(
        '[{"type": "text", "text": "{\\"greeting\\": \\"hel"}]',
        stopReason: 'max_tokens',
      );

      expect(
        () => parsed.text,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('incomplete'), contains('stop_reason: max_tokens')),
          ),
        ),
      );
    });

    test('reports block types, stop reason and output tokens when a '
        'truncated response has no text block', () {
      final parsed = response(
        '[{"type": "thinking", "thinking": "..."}]',
        stopReason: 'end_turn',
      );

      expect(
        () => parsed.text,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('got: thinking'),
              contains('stop_reason: end_turn'),
              contains('output_tokens: 4096'),
            ),
          ),
        ),
      );
    });
  });

  group('AnthropicMessageRequest.toJson', () {
    test(
      'round-trips through jsonEncode, including nested request objects',
      () {
        final request = AnthropicMessageRequest(
          model: 'claude-sonnet-4-6',
          maxTokens: 4096,
          outputConfig: AnthropicOutputConfig(
            format: AnthropicFormat(
              type: 'json_schema',
              schema: {'type': 'object'},
            ),
          ),
          messages: [AnthropicMessage(role: 'user', content: 'hi — there')],
        );

        final decoded =
            jsonDecode(jsonEncode(request.toJson())) as Map<String, dynamic>;

        expect(decoded, {
          'model': 'claude-sonnet-4-6',
          'max_tokens': 4096,
          'thinking': {'type': 'disabled'},
          'output_config': {
            'format': {
              'type': 'json_schema',
              'schema': {'type': 'object'},
            },
          },
          'messages': [
            {'role': 'user', 'content': 'hi — there'},
          ],
        });
      },
    );
  });
}
