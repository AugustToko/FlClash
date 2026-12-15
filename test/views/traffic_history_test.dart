import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:fl_clash/common/traffic_history.dart';
import 'package:fl_clash/common/traffic_history_storage.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/connection/traffic_history.dart';
import 'package:fl_clash/views/connection/traffic_ranking.dart';
import 'package:fl_clash/views/connection/traffic_widgets.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _RetryStore extends TrafficHistoryStorage {
  _RetryStore() : super(NativeDatabase.memory());

  var fail = true;
  var failClear = false;
  Completer<void>? reading;

  @override
  Future<bool> isEnabled() async {
    if (fail) throw StateError('unavailable');
    return super.isEnabled();
  }

  @override
  Future<void> prune(DateTime now) async {
    await reading?.future;
    await super.prune(now);
  }

  @override
  Future<void> clear() async {
    if (failClear) throw StateError('failed to clear');
    await super.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late TrafficHistory history;
  late DateTime now;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    now = DateTime(2026, 12, 3, 12);
  });

  tearDown(() => container.dispose());

  TrafficHistory createHistory([TrafficHistoryStorage? store]) =>
      TrafficHistory.withStorage(
        store ?? TrafficHistoryStorage(NativeDatabase.memory()),
        now: () => now,
      );

  TrackerInfo row(
    String id, {
    String host = 'new.test',
    String policy = 'Work',
    String process = 'browser',
    String sourceIP = '',
    int download = 0,
    int upload = 0,
  }) => TrackerInfo(
    id: id,
    start: now,
    metadata: Metadata(host: host, process: process, sourceIP: sourceIP),
    chains: ['entry', policy],
    rule: 'Match',
    rulePayload: '',
    download: download,
    upload: upload,
  );

  Future<void> pump(
    WidgetTester tester, {
    Widget? child,
    Size size = const Size(680, 1250),
    Locale locale = const Locale('en'),
  }) async {
    container.read(viewSizeProvider.notifier).update((_) => size);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: locale,
          child: child ?? TrafficHistoryView(history: history),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await history.close();
  }

  testWidgets('a saved source drilldown exports the displayed report only', (
    tester,
  ) async {
    history = createHistory();
    await history.setEnabled(true);
    history
      ..opened(row('a', sourceIP: '192.0.2.2', upload: 12))
      ..opened(row('b', sourceIP: '2001:db8::2', download: 5))
      ..opened(row('c', sourceIP: '192.0.2.2', host: 'old.test', download: 10));
    await pump(tester);
    await tap(tester, find.text('Source IP'));
    expect(find.textContaining('Several devices'), findsOneWidget);
    expect(find.text('22B'), findsOneWidget);
    await tap(tester, find.text('192.0.2.2'));
    expect(find.text('Source IP 192.0.2.2'), findsOneWidget);
    expect(find.text('old.test'), findsOneWidget);
    expect(find.text('new.test'), findsOneWidget);
    expect(find.byTooltip('Export traffic report (JSON)'), findsOneWidget);
    final saved = tester
        .widget<TrafficSummary>(find.byType(TrafficSummary))
        .exportReport!;
    await tap(tester, find.text('Source IP 192.0.2.2'));
    await tap(tester, find.text('Last month'));
    expect(find.byTooltip('Export traffic report (JSON)'), findsNothing);
    final data = await tester.runAsync(
      () async => jsonDecode(utf8.decode(await saved().encode())) as Map,
    );
    expect(data!['dimension'], 'host');
    expect(data['filters'], {'sourceIP': '192.0.2.2'});
    expect(data['period'], 'today');
    expect(data['localStartDate'], '2026-12-03');
    expect(data['totals']['totalBytes'], 22);
    expect((data['groups'] as List).map((g) => g['key']), [
      'new.test',
      'old.test',
    ]);
    await finish(tester);
  });

  testWidgets('a failed read explains the gap once and can be retried', (
    tester,
  ) async {
    final store = _RetryStore();
    history = createHistory(store);
    await pump(tester);
    final warning = find.textContaining('Totals may be incomplete.');
    expect(warning, findsOneWidget);
    expect(find.text('No traffic recorded for this period.'), findsNothing);
    store.fail = false;
    await tap(tester, find.byTooltip('Retry'));
    expect(warning, findsNothing);
    expect(find.text('No traffic recorded for this period.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a failed clear supersedes a slow filter read and allows retry', (
    tester,
  ) async {
    final store = _RetryStore()
      ..fail = false
      ..failClear = true;
    history = createHistory(store);
    await history.setEnabled(true);
    history.opened(row('saved', upload: 17));
    await pump(tester);
    final reading = store.reading = Completer<void>();
    await tester.tap(find.text('This month'));
    await tester.pump();
    await tester.tap(find.byTooltip('Clear all').hitTestable().first);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Clear all'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    reading.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Totals may be incomplete.'), findsOneWidget);
    expect(find.text('No traffic recorded for this period.'), findsNothing);
    await tap(tester, find.byTooltip('Retry'));
    expect(find.text('new.test'), findsOneWidget);
    expect(find.textContaining('Totals may be incomplete.'), findsNothing);
    await finish(tester);
  });

  testWidgets('an open history page follows the local calendar over New Year', (
    tester,
  ) async {
    now = DateTime(2026, 12, 31, 23, 59, 50);
    history = createHistory();
    await history.setEnabled(true);
    history.opened(row('dec', host: 'dec.test', download: 9));
    await pump(tester);
    expect(find.text('dec.test'), findsOneWidget);
    now = DateTime(2027, 1);
    history.opened(row('jan', host: 'jan.test', upload: 3));
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text('jan.test'), findsOneWidget);
    expect(find.text('dec.test'), findsNothing);
    await tap(tester, find.text('Last month'));
    expect(find.text('dec.test'), findsOneWidget);
    expect(find.text('jan.test'), findsNothing);
    await finish(tester);
  });

  testWidgets('disposing during a refresh drops its pending response', (
    tester,
  ) async {
    final store = _RetryStore()..fail = false;
    history = createHistory(store);
    await pump(tester);
    final reading = store.reading = Completer<void>();
    await tester.tap(find.byTooltip('Refresh totals').hitTestable().first);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    reading.complete();
    await history.close();
    await tester.pump(const Duration(days: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ranking opens opt-in history without importing the request snapshot',
    (tester) async {
      history = createHistory();
      final existing = row('a', host: 'old.test', download: 900);
      container.read(requestsProvider.notifier).addRequest(existing);
      await pump(
        tester,
        child: TrafficRankingView(history: history, matches: (_) => false),
      );
      await tap(tester, find.byTooltip('Traffic history'));
      expect(find.byType(TrafficHistoryView), findsOneWidget);
      expect(history.enabled, isFalse);
      expect(find.textContaining('Gaps are not estimated'), findsOneWidget);
      expect(find.textContaining('512 per day'), findsOneWidget);
      expect(find.text('old.test'), findsNothing);
      await tap(tester, find.text('Record traffic locally'));
      expect(history.enabled, isTrue);
      expect(find.text('No traffic recorded for this period.'), findsOneWidget);
      history
        ..changed({'a': (upload: 0, download: 904)})
        ..opened(row('b', upload: 6));
      await tap(tester, find.byTooltip('Refresh totals'));
      expect(find.text('10B'), findsOneWidget);
      expect(find.text('old.test'), findsOneWidget);
      expect(find.text('new.test'), findsOneWidget);
      await tap(tester, find.text('Record traffic locally'));
      expect(history.enabled, isFalse);
      expect(find.text('10B'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'month switch, sort and two levels of drilldown show only saved aggregates',
    (tester) async {
      history = createHistory();
      now = DateTime(2026, 11, 28);
      await history.setEnabled(true);
      history.opened(row('last', host: 'last.test', download: 55));
      now = DateTime(2026, 12, 1);
      history.opened(row('prior', host: 'earlier.test', download: 85));
      now = DateTime(2026, 12, 3);
      history
        ..opened(row('one', download: 18))
        ..opened(row('two', process: 'mail', upload: 12))
        ..opened(row('three', policy: 'Home', upload: 10));
      await pump(tester);
      expect(find.text('40B'), findsNWidgets(2));
      await tap(tester, find.text('Last month'));
      expect(find.text('last.test'), findsOneWidget);
      expect(find.text('new.test'), findsNothing);
      await tap(tester, find.text('This month'));
      expect(find.text('125B'), findsOneWidget);
      expect(find.text('earlier.test'), findsOneWidget);
      await tap(tester, find.byTooltip('Sort'));
      expect(find.text('Connections'), findsNothing);
      await tap(tester, find.text('Upload'));
      expect(find.text('22B'), findsNWidgets(2));
      await tap(tester, find.text('new.test'));
      expect(find.text('Host new.test'), findsOneWidget);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);
      await tap(tester, find.text('Work'));
      expect(find.text('Policy Work'), findsOneWidget);
      expect(find.text('mail'), findsOneWidget);
      expect(find.text('browser'), findsOneWidget);
      expect(find.text('earlier.test'), findsNothing);
      await tap(tester, find.text('Policy Work'));
      expect(find.text('Home'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'clear can be cancelled and confirmed on a narrow localized screen',
    (tester) async {
      history = createHistory();
      await history.setEnabled(true);
      history.opened(row('a', download: 55));
      await pump(
        tester,
        size: const Size(340, 900),
        locale: const Locale('zh'),
      );
      expect(find.text('历史流量'), findsWidgets);
      expect(find.text('在本机记录流量'), findsOneWidget);
      expect(find.text('上月'), findsOneWidget);
      await tap(tester, find.byTooltip('清除全部'));
      await tap(tester, find.text('取消'));
      expect((await history.read())!.totals.total, 55);
      await tap(tester, find.byTooltip('清除全部'));
      await tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('清除全部'),
        ),
      );
      expect(history.enabled, isTrue);
      expect(find.text('此时段暂无流量记录。'), findsOneWidget);
      expect((await history.read())!.totals.total, 0);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );
}
