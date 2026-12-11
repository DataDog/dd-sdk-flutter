// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2022-Present Datadog, Inc.

import 'package:datadog_common_test/datadog_common_test.dart';
import 'package:datadog_integration_test_app/integration_scenarios/scenario_runner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'common.dart';
import 'rum_manual_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // This is the same test as rum_manual_test.dart, but with the following
  // mappers:
  //  * viewMapper renames ThirdManualRumView URL to ThirdView
  //  * actionMapper changes 'Tapped Download' to 'Download'
  //  * actionMapper discards the 'Next Screen' tap
  //  * actionMapper discards 'User Scrolling' events
  //  * resourceMapper and errorMapper rewite the urls to replace 'fake_url' with 'my_url'
  //  * errorMapper changes 'custom-fingerprint' to 'mapped fingerprint'
  //  * longTask mapper discards all long tasks less than 200 ms
  //  * longTask mapper renames ThirdManualRumView to ThirdView
  testWidgets('test instrumentation with mappers', skip: isDdSdkCppPlatform(), (
    WidgetTester tester,
  ) async {
    var serverRecorder = await openTestScenario(
      tester,
      menuTitle: 'Manual RUM Scenario',
      scenarioName: mappedInstrumentationScenarioName,
    );

    await performUserInteractions(tester);

    final requestLog = <RequestLog>[];
    final rumLog = <RumEventDecoder>[];
    await serverRecorder.pollSessionRequests(const Duration(seconds: 50), (
      requests,
    ) {
      requestLog.addAll(requests);
      rumLog.addAll(requests.expand((r) => r.asRumEvents()));
      final allSessions = RumSessionDecoder.fromEvents(rumLog);
      return allSessions.isNotEmpty &&
          allSessions.last.visits.length >= (kIsWeb ? 4 : 3);
    });

    final session = RumSessionDecoder.fromEvents(rumLog).last;
    expect(session.visits.length, kIsWeb ? 4 : 3);

    final view1 = session.visits[0];
    // In some cases, application_start doesn't get associated to the first view
    var actionCount = 1;
    var baseAction = 0;
    if (view1.actionEvents[0].actionType == 'application_start') {
      actionCount = 2;
      baseAction = 1;
    }
    expect(view1.actionEvents.length, actionCount);
    expect(view1.actionEvents[0 + baseAction].actionType, 'tap');
    expect(view1.actionEvents[0 + baseAction].actionName, 'Download');

    // Web also reports the resources the browser loads.
    final resourceUrls = [for (final e in view1.resourceEvents) e.url];
    if (!kIsWeb) {
      expect(resourceUrls.length, 1);
    }
    expect(resourceUrls, contains('https://my_url/resource/1'));
    expect(resourceUrls, everyElement(isNot(contains('fake_url'))));

    expect(view1.errorEvents.length, 1);
    expect(view1.errorEvents[0].resourceUrl, 'https://my_url/resource/2');

    final view2 = session.visits[1];
    // Scroll and 'Next Screen' tap are discarded
    expect(view2.actionEvents.length, 0);
    expect(view2.longTaskEvents.length, greaterThanOrEqualTo(1));
    for (var longTask in view2.longTaskEvents) {
      expect(
        longTask.duration,
        greaterThanOrEqualTo(const Duration(milliseconds: 200).inNanoseconds),
      );
    }

    expect(view2.errorEvents[0].fingerprint, 'mapped fingerprint');

    final view3 = session.visits[2];
    expect(view3.name, 'ThirdManualRumView');
    expect(view3.viewEvents.first.view.viewData['url'], 'ThirdView');
  });
}
