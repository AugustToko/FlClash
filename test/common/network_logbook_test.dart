import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/network_logbook.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory directory;
  late File file;
  late DateTime now;
  late NetworkLogbook logbook;

  NetworkLogbook open() =>
      NetworkLogbook(file: () async => file, now: () => now);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('flclash_logbook_');
    file = File('${directory.path}/events.sqlite');
    now = DateTime.utc(2026, 12, 4, 8);
    logbook = open();
  });

  tearDown(() async {
    try {
      await logbook.reset();
    } finally {
      await directory.delete(recursive: true);
    }
  });

  test(
    'clear separates queued writes and equal-time ordering survives reopen',
    () async {
      logbook.start();
      logbook.record(NetworkLogEvent.configApplied, profileId: 1);
      final clearing = logbook.clear();
      logbook.record(NetworkLogEvent.coreDisconnected, profileId: 2);
      logbook.record(NetworkLogEvent.coreReconnected, profileId: 3);
      await clearing;
      final expected = [
        NetworkLogEvent.coreReconnected,
        NetworkLogEvent.coreDisconnected,
      ];
      expect((await logbook.read()).map((entry) => entry.kind), expected);

      final reopened = open()..start();
      try {
        final persisted = await reopened.read();
        expect(persisted.map((entry) => entry.kind), expected);
        expect(persisted.map((entry) => entry.profileId), [3, 2]);
        expect(persisted.every((entry) => entry.time == now), isTrue);
      } finally {
        await reopened.reset();
      }
    },
  );

  test(
    'startup deletes rows exactly seven days old before a view reads',
    () async {
      logbook.start();
      final first = now;
      logbook.record(NetworkLogEvent.profileUpdateFailed, profileId: 1);
      now = first.add(const Duration(days: 1));
      logbook.record(NetworkLogEvent.profileUpdated, profileId: 2);
      expect(await logbook.read(), hasLength(2));

      now = first.add(const Duration(days: 7));
      final reopened = open();
      try {
        final maintained = reopened.changes.first;
        reopened.start();
        await maintained;
        final raw = sqlite3.open(file.path);
        try {
          expect(
            raw.select('SELECT profile_id FROM events').single['profile_id'],
            2,
          );
        } finally {
          raw.close();
        }
        final retained = await reopened.read();
        expect(retained.single.kind, NetworkLogEvent.profileUpdated);
        expect(retained.single.time, first.add(const Duration(days: 1)));
      } finally {
        await reopened.reset();
      }
    },
  );

  test(
    'the 500-row cap applies across all profiles and removes rows on disk',
    () async {
      logbook.start();
      logbook.record(NetworkLogEvent.configApplied, profileId: 0);
      await logbook.read();
      final raw = sqlite3.open(file.path);
      try {
        raw.execute(
          '''
        WITH RECURSIVE sequence(value) AS (
          SELECT 1 UNION ALL SELECT value + 1 FROM sequence WHERE value < 502
        )
        INSERT INTO events (kind, time_us, profile_id)
        SELECT ?, ?, value FROM sequence
      ''',
          [NetworkLogEvent.configApplied.name, now.microsecondsSinceEpoch],
        );

        final retained = await logbook.read();
        expect(retained, hasLength(500));
        expect(retained.first.profileId, 502);
        expect(retained.last.profileId, 3);
        expect(raw.select('SELECT COUNT(*) AS n FROM events').single['n'], 500);
      } finally {
        raw.close();
      }
    },
  );

  test('only connectivity events persist Wi-Fi and VPN state', () async {
    logbook.start();
    logbook.record(
      NetworkLogEvent.profileUpdated,
      profileId: 7,
      wifi: true,
      vpn: true,
    );
    logbook.record(NetworkLogEvent.networkChanged, wifi: true, vpn: false);
    logbook.record(NetworkLogEvent.networkChanged, wifi: false);

    final entries = await logbook.read();
    expect(entries.map((entry) => (entry.wifi, entry.vpn)), [
      (false, null),
      (true, false),
      (null, null),
    ]);
    final raw = sqlite3.open(file.path);
    try {
      expect(
        raw
            .select('PRAGMA table_info(events)')
            .map((row) => row['name'])
            .toSet(),
        {'id', 'kind', 'time_us', 'profile_id', 'wifi', 'vpn'},
      );
      final rows = raw.select('SELECT kind, wifi, vpn FROM events ORDER BY id');
      expect(rows.map((row) => (row['kind'], row['wifi'], row['vpn'])), [
        ('profileUpdated', null, null),
        ('networkChanged', 1, 0),
        ('networkChanged', 0, null),
      ]);
    } finally {
      raw.close();
    }
  });

  test('reset drains writes and closes even with a paused listener', () async {
    final done = Completer<void>();
    var changes = 0;
    final subscription = logbook.changes.listen(
      (_) => changes++,
      onDone: done.complete,
    )..pause();
    addTearDown(subscription.cancel);
    logbook.start();
    logbook.record(NetworkLogEvent.coreDisconnected);
    await logbook.clear();
    logbook.record(NetworkLogEvent.coreReconnected);
    final resetting = logbook.reset();
    expect(logbook.reset(), same(resetting));
    await resetting.timeout(const Duration(seconds: 5));
    expect(await logbook.read(), isEmpty);
    expect(done.isCompleted, isFalse);
    subscription.resume();
    await done.future.timeout(const Duration(seconds: 5));
    expect(changes, 4);

    await file.writeAsString('replacement');
    await logbook.clear();
    await logbook.reset();
    expect(await file.readAsString(), 'replacement');
  });

  test(
    'a failed reset closes the stream but permits a deletion retry',
    () async {
      var unavailable = true;
      final book = NetworkLogbook(
        file: () async {
          if (unavailable) throw const FileSystemException('unavailable');
          return file;
        },
      );
      await file.writeAsString('damaged');
      final done = book.changes.drain<void>();
      await expectLater(book.reset(), throwsA(isA<FileSystemException>()));
      await done.timeout(const Duration(seconds: 5));
      expect(await file.exists(), isTrue);
      unavailable = false;
      await book.reset();
      expect(await file.exists(), isFalse);
    },
  );

  test('clear removes a corrupt store and reset rejects late writes', () async {
    logbook.record(NetworkLogEvent.configApplied);
    expect(await logbook.read(), isEmpty);
    expect(await file.exists(), isFalse);
    logbook.start();
    await logbook.read();
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      await File('${file.path}$suffix').writeAsString('damaged');
    }

    await logbook.clear();
    expect(await directory.list().toList(), isEmpty);
    logbook.record(NetworkLogEvent.configApplyUnconfirmed);
    expect(
      (await logbook.read()).single.kind,
      NetworkLogEvent.configApplyUnconfirmed,
    );

    logbook.record(NetworkLogEvent.profileUpdated);
    final resetting = logbook.reset();
    logbook.record(NetworkLogEvent.coreDisconnected);
    logbook.start();
    logbook.record(NetworkLogEvent.configApplied);
    await resetting;
    expect(await logbook.read(), isEmpty);
    expect(await directory.list().toList(), isEmpty);
  });
}
