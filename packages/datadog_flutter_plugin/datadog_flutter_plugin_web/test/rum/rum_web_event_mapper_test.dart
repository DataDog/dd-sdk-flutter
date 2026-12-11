// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:datadog_flutter_plugin_platform_interface/datadog_flutter_plugin_platform_interface.dart';
import 'package:datadog_flutter_plugin_platform_interface/datadog_internal.dart';
import 'package:datadog_flutter_plugin_web/src/rum/rum_web_event_mapper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

@JS('JSON.parse')
external JSObject _jsonParse(String json);

@JS('JSON.stringify')
external String _jsonStringify(JSObject value);

class _MockInternalLogger extends Mock implements InternalLogger {}

void main() {
  // Events captured from Browser SDK 7.19 `beforeSend`, with long URLs and
  // stack traces shortened.
  const common =
      '"_dd":{"format_version":2,"drift":0,"sdk_name":"rum-slim"},'
      '"application":{"id":"00000000-0000-0000-0000-000000000000"},'
      '"date":1795938171205,"source":"flutter",'
      '"session":{"id":"789abe33-69b0-43b7-95ee-c537f530d4fe","type":"user"},'
      '"connectivity":{"status":"connected","effective_type":"4g"},'
      '"tab":{"id":"92fed063-5c0b-4f34-9010-0df1bc10b44c"},'
      '"usr":{"anonymous_id":"5af378ef-e22e-4ed3-bc62-edd0872fce55"},'
      '"display":{"viewport":{"width":2400,"height":1800}},'
      '"service":"capture-service","version":"1.2.3",'
      '"ddtags":"sdk_version:7.19.0,env:capture"';
  const viewSummary =
      '"view":{"url":"http://localhost:8080/","referrer":"",'
      '"id":"cd3db767-863d-4590-9c1b-0f0bc7319b30","name":"FirstView"}';
  const browserEvents = {
    'view':
        '{"type":"view",'
        '"_dd":{"format_version":2,"drift":0,"sdk_name":"rum-slim",'
        '"page_states":[{"state":"active","start":0}],"document_version":2},'
        '"application":{"id":"00000000-0000-0000-0000-000000000000"},'
        '"date":1795938168545,"source":"flutter",'
        '"view":{"url":"http://localhost:8080/",'
        '"referrer":"http://localhost:8080/?token=secret",'
        '"id":"cd3db767-863d-4590-9c1b-0f0bc7319b30","name":"FirstView",'
        '"action":{"count":1},"frustration":{"count":0},'
        '"cumulative_layout_shift":0,"first_byte":4100000,'
        '"error":{"count":2},"is_active":false,"loading_time":846900000,'
        '"loading_type":"initial_load","long_task":{"count":2},'
        '"performance":{"cls":{"score":0}},"resource":{"count":2},'
        '"time_spent":3501000000},'
        '"session":{"id":"789abe33-69b0-43b7-95ee-c537f530d4fe",'
        '"type":"user","sampled_for_replay":false},'
        '"connectivity":{"status":"connected","effective_type":"4g"},'
        '"context":{"global":"value"},'
        '"usr":{"anonymous_id":"5af378ef-e22e-4ed3-bc62-edd0872fce55"},'
        '"service":"capture-service","version":"1.2.3",'
        '"privacy":{"replay_level":"mask-user-input"},'
        '"device":{"locale":"en-US","locales":["en-US","en"],'
        '"time_zone":"Europe/Berlin"},'
        '"ddtags":"sdk_version:7.19.0,env:capture"}',
    'view without service and version':
        '{"type":"view",'
        '"_dd":{"format_version":2,"document_version":1},'
        '"application":{"id":"00000000-0000-0000-0000-000000000000"},'
        '"date":1795938168545,'
        '"view":{"url":"http://localhost:8080/","referrer":"",'
        '"id":"cd3db767-863d-4590-9c1b-0f0bc7319b30","name":"FirstView",'
        '"action":{"count":0},"error":{"count":0},"resource":{"count":0},'
        '"time_spent":1000000},'
        '"session":{"id":"789abe33-69b0-43b7-95ee-c537f530d4fe",'
        '"type":"user"},'
        '"context":{}}',
    'action':
        '{"type":"action",$common,'
        '"view":{"in_foreground":false,"url":"http://localhost:8080/",'
        '"referrer":"","id":"cd3db767-863d-4590-9c1b-0f0bc7319b30",'
        '"name":"FirstView"},'
        '"context":{"b":"c"},'
        '"action":{"id":"eb7bcc07-5da1-4837-ad7a-73d287025456","type":"tap",'
        '"target":{"name":"Tap me"}}}',
    'resource':
        '{"type":"resource",$common,$viewSummary,"context":{},'
        '"resource":{"id":"035b6814-59fc-4677-82ca-c19d732d7c19",'
        '"type":"image","url":"https://fake_url/resource/1",'
        '"duration":22900000,"method":"GET","status_code":200,"size":123}}',
    'resource without method':
        '{"type":"resource",$common,$viewSummary,"context":{},'
        '"resource":{"id":"035b6814-59fc-4677-82ca-c19d732d7c19",'
        '"type":"js","url":"http://localhost:8080/main.dart.js",'
        '"duration":22900000}}',
    'error':
        '{"type":"error",$common,'
        '"view":{"in_foreground":false,"url":"http://localhost:8080/",'
        '"referrer":"","id":"cd3db767-863d-4590-9c1b-0f0bc7319b30",'
        '"name":"FirstView"},'
        '"context":{},'
        '"error":{"id":"1a219681-6189-4e8c-be3c-294c79195502",'
        '"message":"Manual error","type":"MyError",'
        '"stack":"  at main (file://main.dart:96:18)","handling_stack":null,'
        '"component_stack":null,"fingerprint":"fp","source":"source",'
        '"handling":null,"source_type":"browser","wasm_modules":null,'
        '"resource":null}}',
    'network error':
        '{"type":"error",$common,$viewSummary,"context":{},'
        '"error":{"id":"bcff15bf-6164-4eab-9f4a-50a0eb55f631",'
        '"message":"boom","type":"NetworkError","stack":null,'
        '"fingerprint":null,"source":"network","source_type":"browser",'
        '"resource":{"method":"POST","status_code":0,'
        '"url":"https://fake_url/resource/2"}}}',
    'long_task':
        '{"type":"long_task",$common,$viewSummary,"context":{},'
        '"long_task":{"id":"5e6a044e-9be7-45ab-b184-b744edf0fc62",'
        '"entry_type":"long-animation-frame","duration":133100000,'
        '"blocking_duration":83100000,"start_time":2658300000,'
        '"scripts":[{"duration":133200000,'
        '"source_url":"http://localhost:8080/main.dart.js",'
        '"invoker":"TimerHandler:setTimeout",'
        '"invoker_type":"user-callback"}]}}',
  };
  const vitalEvent =
      '{"type":"vital",$common,$viewSummary,"context":{},'
      '"vital":{"id":"04985a18-5695-41c4-b240-8c5c239035dd",'
      '"type":"operation_step","name":"op","step_type":"start",'
      '"operation_key":"key"}}';

  late _MockInternalLogger logger;

  setUp(() {
    logger = _MockInternalLogger();
  });

  RumWebEventMapper createMapper({
    RumViewEventMapper? viewEventMapper,
    RumActionEventMapper? actionEventMapper,
    RumResourceEventMapper? resourceEventMapper,
    RumErrorEventMapper? errorEventMapper,
    RumLongTaskEventMapper? longTaskEventMapper,
    RumVitalOperationEventMapper? vitalOperationStepEventMapper,
  }) {
    return RumWebEventMapper(
      DatadogRumConfiguration(
        applicationId: 'application-id',
        viewEventMapper: viewEventMapper,
        actionEventMapper: actionEventMapper,
        resourceEventMapper: resourceEventMapper,
        errorEventMapper: errorEventMapper,
        longTaskEventMapper: longTaskEventMapper,
        vitalOperationStepEventMapper: vitalOperationStepEventMapper,
      ),
      logger,
    );
  }

  String? stringAt(JSObject event, List<String> path) {
    JSObject object = event;
    for (final key in path.take(path.length - 1)) {
      object = object.getProperty<JSObject>(key.toJS);
    }
    return object.getProperty<JSString?>(path.last.toJS)?.toDart;
  }

  group('hasMappers', () {
    test('is false without mappers', () {
      expect(createMapper().hasMappers, isFalse);
    });

    test('is false and warns with only a vital operation step mapper', () {
      final mapper = createMapper(vitalOperationStepEventMapper: (e) => e);

      expect(mapper.hasMappers, isFalse);
      verify(() => logger.warn(any())).called(1);
    });

    test('is true with a view mapper', () {
      expect(createMapper(viewEventMapper: (e) => e).hasMappers, isTrue);
    });
  });

  group('reads Browser SDK events', () {
    for (final MapEntry(key: name, value: json) in browserEvents.entries) {
      test('maps a $name event without changing it', () {
        var mapperCalls = 0;
        T identity<T>(T event) {
          mapperCalls++;
          return event;
        }

        final mapper = createMapper(
          viewEventMapper: identity,
          actionEventMapper: identity,
          resourceEventMapper: identity,
          errorEventMapper: identity,
          longTaskEventMapper: identity,
        );
        final event = _jsonParse(json);

        final result = mapper.beforeSend(event, null);

        expect(result, isTrue);
        expect(mapperCalls, 1);
        expect(_jsonStringify(event), _jsonStringify(_jsonParse(json)));
        verifyNever(() => logger.error(any()));
      });
    }
  });

  group('copies changes back', () {
    test('of view events', () {
      final mapper = createMapper(
        viewEventMapper: (event) {
          event.view
            ..name = 'RenamedView'
            ..url = 'https://example.com/renamed'
            ..referrer = 'https://example.com/referrer';
          event.context['added'] = {'nested': 1};
          event.context.remove('global');
          return event;
        },
      );
      final event = _jsonParse(browserEvents['view']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(stringAt(event, ['view', 'name']), 'RenamedView');
      expect(stringAt(event, ['view', 'url']), 'https://example.com/renamed');
      expect(
        stringAt(event, ['view', 'referrer']),
        'https://example.com/referrer',
      );
      expect(
        _jsonStringify(event.getProperty<JSObject>('context'.toJS)),
        '{"added":{"nested":1}}',
      );
    });

    test('of action events', () {
      final mapper = createMapper(
        actionEventMapper: (event) {
          event.action.target?.name = 'Download';
          event.view.name = 'RenamedView';
          return event;
        },
      );
      final event = _jsonParse(browserEvents['action']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(stringAt(event, ['action', 'target', 'name']), 'Download');
      expect(stringAt(event, ['view', 'name']), 'RenamedView');
    });

    test('of resource events', () {
      final mapper = createMapper(
        resourceEventMapper: (event) {
          event.resource.url = 'https://my_url/resource/1';
          return event;
        },
      );
      final event = _jsonParse(browserEvents['resource']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(stringAt(event, ['resource', 'url']), 'https://my_url/resource/1');
    });

    test('of error events', () {
      final mapper = createMapper(
        errorEventMapper: (event) {
          event.error
            ..message = 'Redacted'
            ..stack = 'redacted stack'
            ..fingerprint = 'mapped fingerprint';
          return event;
        },
      );
      final event = _jsonParse(browserEvents['error']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(stringAt(event, ['error', 'message']), 'Redacted');
      expect(stringAt(event, ['error', 'stack']), 'redacted stack');
      expect(stringAt(event, ['error', 'fingerprint']), 'mapped fingerprint');
    });

    test('of error resource URLs', () {
      final mapper = createMapper(
        errorEventMapper: (event) {
          event.error.resource?.url = 'https://my_url/resource/2';
          return event;
        },
      );
      final event = _jsonParse(browserEvents['network error']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(
        stringAt(event, ['error', 'resource', 'url']),
        'https://my_url/resource/2',
      );
    });

    test('of long task events', () {
      final mapper = createMapper(
        longTaskEventMapper: (event) {
          event.view.name = 'RenamedView';
          return event;
        },
      );
      final event = _jsonParse(browserEvents['long_task']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(stringAt(event, ['view', 'name']), 'RenamedView');
    });
  });

  group('clears fields set to null', () {
    final clearedFields =
        <String, (String event, RumWebEventMapper Function(), List<String>)>{
          'view name': (
            'view',
            () => createMapper(viewEventMapper: (e) => e..view.name = null),
            ['view', 'name'],
          ),
          'view referrer': (
            'view',
            () => createMapper(viewEventMapper: (e) => e..view.referrer = null),
            ['view', 'referrer'],
          ),
          'error stack': (
            'error',
            () => createMapper(errorEventMapper: (e) => e..error.stack = null),
            ['error', 'stack'],
          ),
          'error fingerprint': (
            'error',
            () => createMapper(
              errorEventMapper: (e) => e..error.fingerprint = null,
            ),
            ['error', 'fingerprint'],
          ),
          'error resource URL': (
            'network error',
            () =>
                createMapper(errorEventMapper: (e) => e..error.resource = null),
            ['error', 'resource', 'url'],
          ),
        };
    for (final MapEntry(key: name, value: (eventName, create, path))
        in clearedFields.entries) {
      test('sends an empty $name', () {
        final event = _jsonParse(browserEvents[eventName]!);
        expect(stringAt(event, path), isNotEmpty);

        expect(create().beforeSend(event, null), isTrue);

        expect(stringAt(event, path), '');
      });
    }

    test('leaves a missing field missing', () {
      final mapper = createMapper(
        errorEventMapper: (e) => e..error.stack = null,
      );
      final event = _jsonParse(browserEvents['network error']!);

      expect(mapper.beforeSend(event, null), isTrue);

      expect(stringAt(event, ['error', 'stack']), isNull);
    });
  });

  group('discards', () {
    final discardingMappers = <String, RumWebEventMapper Function()>{
      'action': () => createMapper(actionEventMapper: (_) => null),
      'resource': () => createMapper(resourceEventMapper: (_) => null),
      'error': () => createMapper(errorEventMapper: (_) => null),
      'long_task': () => createMapper(longTaskEventMapper: (_) => null),
    };
    for (final MapEntry(key: type, value: create)
        in discardingMappers.entries) {
      test('$type events when the mapper returns null', () {
        final event = _jsonParse(browserEvents[type]!);

        expect(create().beforeSend(event, null), isFalse);
      });
    }
  });

  test('does not read events of a type without a mapper', () {
    var errorMapperCalls = 0;
    final mapper = createMapper(
      errorEventMapper: (event) {
        errorMapperCalls++;
        return event;
      },
    );
    // A view event that can't be read, which would log an error if converted.
    final event = _jsonParse('{"type":"view","view":{"name":"FirstView"}}');

    expect(mapper.beforeSend(event, null), isTrue);
    expect(errorMapperCalls, 0);
    verifyNever(() => logger.error(any()));
  });

  test('sends vital events unchanged', () {
    final mapper = createMapper(
      viewEventMapper: (e) => e,
      actionEventMapper: (_) => null,
      resourceEventMapper: (_) => null,
      errorEventMapper: (_) => null,
      longTaskEventMapper: (_) => null,
    );
    final event = _jsonParse(vitalEvent);

    expect(mapper.beforeSend(event, null), isTrue);
    expect(_jsonStringify(event), _jsonStringify(_jsonParse(vitalEvent)));
  });

  group('sends the event unmapped', () {
    test('and logs once when the mapper throws', () {
      final mapper = createMapper(
        viewEventMapper: (event) {
          event.view.name = 'RenamedView';
          throw StateError('mapper failure');
        },
      );

      for (var i = 0; i < 2; i++) {
        final event = _jsonParse(browserEvents['view']!);
        expect(mapper.beforeSend(event, null), isTrue);
        expect(stringAt(event, ['view', 'name']), 'FirstView');
      }
      verify(() => logger.error(any())).called(1);
    });

    test('when the event cannot be read', () {
      final mapper = createMapper(actionEventMapper: (_) => null);
      final event = _jsonParse('{"type":"action","action":{"type":"tap"}}');

      expect(mapper.beforeSend(event, null), isTrue);
      verify(() => logger.error(any())).called(1);
    });

    test('when the mapped context cannot be converted', () {
      final mapper = createMapper(
        viewEventMapper: (event) {
          event.view.name = 'RenamedView';
          event.context['date'] = DateTime(2026);
          return event;
        },
      );
      final event = _jsonParse(browserEvents['view']!);

      expect(mapper.beforeSend(event, null), isTrue);
      expect(stringAt(event, ['view', 'name']), 'FirstView');
      expect(
        _jsonStringify(event),
        _jsonStringify(_jsonParse(browserEvents['view']!)),
      );
    });
  });
}
