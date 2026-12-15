import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';

enum NetworkLogEvent {
  configApplied,
  configApplyFailed,
  configApplyUnconfirmed,
  coreDisconnected,
  coreReconnected,
  networkChanged,
  profileUpdated,
  profileUpdateFailed,
  startupSkippedAutoSetup,
  startupDeselectedProfile,
}

final class NetworkLogEntry {
  const NetworkLogEntry({
    required this.kind,
    required this.time,
    this.profileId,
    this.wifi,
    this.vpn,
  });

  final NetworkLogEvent kind;
  final DateTime time;
  final int? profileId;
  final bool? wifi;
  final bool? vpn;
}

final class _LogbookDatabase extends GeneratedDatabase {
  _LogbookDatabase(File file) : super(NativeDatabase.createInBackground(file));

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => customStatement('''
      CREATE TABLE events (
        id INTEGER PRIMARY KEY,
        kind TEXT NOT NULL,
        time_us INTEGER NOT NULL,
        profile_id INTEGER,
        wifi INTEGER CHECK (wifi IN (0, 1)),
        vpn INTEGER CHECK (vpn IN (0, 1)),
        CHECK (kind = 'networkChanged' OR (wifi IS NULL AND vpn IS NULL))
      )
    '''),
  );

  Future<void> prune(DateTime now) {
    return customStatement(
      '''
      DELETE FROM events
      WHERE time_us <= ? OR id NOT IN (
        SELECT id FROM events ORDER BY time_us DESC, id DESC LIMIT ?
      )
    ''',
      [
        now.subtract(NetworkLogbook.retention).microsecondsSinceEpoch,
        NetworkLogbook.maxEntries,
      ],
    );
  }

  Future<DateTime?> oldest() async {
    final row = await customSelect(
      'SELECT MIN(time_us) AS oldest FROM events',
    ).getSingle();
    final value = row.readNullable<int>('oldest');
    return value == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(value, isUtc: true);
  }
}

final class NetworkLogbook {
  NetworkLogbook({
    required Future<File> Function() file,
    DateTime Function()? now,
  }) : _file = file,
       _now = now ?? DateTime.now;

  static const retention = Duration(days: 7);
  static const maxEntries = 500;

  final Future<File> Function() _file;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast();
  Future<void> _tail = Future<void>.value();
  Future<void>? _reset;
  Timer? _expiry;
  bool _started = false;
  bool _closed = false;

  Stream<void> get changes => _changes.stream;

  void start() {
    if (_started || _closed) {
      return;
    }
    _started = true;
    _persist();
  }

  Future<T> _enqueue<T>(Future<T> Function(File file) action) {
    final operation = _tail.then<T>((_) async => action(await _file()));
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return operation;
  }

  Future<T> _transaction<T>(
    File file,
    Future<T> Function(_LogbookDatabase db) action,
  ) async {
    final db = _LogbookDatabase(file);
    try {
      return await db.transaction(() => action(db));
    } finally {
      await db.close();
    }
  }

  void record(NetworkLogEvent kind, {int? profileId, bool? wifi, bool? vpn}) {
    if (!_started || _closed) {
      return;
    }
    final networkChanged = kind == NetworkLogEvent.networkChanged;
    final entry = NetworkLogEntry(
      kind: kind,
      time: _now(),
      profileId: profileId,
      wifi: networkChanged ? wifi : null,
      vpn: networkChanged ? vpn : null,
    );
    _persist(entry);
  }

  void _persist([NetworkLogEntry? entry]) {
    if (_closed) {
      return;
    }
    unawaited(
      _enqueue<void>((file) async {
        if (entry == null && !await file.exists()) {
          _scheduleExpiry(null);
          return;
        }
        final oldest = await _transaction(file, (db) async {
          if (entry != null) {
            await db.customStatement(
              'INSERT INTO events (kind, time_us, profile_id, wifi, vpn) '
              'VALUES (?, ?, ?, ?, ?)',
              [
                entry.kind.name,
                entry.time.microsecondsSinceEpoch,
                entry.profileId,
                entry.wifi?.toSql(),
                entry.vpn?.toSql(),
              ],
            );
          }
          await db.prune(_now());
          return db.oldest();
        });
        _scheduleExpiry(oldest);
        _changes.add(null);
      }).catchError((Object _) {
        commonPrint.log(
          'Network logbook write failed',
          logLevel: LogLevel.warning,
        );
      }),
    );
  }

  void _scheduleExpiry(DateTime? oldest) {
    _expiry?.cancel();
    _expiry = null;
    if (!_started || _closed || oldest == null) {
      return;
    }
    final delay = oldest.add(retention).difference(_now());
    _expiry = Timer(delay, () => _persist());
  }

  Future<List<NetworkLogEntry>> read() => _enqueue((file) async {
    if (!await file.exists()) {
      _scheduleExpiry(null);
      return const <NetworkLogEntry>[];
    }
    final (entries, oldest) = await _transaction(file, (db) async {
      await db.prune(_now());
      final rows = await db.customSelect('''
        SELECT kind, time_us, profile_id, wifi, vpn FROM events
        ORDER BY time_us DESC, id DESC
      ''').get();
      final kinds = NetworkLogEvent.values.asNameMap();
      final entries = List<NetworkLogEntry>.unmodifiable([
        for (final row in rows)
          if (kinds[row.read<String>('kind')] case final kind?)
            NetworkLogEntry(
              kind: kind,
              time: DateTime.fromMicrosecondsSinceEpoch(
                row.read<int>('time_us'),
                isUtc: true,
              ),
              profileId: row.readNullable<int>('profile_id'),
              wifi: row.readNullable<bool>('wifi'),
              vpn: row.readNullable<bool>('vpn'),
            ),
      ]);
      return (entries, await db.oldest());
    });
    _scheduleExpiry(oldest);
    return entries;
  });

  Future<void> clear() => _reset ?? _enqueue(_erase);

  Future<void> _erase(File file) async {
    _scheduleExpiry(null);
    for (final suffix in const ['-journal', '-wal', '-shm', '']) {
      final target = File('${file.path}$suffix');
      try {
        await target.delete();
      } on PathNotFoundException {
        continue;
      }
    }
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> reset() {
    _closed = true;
    _scheduleExpiry(null);
    return _reset ??= _eraseAndClose();
  }

  Future<void> _eraseAndClose() async {
    try {
      await _enqueue(_erase);
    } catch (_) {
      _reset = null;
      rethrow;
    } finally {
      // A paused subscriber must not block the rest of an app data reset.
      unawaited(_changes.close());
    }
  }
}

extension on bool {
  int toSql() => this ? 1 : 0;
}

final networkLogbook = NetworkLogbook(
  file: () async => File(await AppPath.networkLogbookPath),
);
