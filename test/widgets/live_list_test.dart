import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/common/live_list_filters.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/widgets/fade_box.dart';
import 'package:fl_clash/widgets/live_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveListController push updates', () {
    test(
      'applies throttled items, query, keywords, and auto-scroll state',
      () async {
        final controller = LiveListController<String>(
          matches: (item, keywords, lowerQuery) {
            final normalized = item.toLowerCase();
            return keywords.every(normalized.contains) &&
                normalized.contains(lowerQuery);
          },
          throttleDuration: const Duration(milliseconds: 10),
        );

        controller.setItems(const ['alpha', 'beta'], throttled: true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(controller.state.value.items, const ['alpha', 'beta']);

        controller.setQuery('al');
        expect(controller.visibleItems, const ['alpha']);

        controller.setKeywords(const ['alpha']);
        expect(controller.state.value.keywords, const ['alpha']);

        controller.toggleAutoScrollToEnd();
        expect(controller.state.value.autoScrollToEnd, isFalse);

        controller.dispose();
      },
    );

    test('ignores equivalent item updates by default', () {
      final controller = LiveListController<String>(
        matches: (item, keywords, lowerQuery) => true,
      );

      final first = ['alpha', 'beta'];
      final equivalent = ['alpha', 'beta'];

      controller.setItems(first);
      expect(identical(controller.state.value.items, first), isTrue);

      controller.setItems(equivalent);
      expect(identical(controller.state.value.items, first), isTrue);

      controller.dispose();
    });
  });

  testWidgets('LiveListScaffold renders empty and populated states', (
    tester,
  ) async {
    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: LiveListScaffold<String>(
          title: 'Logs',
          controller: controller,
          emptyBuilder: (_) => const Text('EMPTY'),
          itemBuilder: (_, item) => Text('row:$item'),
        ),
      ),
    );

    expect(find.text('EMPTY'), findsOneWidget);

    controller.setItems(const ['alpha']);
    await tester.pump();

    expect(find.text('row:alpha'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsOneWidget);

    controller.dispose();
  });

  test('matchesLog preserves payload and level filtering', () {
    final log = Log(
      logLevel: LogLevel.warning,
      payload: 'dns timeout',
      dateTime: '2026-03-27 12:00:00',
    );

    expect(matchesLog(log, const [], 'dns'), isTrue);
    expect(matchesLog(log, const ['warning'], 'dns'), isTrue);
    expect(matchesLog(log, const ['error'], 'dns'), isFalse);
    expect(matchesLog(log, const [], 'proxy'), isFalse);
  });

  test('matchesTrackerInfo preserves query and keyword behavior', () {
    final tracker = TrackerInfo(
      id: '1',
      start: DateTime.parse('2026-03-27T12:00:00Z'),
      metadata: Metadata(
        host: 'example.com',
        destinationIP: '1.1.1.1',
        destinationPort: '443',
        process: 'chrome',
        network: 'tcp',
      ),
      chains: const ['ProxyA'],
      rule: 'DOMAIN',
      rulePayload: 'example.com',
    );

    expect(matchesTrackerInfo(tracker, const [], 'example'), isTrue);
    expect(matchesTrackerInfo(tracker, const ['ProxyA'], 'chrome'), isTrue);
    expect(matchesTrackerInfo(tracker, const ['DIRECT'], 'chrome'), isFalse);
  });

  testWidgets('LiveListController polling stops after dispose', (tester) async {
    var refreshCalls = 0;

    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
      pollInterval: const Duration(milliseconds: 20),
      onRefresh: () async {
        refreshCalls += 1;
        return ['item-$refreshCalls'];
      },
    )..startPolling();

    await tester.pump();
    expect(controller.state.value.items, const ['item-1']);

    controller.dispose();
    await tester.pump(const Duration(milliseconds: 40));
    expect(refreshCalls, 1);
  });

  testWidgets('LiveListController polling does not overlap async refreshes', (
    tester,
  ) async {
    var activeRefreshes = 0;
    var maxActiveRefreshes = 0;

    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
      pollInterval: const Duration(milliseconds: 10),
      onRefresh: () async {
        activeRefreshes += 1;
        if (activeRefreshes > maxActiveRefreshes) {
          maxActiveRefreshes = activeRefreshes;
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
        activeRefreshes -= 1;
        return const ['item'];
      },
    )..startPolling();

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(maxActiveRefreshes, 1);

    controller.dispose();
    await tester.pump(const Duration(milliseconds: 40));
  });

  testWidgets('queued refresh waits for the final refresh cycle', (
    tester,
  ) async {
    var refreshCount = 0;

    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
      onRefresh: () async {
        refreshCount += 1;
        final current = refreshCount;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return ['item-$current'];
      },
    );

    final first = controller.refresh();
    await tester.pump(const Duration(milliseconds: 5));
    var secondCompleted = false;
    final second = controller.refresh().then((_) {
      secondCompleted = true;
    });

    await tester.pump();
    expect(secondCompleted, isFalse);

    await tester.pump(const Duration(milliseconds: 40));

    expect(refreshCount, 2);
    expect(controller.state.value.items, const ['item-2']);

    await first;
    await second;
    controller.dispose();
  });

  testWidgets('polling swallows transient refresh failures and retries', (
    tester,
  ) async {
    var refreshCount = 0;

    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
      pollInterval: const Duration(milliseconds: 100),
      onRefresh: () async {
        refreshCount += 1;
        if (refreshCount == 1) {
          throw StateError('boom');
        }
        return ['item-$refreshCount'];
      },
    )..startPolling();

    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(milliseconds: 110));

    expect(controller.state.value.items, const ['item-2']);

    controller.dispose();
    await tester.pump(const Duration(milliseconds: 20));
  });

  testWidgets('LiveListScaffold.realtime applies shared realtime chrome', (
    tester,
  ) async {
    final controller = LiveListController<String>(
      matches: (item, keywords, lowerQuery) => true,
    );

    controller.setItems(const ['alpha', 'beta']);

    await tester.pumpWidget(
      MaterialApp(
        home: LiveListScaffold<String>.realtime(
          title: 'Realtime',
          controller: controller,
          emptyBuilder: (_) => const Text('EMPTY'),
          itemBuilder: (_, item) => Text('row:$item'),
        ),
      ),
    );

    expect(find.byType(FadeRotationScaleBox), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Align && widget.alignment == Alignment.topCenter,
      ),
      findsWidgets,
    );
    expect(find.byType(Divider), findsOneWidget);

    controller.dispose();
  });

  test('legacy live list state models are removed', () async {
    final source = await File('lib/models/common.dart').readAsString();
    final generated = await File(
      'lib/models/generated/common.freezed.dart',
    ).readAsString();

    expect(source.contains('abstract class LogsState'), isFalse);
    expect(source.contains('abstract class TrackerInfosState'), isFalse);
    expect(generated.contains('mixin _\$LogsState'), isFalse);
    expect(generated.contains('mixin _\$TrackerInfosState'), isFalse);
  });

  test('legacy custom live list equality hook is removed', () async {
    final source = await File('lib/widgets/live_list.dart').readAsString();

    expect(source.contains('typedef LiveListEquals'), isFalse);
    expect(source.contains('this.equals'), isFalse);
    expect(source.contains('final LiveListEquals<T>? equals;'), isFalse);
  });

  test('live list filters live under common instead of views', () async {
    expect(await File('lib/common/live_list_filters.dart').exists(), isTrue);
    expect(await File('lib/views/live_list_filters.dart').exists(), isFalse);
  });
}
