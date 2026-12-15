import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/connection/requests.dart';
import 'package:fl_clash/views/connection/traffic_ranking.dart';
import 'package:fl_clash/views/connection/traffic_widgets.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

TrackerInfo _row(
  String id, {
  String host = 'example.test',
  String process = 'browser',
  String policy = 'Work',
  String sourceIP = '',
  int upload = 0,
  int download = 0,
}) => TrackerInfo(
  id: id,
  start: DateTime.utc(2026),
  metadata: Metadata(
    host: host,
    process: process,
    sourceIP: sourceIP,
    network: 'tcp',
    destinationPort: '443',
  ),
  rule: 'MATCH',
  rulePayload: '',
  chains: policy.isEmpty ? const [] : ['Node', policy],
  upload: upload,
  download: download,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  Future<void> pumpView(
    WidgetTester tester,
    List<TrackerInfo> rows, {
    Widget child = const TrafficRankingView(),
    Size size = const Size(600, 980),
    Locale locale = const Locale('en'),
  }) async {
    container.read(viewSizeProvider.notifier).update((_) => size);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    container.read(requestsProvider.notifier).value = ConnectionLog(
      500,
    ).open(rows);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(locale: locale, child: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder inRanking(Finder finder) =>
      find.descendant(of: find.byType(TrafficRankingView), matching: finder);

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
  }

  testWidgets('source ranking keeps the displayed filters and frozen bytes', (
    tester,
  ) async {
    await pumpView(tester, [
      _row('a', sourceIP: '192.0.2.1', download: 20),
      _row('b', sourceIP: '192.0.2.1', upload: 15),
      _row('c', sourceIP: '2001:db8::1', download: 10),
    ]);
    await tap(tester, find.text('Source IP'));
    expect(find.textContaining('Several devices'), findsOneWidget);
    expect(find.text('35B'), findsOneWidget);
    expect(find.text('2001:db8::1'), findsOneWidget);
    final saved = tester
        .widget<TrafficSummary>(find.byType(TrafficSummary))
        .exportReport!;
    container.read(requestsProvider.notifier).updateTraffic({
      'c': (upload: 30, download: 20),
    });
    await tap(tester, find.byTooltip('Refresh totals'));
    await tap(tester, find.text('Process'));
    final data = await tester.runAsync(
      () async => jsonDecode(utf8.decode(await saved().encode())) as Map,
    );
    expect(data!['dimension'], 'sourceIP');
    expect(data['totals']['totalBytes'], 45);
    expect(data['totals']['connections'], 3);
    await tap(tester, find.text('Source IP'));
    await tap(tester, find.text('192.0.2.1'));
    expect(inRanking(find.byType(TrackerInfoItem)), findsNWidgets(2));
    await tap(tester, inRanking(find.text('Host')));
    final child = tester
        .widget<TrafficSummary>(inRanking(find.byType(TrafficSummary)))
        .exportReport!;
    final detail = await tester.runAsync(
      () async => jsonDecode(utf8.decode(await child().encode())) as Map,
    );
    expect(detail!['filters'], {'sourceIP': '192.0.2.1'});
    expect(detail['totals']['totalBytes'], 35);
  });

  testWidgets(
    'export handles cancellation, failure and disposal while saving',
    (tester) async {
      await pumpView(tester, [_row('a', download: 25)]);
      final summary = tester.widget<TrafficSummary>(
        find.byType(TrafficSummary),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      var pending = Completer<bool>();
      var attempts = 0;
      final view = TrafficSummary(
        sample: summary.sample,
        capturedAt: summary.capturedAt,
        metric: summary.metric,
        exportReport: summary.exportReport,
        saveReport: (report) async {
          attempts++;
          if (attempts == 1) return false;
          if (attempts == 2) throw StateError('failed');
          if (attempts == 3) return true;
          return pending.future;
        },
      );
      await pumpView(tester, const [], child: view);
      final button = find.byTooltip('Export traffic report (JSON)');
      final failure = find.text('Bad state: failed');
      final success = find.text('Export successful');

      Future<void> waitForBanner(Finder banner, BannerLevel level) async {
        expect(banner, findsOneWidget);
        await tester.pump(level.duration);
        await tester.pumpAndSettle();
        expect(banner, findsNothing);
      }

      await tap(tester, button);
      expect(failure, findsNothing);
      expect(success, findsNothing);
      expect(tester.takeException(), isNull);
      await tap(tester, button);
      await waitForBanner(failure, BannerLevel.error);
      expect(tester.takeException(), isNull);
      await tap(tester, button);
      await waitForBanner(success, BannerLevel.info);
      expect(tester.takeException(), isNull);

      Future<void> leaveWhileSaving(int count) async {
        await tester.tap(button);
        await tester.pump();
        expect(attempts, count);
        expect(
          tester.widget<IconButton>(find.byType(IconButton)).onPressed,
          isNull,
        );
        await pumpView(tester, const [], child: const Text('Another page'));
        expect(button, findsNothing);
        expect(find.byType(BannerHost), findsOneWidget);
      }

      await leaveWhileSaving(4);
      pending.complete(true);
      await tester.pumpAndSettle();
      expect(success, findsNothing);
      expect(tester.takeException(), isNull);

      pending = Completer<bool>();
      await pumpView(tester, const [], child: view);
      await leaveWhileSaving(5);
      pending.completeError(StateError('failed'));
      await tester.pumpAndSettle();
      expect(failure, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('search and status carry into groups, connections and detail', (
    tester,
  ) async {
    final live = [
      _row('a', download: 25),
      _row('b', upload: 15, policy: 'Home'),
      _row('c', host: 'other.test', process: 'mail', download: 90),
    ];
    final closed = _row(
      'd',
      host: 'stale.test',
      download: 100,
    ).copyWith(closedAt: DateTime.utc(2026, 1, 2));
    await pumpView(
      tester,
      [...live, closed],
      child: RequestsView(
        status: ConnectionStatus.active,
        connectionsReader: () async => live,
      ),
    );
    expect(find.text('stale.test'), findsNothing);
    await tap(tester, find.byTooltip('Search'));
    await tester.enterText(find.byType(TextField), 'app:browser');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Traffic ranking'));
    expect(inRanking(find.text('40B')), findsNWidgets(2));
    expect(inRanking(find.text('stale.test')), findsNothing);
    expect(inRanking(find.text('other.test')), findsNothing);

    await tap(tester, inRanking(find.text('example.test')));
    expect(inRanking(find.byType(TrackerInfoItem)), findsNWidgets(2));
    await tap(tester, inRanking(find.text('Policy')));
    expect(inRanking(find.text('Work')), findsOneWidget);
    expect(inRanking(find.text('Home')), findsOneWidget);
    await tap(tester, inRanking(find.text('Work')));
    final rows = inRanking(find.byType(TrackerInfoItem));
    expect(tester.widget<TrackerInfoItem>(rows).trackerInfo.id, 'a');
    await tap(tester, rows);
    final detail = tester.widget<TrackerInfoDetailView>(
      find.byType(TrackerInfoDetailView),
    );
    expect(detail.trackerInfo.id, 'a');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets(
    'empty failed status refreshes to every attempt behind a merged row',
    (tester) async {
      await pumpView(
        tester,
        [_row('other', host: 'other.test', upload: 125)],
        size: const Size(1400, 980),
        child: const RequestsView(status: ConnectionStatus.failed),
      );
      await tap(tester, find.byTooltip('Traffic ranking'));
      expect(inRanking(find.text('No failed connections')), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        container
            .read(requestsProvider.notifier)
            .addRequest(
              _row('failed-$i', upload: 7).copyWith(
                closedAt: DateTime.utc(2026, 1, 2),
                failure: const ConnectionFailure(
                  kind: ConnectionFailureKind.timeout,
                ),
              ),
            );
      }
      await tester.pump();
      expect(inRanking(find.text('example.test')), findsNothing);
      await tap(tester, inRanking(find.byTooltip('Refresh totals')));
      expect(inRanking(find.text('21B')), findsNWidgets(2));
      expect(inRanking(find.text('other.test')), findsNothing);
      await tap(tester, inRanking(find.text('example.test')));
      expect(inRanking(find.byType(TrackerInfoItem)), findsNWidgets(3));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
  );

  testWidgets(
    'the metric controls sort and shares, refresh takes one new snapshot',
    (tester) async {
      var reads = 0;
      await pumpView(
        tester,
        [
          _row('a', host: 'alpha.test', upload: 30),
          _row('b', host: 'beta.test', download: 70),
        ],
        child: TrafficRankingView(
          matches: (_) {
            reads++;
            return true;
          },
        ),
      );
      expect(reads, 2);
      double top(String host) => tester.getTopLeft(find.text(host)).dy;
      expect(top('beta.test'), lessThan(top('alpha.test')));
      expect(find.text('70%'), findsOneWidget);
      expect(find.text('30%'), findsOneWidget);
      expect(find.text('100B'), findsOneWidget);

      await tap(tester, find.byTooltip('Sort'));
      await tap(tester, find.text('Upload'));
      expect(top('alpha.test'), lessThan(top('beta.test')));
      expect(find.text('100%'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      container.read(requestsProvider.notifier).updateTraffic({
        'b': (upload: 90, download: 70),
      });
      await tester.pump();
      expect(top('alpha.test'), lessThan(top('beta.test')));
      expect(find.text('120B'), findsNothing);
      expect(reads, 2);
      await tap(tester, find.byTooltip('Refresh totals'));
      expect(reads, 4);
      expect(top('beta.test'), lessThan(top('alpha.test')));
      expect(find.text('120B'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
    },
  );

  testWidgets(
    'narrow localized pages retain unknown groups and zero-byte sessions',
    (tester) async {
      await pumpView(
        tester,
        [_row('a', host: '', process: '', policy: '')],
        size: const Size(340, 820),
        locale: const Locale('zh'),
      );
      expect(find.text('流量排行'), findsWidgets);
      expect(find.textContaining('最近 2000 条连接'), findsOneWidget);
      for (final label in ['主机', '策略', '进程', '源IP']) {
        await tap(tester, find.text(label));
        expect(find.text('未知'), findsOneWidget);
        expect(find.text('0%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tap(tester, find.byTooltip('排序'));
      await tap(tester, find.text('连接'));
      expect(find.text('100%'), findsOneWidget);
      await tap(tester, find.text('未知'));
      expect(find.byType(TrackerInfoItem), findsOneWidget);
    },
  );

  testWidgets(
    'large logs build visible groups lazily and reset scroll on regroup',
    (tester) async {
      await pumpView(tester, [
        for (var n = 0; n < 20000; n++)
          _row('$n', host: '$n.test', download: n),
      ]);
      expect(find.text('19999.test'), findsOneWidget);
      expect(find.text('0.test'), findsNothing);
      expect(find.byType(RecordListItem).evaluate().length, lessThan(50));
      await tester.drag(find.text('19999.test'), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('19999.test').hitTestable(), findsNothing);
      await tap(tester, find.text('Process'));
      expect(find.text('browser').hitTestable(), findsOneWidget);
      expect(find.textContaining('Connections 2000'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the connections action stays out of DNS results', (
    tester,
  ) async {
    await pumpView(
      tester,
      const [],
      child: const RequestsView(segment: RequestsSegment.dns),
    );
    expect(find.byTooltip('Traffic ranking'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
}
