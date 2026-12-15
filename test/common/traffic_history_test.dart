import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/traffic_history.dart';
import 'package:fl_clash/common/traffic_history_storage.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/traffic_history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

class _BlockedStore extends TrafficHistoryStorage {
  _BlockedStore() : super(NativeDatabase.memory());

  final entered = Completer<void>();
  final resume = Completer<void>();
  bool fail = true;

  @override
  Future<void> append(TrafficByDay changes, DateTime now) async {
    if (!entered.isCompleted) entered.complete();
    await resume.future;
    if (fail) throw const FileSystemException('cannot write');
    await super.append(changes, now);
  }
}

void main() {
  late Directory directory;
  late File file;
  late DateTime now;
  late TrafficHistory history;

  TrafficHistory open() =>
      TrafficHistory(file: () async => file, now: () => now);

  TrackerInfo row(
    String id, {
    DateTime? start,
    String host = 'home.test',
    String policy = 'Work',
    String process = 'browser',
    int up = 0,
    int down = 0,
  }) => TrackerInfo(
    id: id,
    start: start ?? now,
    metadata: Metadata(host: host, process: process),
    chains: policy.isEmpty ? const [] : ['leaf', policy],
    rule: 'Match',
    rulePayload: '',
    upload: up,
    download: down,
  );

  Future<TrafficReport> read({
    TrafficPeriod period = TrafficPeriod.today,
    TrafficDimension by = TrafficDimension.host,
    TrafficMetric order = TrafficMetric.total,
    Map<TrafficDimension, String> filters = const {},
  }) async {
    final report = await history.read(
      period: period,
      dimension: by,
      order: order,
      filters: filters,
    );
    expect(history.failed, isFalse);
    return report!;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('traffic_history_');
    file = File('${directory.path}/traffic-history.sqlite');
    now = DateTime.utc(2026, 12, 1, 12);
    history = open();
  });

  tearDown(() async {
    await history.close(erase: true);
    await directory.delete(recursive: true);
  });

  test(
    'no file until enabled, then only new bytes and fresh openings count',
    () async {
      await history.start();
      final existing = row('old', up: 50, down: 100);
      history.opened(existing);
      expect((await read()).groups, isEmpty);
      expect(await file.exists(), isFalse);

      now = now.add(const Duration(seconds: 5));
      await history.setEnabled(true, baseline: [existing]);
      final brief = row('short', up: 2, down: 5);
      history
        ..opened(brief)
        ..closed(['short'])
        ..opened(brief)
        ..changed({'short': (upload: 2, download: 5)})
        ..changed({'old': (upload: 70, download: 110)})
        ..changed({'old': (upload: 70, download: 110)})
        ..changed({'old': (upload: 40, download: 120)})
        ..changed({'old': (upload: 70, download: 120)});
      final report = await read();
      expect(report.totals.upload, 22);
      expect(report.totals.download, 25);
      expect(report.totals.connections, isNull);
      expect(report.groups.single.totals.total, 47);
      expect((await read()).totals.total, 47);
    },
  );

  test(
    'restart, reconnect and pausing establish new baselines without filling gaps',
    () async {
      await history.setEnabled(true);
      final original = row('a', up: 25);
      history.opened(original);
      await history.close();
      now = now.add(const Duration(seconds: 20));
      history = open();
      await history.start();
      expect(history.enabled, isTrue);
      history
        ..opened(original.copyWith(upload: 300))
        ..changed({'a': (upload: 305, download: 0)})
        ..setAvailable(false)
        ..changed({'a': (upload: 1000, download: 0)})
        ..setAvailable(true)
        ..changed({'a': (upload: 1150, download: 0)}, lookup: (_) => original)
        ..changed({'a': (upload: 1160, download: 0)});
      expect((await read()).totals.upload, 40);

      await history.setEnabled(false);
      history.opened(row('paused', up: 999));
      await history.close();
      history = open();
      await history.start();
      expect(history.enabled, isFalse);
      expect((await read()).totals.upload, 40);
      await history.setEnabled(true);
      history
        ..changed({'a': (upload: 1300, download: 0)})
        ..changed({'a': (upload: 1301, download: 0)});
      expect((await read()).totals.total, 41);
    },
  );

  test('a missing opening counts only a known fresh connection', () async {
    final existing = row('existing');
    now = now.add(const Duration(seconds: 1));
    await history.setEnabled(true);
    final fresh = row('new', host: 'new.test');
    history
      ..changed({
        'existing': (upload: 20, download: 80),
        'new': (upload: 4, download: 10),
        'unknown': (upload: 11, download: 17),
      }, lookup: (id) => {'new': fresh, 'existing': existing}[id])
      ..opened(fresh.copyWith(upload: 4, download: 10))
      ..changed({
        'existing': (upload: 22, download: 80),
        'new': (upload: 4, download: 12),
        'unknown': (upload: 12, download: 17),
      });
    final report = await read();
    expect(report.totals.total, 19);
    expect(report.groups.map((group) => group.totals.total), [16, 2, 1]);
  });

  test(
    'the receipt day owns the increment, including New Year and leap day',
    () async {
      now = DateTime.utc(2027, 12, 31, 23, 59, 59);
      await history.setEnabled(true);
      history.opened(row('a', up: 12));
      now = DateTime.utc(2028, 1);
      history.changed({'a': (upload: 19, download: 1)});
      expect((await read()).totals.total, 8);
      expect((await read(period: TrafficPeriod.lastMonth)).totals.total, 12);
      now = DateTime.utc(2028, 1, 2);
      history.changed({'a': (upload: 20, download: 4)});
      expect((await read()).totals.total, 4);
      expect((await read(period: TrafficPeriod.thisMonth)).totals.total, 12);
      now = DateTime.utc(2028, 2, 29);
      history.changed({'a': (upload: 21, download: 4)});
      await history.close();
      history = open();
      await history.start();
      expect((await read(period: TrafficPeriod.lastMonth)).totals.total, 12);
      expect((await read()).totals.total, 1);
      final raw = sqlite3.open(file.path);
      try {
        expect(
          raw
              .select('SELECT DISTINCT day FROM daily ORDER BY day')
              .map((row) => row['day']),
          [20280101, 20280102, 20280229],
        );
        expect(
          raw.select('PRAGMA table_info(daily)').map((row) => row['name']),
          [
            'day',
            'host',
            'policy',
            'process',
            'overflow',
            'upload',
            'download',
          ],
        );
      } finally {
        raw.close();
      }
    },
  );

  test(
    'a report partitions traffic into exact host, policy and process groups',
    () async {
      await history.setEnabled(true);
      history
        ..opened(row('1', host: 'HOME.test', policy: "O'Hare", up: 4))
        ..opened(row('2', policy: "O'Hare", process: 'Mail', down: 3))
        ..opened(row('3', process: 'Mail', up: 10))
        ..opened(row('4', host: 'cdn.test', down: 30))
        ..opened(row('5', host: '', policy: '', process: '', up: 1));
      final hosts = await read(order: TrafficMetric.upload);
      expect(hosts.groups.map((g) => g.key), ['home.test', '', 'cdn.test']);
      expect(hosts.totals.total, 48);
      final policies = await read(
        by: TrafficDimension.policy,
        filters: {TrafficDimension.host: 'home.test'},
      );
      expect(policies.groups.map((g) => g.key), ['Work', "O'Hare"]);
      expect(policies.totals.total, 17);
      final apps = await read(
        by: TrafficDimension.process,
        filters: {
          TrafficDimension.host: 'home.test',
          TrafficDimension.policy: "O'Hare",
        },
      );
      expect(apps.groups.map((g) => g.key), ['browser', 'Mail']);
      expect(apps.totals.total, 7);
    },
  );

  test(
    'storage and report limits fold excess into Other while preserving bytes',
    () async {
      await history.setEnabled(true);
      history.opened(
        row('extra-long', host: 'x' * (historyKeyLimit + 1), up: 3),
      );
      for (var i = 0; i < historyGroupLimit; i++) {
        history.opened(row('id-$i', host: '$i.test', up: 1));
      }
      await history.flush();
      await history.close();
      history = open();
      await history.start();
      history
        ..opened(row('new', host: 'new.test', up: 8))
        ..opened(row('old', host: '0.test', up: 4))
        ..opened(row('long', host: 'x' * (historyKeyLimit + 1), up: 2));
      final today = await read();
      expect(today.groups, hasLength(historyGroupLimit + 1));
      expect(today.groups.first.totals.upload, 5);
      expect(today.groups.last.key, isNull);
      expect(today.groups.last.totals.upload, 13);
      final raw = sqlite3.open(file.path);
      try {
        expect(
          raw.select('SELECT COUNT(*) AS n FROM daily').single['n'],
          historyGroupLimit + 1,
        );
      } finally {
        raw.close();
      }
      now = now.add(const Duration(days: 1));
      history.opened(row('tomorrow', host: 'extra.test', down: 21));
      final month = await read(period: TrafficPeriod.thisMonth);
      expect(month.groups, hasLength(historyGroupLimit + 1));
      expect(month.totals.total, historyGroupLimit + 38);
      expect(month.groups.last.totals.total, 14);
      expect(
        month.groups.fold<int>(0, (sum, g) => sum + g.totals.total),
        month.totals.total,
      );
    },
  );

  test('eviction excludes a replay but keeps newer delayed openings', () async {
    await history.setEnabled(true);
    final oldest = row('a', up: 40);
    history.opened(oldest);
    now = now.add(const Duration(seconds: 1));
    for (var i = 0; i < historyCursorLimit - 1; i++) {
      history.opened(row('id-$i'));
    }
    final burst = now;
    now = now.add(const Duration(seconds: 1));
    history
      ..opened(row('early', start: burst, down: 5))
      ..opened(row('later', start: burst, up: 4))
      ..opened(oldest);
    expect(history.cursorCount, historyCursorLimit);
    expect((await read()).totals.total, 49);
  });

  test('a blocked history write does not hold up Core shutdown', () async {
    final store = _BlockedStore()..fail = false;
    history = TrafficHistory.withStorage(store, now: () => now);
    await history.setEnabled(true);
    history.opened(row('a', up: 10));
    final writing = history.flush();
    await store.entered.future;
    try {
      await history.flushForExit().timeout(const Duration(seconds: 1));
      expect(store.resume.isCompleted, isFalse);
    } finally {
      store.resume.complete();
      await writing;
    }
    expect((await read()).totals.total, 10);
  });

  test(
    'failed writes retry exactly once with new traffic accumulated in flight',
    () async {
      final store = _BlockedStore();
      history = TrafficHistory.withStorage(store, now: () => now);
      await history.setEnabled(true);
      history.opened(row('a', up: 10));
      final writing = history.flush();
      await store.entered.future;
      history.changed({'a': (upload: 37, download: 3)});
      store.resume.complete();
      await writing;
      expect(history.failed, isTrue);
      store.fail = false;
      await history.flush();
      expect(history.failed, isFalse);
      expect((await read()).totals.total, 40);
      expect((await read()).totals.total, 40);
    },
  );

  test(
    'clear after an in-flight failure and pause cannot restore the old batch',
    () async {
      final store = _BlockedStore();
      history = TrafficHistory.withStorage(store, now: () => now);
      await history.setEnabled(true);
      history.opened(row('a', up: 10));
      final writing = history.flush();
      await store.entered.future;
      final clearing = history.clear();
      final pausing = history.setEnabled(false);
      store.resume.complete();
      await Future.wait([writing, clearing, pausing]);
      expect(history.enabled, isFalse);
      store.fail = false;
      await history.setEnabled(true);
      history
        ..changed({'a': (upload: 95, download: 0)})
        ..changed({'a': (upload: 98, download: 0)});
      expect((await read()).totals.total, 3);
    },
  );

  test(
    'a failed clear cannot show an empty report over data still on disk',
    () async {
      var missingPath = false;
      history = TrafficHistory(
        file: () async {
          if (missingPath) throw const FileSystemException('unavailable');
          return file;
        },
        now: () => now,
      );
      await history.setEnabled(true);
      history.opened(row('old', down: 55));
      await history.flush();
      missingPath = true;
      await history.clear();
      expect(history.failed, isTrue);
      expect(history.enabled, isFalse);
      expect(await history.read(), isNull);
      expect(history.failed, isTrue);
      missingPath = false;
      expect((await read()).totals.total, 55);
      expect(history.enabled, isTrue);
      await history.clear();
      expect((await read()).totals.total, 0);
    },
  );

  test(
    'clearing a damaged file repairs the opt-in store without touching other data',
    () async {
      await file.writeAsString('invalid database');
      await history.start();
      expect(history.failed, isTrue);
      expect(history.enabled, isFalse);
      await history.clear();
      expect(history.failed, isFalse);
      expect(await file.exists(), isFalse);
      await history.setEnabled(true);
      history.opened(row('ok', down: 35));
      expect((await read()).totals.total, 35);
      await history.clear();
      expect(history.enabled, isTrue);
      expect((await read()).totals.total, 0);
    },
  );
}
