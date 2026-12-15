import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:drift/native.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/traffic_history.dart';

class TrafficHistoryStorage extends GeneratedDatabase {
  TrafficHistoryStorage(super.executor);

  TrafficHistoryStorage.file(File file)
    : super(NativeDatabase.createInBackground(file));

  static Future<TrafficHistoryStorage?> existing(File file) async {
    final type = await FileSystemEntity.type(file.path);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file) {
      throw const FileSystemException('Expected a traffic history file');
    }
    return TrafficHistoryStorage.file(file);
  }

  static bool isDamaged(Object error) {
    while (error is DriftRemoteException) {
      error = error.remoteCause;
    }
    const sqliteCorrupt = 11;
    const sqliteNotADatabase = 26;
    return error is SqliteException &&
        (error.resultCode == sqliteCorrupt ||
            error.resultCode == sqliteNotADatabase);
  }

  static Future<void> erase(File file) async {
    for (final suffix in const ['-journal', '-wal', '-shm', '']) {
      try {
        await File('${file.path}$suffix').delete();
      } on PathNotFoundException {
        continue;
      }
    }
  }

  @override
  int get schemaVersion => 2;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => transaction(() async {
      await customStatement('''
        CREATE TABLE settings (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          enabled INTEGER NOT NULL CHECK (enabled IN (0, 1))
        )
      ''');
      await _createDaily();
      await _boundDailyGroups();
    }),
    onUpgrade: (_, from, to) => transaction(() async {
      if (from != 1 || to != 2) {
        throw StateError('Unsupported traffic history version: $from');
      }
      final columns = await customSelect('PRAGMA table_info(daily)').get();
      if (columns.any((row) => row.read<String>('name') == 'sourceIP')) return;
      await customStatement('DROP TRIGGER IF EXISTS bound_daily_groups');
      await customStatement('ALTER TABLE daily RENAME TO previous_daily');
      await _createDaily();
      await customStatement('''
        INSERT INTO daily (day, host, policy, process, sourceIP, overflow, upload, download)
        SELECT day, host, policy, process, '', overflow, upload, download FROM previous_daily
      ''');
      await customStatement('DROP TABLE previous_daily');
      await _boundDailyGroups();
    }),
    beforeOpen: (_) => customStatement('PRAGMA secure_delete = ON'),
  );

  Future<void> _createDaily() => customStatement('''
    CREATE TABLE daily (
      day INTEGER NOT NULL,
      host TEXT NOT NULL,
      policy TEXT NOT NULL,
      process TEXT NOT NULL,
      sourceIP TEXT NOT NULL,
      overflow INTEGER NOT NULL CHECK (overflow IN (0, 1)),
      upload INTEGER NOT NULL CHECK (upload >= 0),
      download INTEGER NOT NULL CHECK (download >= 0),
      PRIMARY KEY (day, overflow, host, policy, process, sourceIP)
    ) WITHOUT ROWID
  ''');

  Future<void> _boundDailyGroups() => customStatement('''
    CREATE TRIGGER bound_daily_groups AFTER INSERT ON daily
    WHEN NEW.overflow = 0 AND
      (SELECT COUNT(*) FROM daily WHERE day = NEW.day AND overflow = 0) > $historyGroupLimit
    BEGIN
      INSERT INTO daily VALUES (NEW.day, '', '', '', '', 1, NEW.upload, NEW.download)
      ON CONFLICT DO UPDATE SET
        upload = upload + excluded.upload,
        download = download + excluded.download;
      DELETE FROM daily WHERE day = NEW.day AND overflow = 0
        AND host = NEW.host AND policy = NEW.policy AND process = NEW.process
        AND sourceIP = NEW.sourceIP;
    END
  ''');

  Future<bool> isEnabled() async =>
      (await customSelect(
        'SELECT enabled FROM settings',
      ).getSingleOrNull())?.read<bool>('enabled') ??
      false;

  Future<void> setEnabled(bool enabled) => customStatement(
    'INSERT OR REPLACE INTO settings (id, enabled) VALUES (1, ?)',
    [enabled ? 1 : 0],
  );

  Future<void> clear() => customStatement('DELETE FROM daily');

  Future<Set<TrafficKey>> namedGroups(int day) async {
    final rows = await customSelect(
      'SELECT host, policy, process, sourceIP FROM daily WHERE day = ? AND overflow = 0',
      variables: [Variable.withInt(day)],
    ).get();
    return {
      for (final row in rows)
        (
          host: row.read<String>('host'),
          policy: row.read<String>('policy'),
          process: row.read<String>('process'),
          sourceIP: row.read<String>('sourceIP'),
        ),
    };
  }

  Future<void> prune(DateTime now) {
    final (:start, :end) = trafficRetention(now);
    return customStatement('DELETE FROM daily WHERE day < ? OR day > ?', [
      start,
      end,
    ]);
  }

  Future<void> append(TrafficByDay changes, DateTime now) =>
      transaction(() async {
        final (:start, :end) = trafficRetention(now);
        await batch((batch) {
          for (final MapEntry(key: day, value: groups) in changes.entries) {
            if (day < start || day > end) continue;
            for (final MapEntry(key: key, value: value) in groups.entries) {
              batch.customStatement(
                '''
                INSERT INTO daily VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT DO UPDATE SET
                  upload = upload + excluded.upload,
                  download = download + excluded.download
                ''',
                [
                  day,
                  key?.host ?? '',
                  key?.policy ?? '',
                  key?.process ?? '',
                  key?.sourceIP ?? '',
                  key == null ? 1 : 0,
                  value.upload,
                  value.download,
                ],
              );
            }
          }
        });
        await prune(now);
      });

  Future<TrafficReport> report(
    DateTime now,
    TrafficPeriod period,
    TrafficDimension dimension,
    TrafficMetric order,
    Map<TrafficDimension, String> filters,
  ) async {
    final (:start, :end) = period.range(now);
    final variables = <Variable>[
      Variable.withInt(start),
      Variable.withInt(end),
      for (final value in filters.values) Variable.withString(value),
    ];
    final where = [
      'day BETWEEN ? AND ?',
      for (final field in filters.keys) '${field.name} = ?',
    ].join(' AND ');
    final named = '$where AND overflow = 0';
    const sums = 'SUM(upload) AS up, SUM(download) AS down';
    final totals = await customSelect(
      'SELECT $sums FROM daily WHERE ${filters.isEmpty ? where : named}',
      variables: variables,
    ).getSingle();
    final all = TrafficTotals(
      upload: totals.readNullable<int>('up') ?? 0,
      download: totals.readNullable<int>('down') ?? 0,
    );
    final sort = switch (order) {
      TrafficMetric.total => 'up + down',
      TrafficMetric.upload => 'up',
      TrafficMetric.download => 'down',
      TrafficMetric.connections => throw ArgumentError.value(order),
    };
    final rows = await customSelect('''
      SELECT ${dimension.name} AS label, $sums
      FROM daily WHERE $named
      GROUP BY ${dimension.name}
      ORDER BY $sort DESC, label
      LIMIT $historyGroupLimit
      ''', variables: variables).get();
    final groups = <TrafficBreakdown>[];
    var otherUp = all.upload;
    var otherDown = all.download;
    for (final row in rows) {
      final totals = TrafficTotals(
        upload: row.read<int>('up'),
        download: row.read<int>('down'),
      );
      groups.add((key: row.read<String>('label'), totals: totals));
      otherUp -= totals.upload;
      otherDown -= totals.download;
    }
    if (otherUp > 0 || otherDown > 0) {
      groups.add((
        key: null,
        totals: TrafficTotals(upload: otherUp, download: otherDown),
      ));
    }
    return TrafficReport(
      time: now,
      totals: all,
      groups: List.unmodifiable(groups),
    );
  }
}
