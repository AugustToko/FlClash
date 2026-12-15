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
    String sourceIP = '',
    int up = 0,
    int down = 0,
  }) => TrackerInfo(
    id: id,
    start: start ?? now,
    metadata: Metadata(host: host, process: process, sourceIP: sourceIP),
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
    'a poll that noticed a close cannot swallow the final traffic event',
    () async {
      await history.setEnabled(true);
      final polled = row('brief').copyWith(closedAt: now);
      history
        ..changed({'brief': (upload: 3, download: 25)}, lookup: (_) => polled)
        ..changed({'brief': (upload: 5, download: 30)}, lookup: (_) => polled)
        ..closed(['brief'])
        ..changed({'brief': (upload: 5, download: 30)}, lookup: (_) => polled)
        ..closed(['brief']);
      expect((await read()).totals.total, 35);
    },
  );

  test(
    'turning off stops sampling while an earlier write is blocked',
    () async {
      final store = _BlockedStore()..fail = false;
      history = TrafficHistory.withStorage(store, now: () => now);
      await history.setEnabled(true);
      history.opened(row('active', up: 6));
      final writing = history.flush();
      await store.entered.future;
      final disabling = history.setEnabled(false);
      history
        ..changed({'active': (upload: 42, download: 300)})
        ..opened(row('after', down: 900));
      store.resume.complete();
      await Future.wait([writing, disabling]);
      expect(history.enabled, isFalse);
      expect((await read()).totals.total, 6);
    },
  );

  test('reconnecting invalidates a queued opt-in snapshot', () async {
    final existing = row('old', down: 10);
    final enabling = history.setEnabled(true, baseline: [existing]);
    now = now.add(const Duration(seconds: 1));
    history
      ..setAvailable(false)
      ..setAvailable(true);
    await enabling;
    history
      ..changed({'old': (upload: 0, download: 200)}, lookup: (_) => existing)
      ..changed({'old': (upload: 0, download: 205)});
    expect((await read()).totals.download, 5);
  });

  test(
    'late rule matches refine subsequent traffic without replaying the opening',
    () async {
      await history.setEnabled(true);
      final snapshot = row('a', up: 20);
      final opening = snapshot.copyWith(
        upload: 5,
        ruleMatch: connectionRuleMatchFromJson({
          'index': 4,
          'table': '',
          'type': 'Domain',
          'payload': 'home.test',
          'target': 'Matched',
        }),
      );
      history
        ..changed({'a': (upload: 20, download: 0)}, lookup: (_) => snapshot)
        ..opened(opening)
        ..changed({'a': (upload: 22, download: 8)})
        ..opened(opening)
        ..changed({'a': (upload: 3, download: 12)})
        ..changed({'a': (upload: 25, download: 1)});
      final policies = await read(by: TrafficDimension.policy);
      expect(policies.totals.total, 37);
      expect(
        {for (final g in policies.groups) g.key: g.totals.total},
        {'Work': 20, 'Matched': 17},
      );
    },
  );

  test('an ID reused after a missing opening starts a new sequence', () async {
    await history.setEnabled(true);
    history
      ..changed({'unknown': (upload: 100, download: 0)})
      ..closed(['unknown'])
      ..opened(row('known', up: 5))
      ..closed(['known']);
    now = now.add(const Duration(seconds: 1));
    final replacement = row('known', host: 'replacement.test');
    history
      ..opened(row('unknown', down: 3))
      ..changed({'unknown': (upload: 0, download: 5)})
      ..changed({'known': (upload: 1, download: 5)}, lookup: (_) => replacement)
      ..closed(['known'])
      ..changed({
        'known': (upload: 900, download: 900),
      }, lookup: (_) => replacement);
    final report = await read();
    expect(report.totals.total, 16);
    expect(report.groups.last.key, 'replacement.test');
    expect(report.groups.last.totals.total, 6);
  });

  test(
    'a falling count needs a newer start to establish an ID reuse',
    () async {
      await history.setEnabled(true);
      final first = row('id', up: 100, down: 20);
      history.opened(first);
      now = now.add(const Duration(seconds: 1));
      final second = row('id', host: 'replacement.test');
      history
        ..changed({'id': (upload: 50, download: 22)}, lookup: (_) => first)
        ..changed({'id': (upload: 2, download: 1)}, lookup: (_) => second)
        ..changed({'id': (upload: 3, download: 4)})
        ..opened(first);
      final report = await read();
      expect(report.totals.total, 129);
      expect(report.groups.last.key, 'replacement.test');
      expect(report.groups.last.totals.total, 7);
    },
  );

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
            'sourceIP',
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

  test('version one keeps its setting, previous totals and overflow', () async {
    final old = sqlite3.open(file.path);
    try {
      old.execute('''
        PRAGMA user_version = 1;
        CREATE TABLE settings (id INTEGER PRIMARY KEY, enabled INTEGER NOT NULL);
        INSERT INTO settings VALUES (1, 1);
        CREATE TABLE daily (
          day INTEGER NOT NULL,
          host TEXT NOT NULL,
          policy TEXT NOT NULL,
          process TEXT NOT NULL,
          overflow INTEGER NOT NULL,
          upload INTEGER NOT NULL,
          download INTEGER NOT NULL,
          PRIMARY KEY (day, overflow, host, policy, process)
        ) WITHOUT ROWID;
        CREATE TRIGGER bound_daily_groups AFTER INSERT ON daily BEGIN SELECT 1; END;
        INSERT INTO daily VALUES
          (20261130, 'last.test', 'Work', 'browser', 0, 1, 2),
          (20261201, 'home.test', 'Work', 'browser', 0, 5, 7),
          (20261201, '', '', '', 1, 9, 11);
      ''');
    } finally {
      old.close();
    }
    await history.start();
    expect(history.enabled, isTrue);
    history
      ..opened(row('first', sourceIP: '192.0.2.1', up: 3))
      ..opened(row('second', sourceIP: '2001:db8::1', down: 4));
    await history.close();
    history = open();
    final byIP = await read(by: TrafficDimension.sourceIP);
    expect(byIP.totals.total, 39);
    expect(
      {for (final group in byIP.groups) group.key: group.totals.total},
      {'': 12, '192.0.2.1': 3, '2001:db8::1': 4, null: 20},
    );
    expect((await read(period: TrafficPeriod.lastMonth)).totals.total, 3);
    final unknown = await read(filters: {TrafficDimension.sourceIP: ''});
    expect(unknown.groups.single.key, 'home.test');
    expect(unknown.totals.total, 12);
    final one = await read(
      by: TrafficDimension.process,
      filters: {
        TrafficDimension.host: 'home.test',
        TrafficDimension.policy: 'Work',
        TrafficDimension.sourceIP: '2001:db8::1',
      },
    );
    expect(one.groups.single.key, 'browser');
    expect(one.totals.download, 4);
    expect(one.totals.upload, 0);
  });

  test('late source metadata applies only to subsequent increments', () async {
    await history.setEnabled(true);
    final initial = row('a', up: 4);
    history
      ..changed({'a': (upload: 4, download: 0)}, lookup: (_) => initial)
      ..opened(row('a', sourceIP: '192.0.2.9', up: 2))
      ..changed({'a': (upload: 9, download: 8)})
      ..opened(initial)
      ..changed({'a': (upload: 9, download: 10)});
    final report = await read(by: TrafficDimension.sourceIP);
    expect(
      {for (final g in report.groups) g.key: g.totals.total},
      {'': 4, '192.0.2.9': 15},
    );
  });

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
    'rolling the local day back hides later bytes without deleting them',
    () async {
      now = DateTime(2028, 2, 29, 0, 10);
      await history.setEnabled(true);
      history.opened(row('saved', up: 15));
      await history.flush();
      history.opened(row('pending', down: 10));
      now = DateTime(2028, 2, 28, 23, 55);
      history.changed({'saved': (upload: 18, download: 0)});
      expect((await read()).totals.total, 3);
      expect((await read(period: TrafficPeriod.thisMonth)).totals.total, 3);
      now = DateTime(2028, 2, 29, 0, 15);
      expect((await read()).totals.total, 25);
      expect((await read(period: TrafficPeriod.thisMonth)).totals.total, 28);
    },
  );

  test('unknown groups can be filtered without pulling in Other', () async {
    await history.setEnabled(true);
    history
      ..opened(row('unknown', host: '', process: 'app', up: 4))
      ..opened(row('full', host: 'h' * historyKeyLimit, down: 8))
      ..opened(row('overflow', host: 'h' * (historyKeyLimit + 1), down: 30));
    final all = await read();
    expect(all.groups.map((g) => g.key), ['h' * historyKeyLimit, '', null]);
    expect(all.totals.total, 42);
    final filtered = await read(
      by: TrafficDimension.process,
      filters: {TrafficDimension.host: ''},
    );
    expect(filtered.groups.single.key, 'app');
    expect(filtered.totals.total, 4);
  });

  test(
    'a full batch cannot displace an already saved group after restart',
    () async {
      await history.setEnabled(true);
      history.opened(row('first', up: 3));
      await history.close();
      history = open();
      await history.start();
      for (var i = 0; i < historyGroupLimit; i++) {
        history.opened(row('id-$i', host: '$i.test', up: 1));
      }
      history.opened(row('repeat', down: 20));
      final report = await read();
      expect(report.groups.first.key, 'home.test');
      expect(report.groups.first.totals.total, 23);
      expect(report.groups.last.key, isNull);
      expect(report.groups.last.totals.total, 1);
      expect(report.totals.total, historyGroupLimit + 23);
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

  test('a failed final write is retried without resuming recording', () async {
    final store = _BlockedStore()..resume.complete();
    history = TrafficHistory.withStorage(store, now: () => now);
    await history.setEnabled(true);
    history.opened(row('before', up: 8, down: 1));
    await history.setEnabled(false);
    expect(history.enabled, isFalse);
    expect(history.failed, isTrue);
    history.opened(row('after', up: 999));
    store.fail = false;
    await history.flush();
    expect(history.failed, isFalse);
    expect(await store.isEnabled(), isFalse);
    expect((await read()).totals.total, 9);
  });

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
    'a rejected SQL clear preserves the setting, saved bytes and pending bytes',
    () async {
      await history.setEnabled(true);
      history.opened(row('old', up: 25));
      await history.flush();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute('''
        CREATE TRIGGER reject_clear BEFORE DELETE ON daily
        BEGIN
          SELECT RAISE(ABORT, 'blocked');
        END
      ''');
        history.changed({'old': (upload: 40, download: 5)});
        await history.clear();
        expect(history.failed, isTrue);
        expect(history.enabled, isTrue);
        expect(raw.select('SELECT enabled FROM settings').single['enabled'], 1);
        expect(raw.select('SELECT upload FROM daily').single['upload'], 25);
        raw.execute('DROP TRIGGER reject_clear');
      } finally {
        raw.close();
      }
      expect((await read()).totals.total, 45);
      expect(history.enabled, isTrue);
      await history.clear();
      expect((await read()).groups, isEmpty);
      expect(history.enabled, isTrue);
    },
  );

  test(
    'an unavailable path is retried without deleting unrelated files',
    () async {
      final blocked = await Directory(file.path).create();
      final untouched = await File('${file.path}/other').writeAsString('keep');
      await history.start();
      expect(history.failed, isTrue);
      await history.clear();
      expect(history.failed, isTrue);
      expect(await untouched.readAsString(), 'keep');
      await blocked.delete(recursive: true);
      await history.setEnabled(true);
      expect(history.enabled, isTrue);
      expect((await read()).groups, isEmpty);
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

  test(
    'clearing before startup preserves the persisted recording choice',
    () async {
      await history.setEnabled(true);
      history.opened(row('old', down: 35));
      await history.close();
      history = open();
      await history.clear();
      expect(history.enabled, isTrue);
      expect((await read()).groups, isEmpty);
      await history.close();
      history = open();
      await history.start();
      expect(history.enabled, isTrue);
      history.opened(row('new', up: 5));
      expect((await read()).totals.total, 5);
    },
  );

  test(
    'a replaced database can be reopened after the original failed to load',
    () async {
      await file.writeAsString('not a database');
      await history.start();
      expect(history.failed, isTrue);
      await file.delete();
      final replacement = open();
      await replacement.setEnabled(true);
      replacement.opened(row('saved', up: 7));
      await replacement.close();
      expect((await read()).totals.total, 7);
      expect(history.enabled, isTrue);
    },
  );
}
