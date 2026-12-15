import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/models/traffic_history.dart';
import 'package:flutter/foundation.dart';

import 'path.dart';
import 'traffic_history_storage.dart';

final trafficHistory = TrafficHistory(
  file: () async => File(await AppPath.trafficHistoryPath),
);

final class _Cursor {
  _Cursor(TrackerInfo? request, int upload, int download)
    : start = request?.start,
      upload = max(0, upload),
      download = max(0, download),
      key = trafficKeyOf(request);

  DateTime? start;
  DateTime? firstReceipt;
  TrafficKey? key;
  int upload;
  int download;
  bool closed = false;
}

class TrafficHistory extends ChangeNotifier {
  TrafficHistory({
    required Future<File> Function() file,
    DateTime Function()? now,
  }) : _file = file,
       _now = now ?? DateTime.now;

  @visibleForTesting
  TrafficHistory.withStorage(this._storage, {required DateTime Function() now})
    : _file = null,
      _now = now;

  final Future<File> Function()? _file;
  final DateTime Function() _now;
  final _cursors = <String, _Cursor>{};
  TrafficByDay _pending = {};
  TrafficHistoryStorage? _storage;
  Future<void>? _tail;
  Timer? _flushTimer;
  Timer? _expiry;
  DateTime? _since;
  DateTime? _evictedThrough;
  bool _loaded = false;
  bool _enabled = false;
  bool _available = true;
  bool _failed = false;
  bool _closed = false;

  bool get enabled => _enabled;
  bool get failed => _failed;
  bool get _recording => _loaded && _enabled && _available && !_closed;

  @visibleForTesting
  int get cursorCount => _cursors.length;

  Future<T?> _queue<T>(Future<T> Function() action) {
    if (_closed) return Future.value();
    final operation = (_tail ?? Future<void>.value()).then<T?>((_) async {
      try {
        final value = await action();
        _setFailed(false);
        return value;
      } catch (_) {
        _setFailed(true);
        return null;
      }
    });
    late final Future<void> tail;
    tail = operation.then<void>((_) {
      if (identical(_tail, tail)) _tail = null;
    });
    _tail = tail;
    return operation;
  }

  void _setFailed(bool value) {
    if (_failed == value) return;
    _failed = value;
    notifyListeners();
  }

  Future<void> start() => _queue<void>(_load);

  Future<void> _load() async {
    if (_loaded) return;
    if (_storage == null) {
      final file = await _file!();
      if (await file.exists()) _storage = TrafficHistoryStorage.file(file);
    }
    final db = _storage;
    if (db != null) {
      final active = await db.isEnabled();
      await db.prune(_now());
      _enabled = active;
      _scheduleExpiry();
    }
    _loaded = true;
    _resetBaselines();
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    if (_closed || _storage == null) return;
    final now = _now();
    final next = now.isUtc
        ? DateTime.utc(now.year, now.month + 1)
        : DateTime(now.year, now.month + 1);
    _expiry = Timer(next.difference(now), () {
      unawaited(
        _queue<void>(() async {
          _scheduleExpiry();
          await _storage?.prune(_now());
        }),
      );
    });
  }

  void _resetBaselines() {
    _cursors.clear();
    _since = _now();
    _evictedThrough = null;
  }

  void setAvailable(bool available) {
    if (available == _available) return;
    _available = available;
    _resetBaselines();
    if (!available) unawaited(flush());
  }

  Future<void> setEnabled(
    bool value, {
    Iterable<TrackerInfo> baseline = const [],
  }) => _queue<void>(() async {
    await _load();
    if (_enabled == value) return;
    final db = _storage ??= TrafficHistoryStorage.file(await _file!());
    await db.setEnabled(value);
    _enabled = value;
    _resetBaselines();
    _scheduleExpiry();
    if (value && _available) {
      for (final info in baseline) {
        if (info.isActive && info.id.isNotEmpty && info.id.length <= 128) {
          _remember(info.id, _Cursor(info, info.upload, info.download));
        }
      }
    } else {
      await _drain();
    }
  });

  void _remember(String id, _Cursor cursor) {
    if (_cursors.length >= historyCursorLimit && !_cursors.containsKey(id)) {
      final retired = _cursors.remove(_cursors.keys.first)!;
      final start = retired.start ?? retired.firstReceipt!;
      if ((retired.upload > 0 || retired.download > 0) &&
          (_evictedThrough == null || start.isAfter(_evictedThrough!))) {
        _evictedThrough = start;
      }
    }
    _cursors[id] = cursor;
  }

  // A delayed opening may replay a retired ID. Use its start, not the clock
  // at eviction, so newer requests in the same batch keep their first bytes.
  bool _fresh(DateTime? start) =>
      start != null &&
      !start.isBefore(_since!) &&
      (_evictedThrough == null || start.isAfter(_evictedThrough!));

  void opened(TrackerInfo request) {
    if (!_recording || request.id.isEmpty || request.id.length > 128) return;
    final old = _cursors[request.id];
    if (old != null) {
      if (old.start == null) {
        old.start = request.start;
        old.key = trafficKeyOf(request);
        return;
      }
      if (!request.start.isAfter(old.start!)) return;
      _cursors.remove(request.id);
    }
    final cursor = _Cursor(request, request.upload, request.download)
      ..closed = !request.isActive;
    if (_fresh(request.start)) {
      _add(trafficDate(_now()), cursor.key, request.upload, request.download);
      _scheduleFlush();
    }
    _remember(request.id, cursor);
  }

  void changed(
    Map<String, RequestTraffic> changes, {
    TrackerInfo? Function(String id)? lookup,
  }) {
    if (!_recording) return;
    final now = _now();
    final day = trafficDate(now);
    for (final MapEntry(key: id, value: sample) in changes.entries) {
      if (id.isEmpty || id.length > 128) continue;
      final cursor = _cursors.remove(id);
      if (cursor == null) {
        final first = _Cursor(lookup?.call(id), sample.upload, sample.download);
        if (first.start == null) first.firstReceipt = now;
        if (_fresh(first.start)) {
          _add(day, first.key, first.upload, first.download);
        }
        _remember(id, first);
        continue;
      }
      _cursors[id] = cursor;
      if (cursor.closed) continue;
      if (cursor.start == null && lookup != null) {
        final info = lookup(id);
        if (info != null) {
          cursor.start = info.start;
          cursor.key = trafficKeyOf(info);
        }
      }
      // Within one connection a lower cumulative reading can be an old report.
      final up = max(sample.upload, cursor.upload);
      final down = max(sample.download, cursor.download);
      _add(day, cursor.key, up - cursor.upload, down - cursor.download);
      cursor.upload = up;
      cursor.download = down;
    }
    _scheduleFlush();
  }

  void closed(Iterable<String> ids) {
    if (!_recording) return;
    for (final id in ids) {
      _cursors[id]?.closed = true;
    }
  }

  void _add(int day, TrafficKey? key, int upload, int download) {
    if (upload <= 0 && download <= 0) return;
    if (_pending.isNotEmpty && !_pending.containsKey(day)) {
      final now = _now();
      final floor = previousMonthStart(now);
      final today = trafficDate(now);
      _pending.removeWhere((day, _) => day < floor || day > today);
    }
    final groups = _pending[day] ??= {};
    final named = groups.length - (groups.containsKey(null) ? 1 : 0);
    if (named >= historyGroupLimit && !groups.containsKey(key)) {
      key = null;
    }
    final old = groups[key];
    groups[key] = (
      upload: (old?.upload ?? 0) + max(upload, 0),
      download: (old?.download ?? 0) + max(download, 0),
    );
  }

  void _scheduleFlush() {
    if (_pending.isEmpty || _closed || !_enabled) return;
    _flushTimer ??= Timer(Duration(seconds: _failed ? 60 : 15), () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  Future<void> flush() =>
      _pending.isEmpty ? _tail ?? Future<void>.value() : _queue<void>(_drain);

  Future<void> flushForExit() =>
      flush().timeout(const Duration(milliseconds: 250), onTimeout: () {});

  Future<void> _drain() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) return;
    final changes = _pending;
    _pending = {};
    try {
      await _storage!.append(changes, _now());
    } catch (_) {
      final now = _now();
      final floor = previousMonthStart(now);
      for (final MapEntry(key: day, value: groups) in changes.entries) {
        if (day < floor || day > trafficDate(now)) continue;
        for (final MapEntry(:key, :value) in groups.entries) {
          _add(day, key, value.upload, value.download);
        }
      }
      _scheduleFlush();
      rethrow;
    }
  }

  Future<TrafficReport?> read({
    TrafficPeriod period = TrafficPeriod.today,
    TrafficDimension dimension = TrafficDimension.host,
    TrafficMetric order = TrafficMetric.total,
    Map<TrafficDimension, String> filters = const {},
  }) => _queue<TrafficReport>(() async {
    await _load();
    await _drain();
    final now = _now();
    final db = _storage;
    if (db == null) {
      return TrafficReport(
        time: now,
        totals: const TrafficTotals(upload: 0, download: 0),
        groups: const [],
      );
    }
    await db.prune(now);
    return db.report(now, period, dimension, order, filters);
  });

  Future<void> clear() => _queue<void>(() async {
    _discard();
    final wasEnabled = _enabled;
    _loaded = false;
    _enabled = false;
    if (_file == null) {
      await _storage!.clear();
    } else {
      await _eraseFile();
      if (wasEnabled) {
        _storage = TrafficHistoryStorage.file(await _file());
        await _storage!.setEnabled(true);
      }
    }
    _enabled = wasEnabled;
    _loaded = true;
    _scheduleExpiry();
  });

  void _discard() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _expiry?.cancel();
    _expiry = null;
    _pending.clear();
    _resetBaselines();
  }

  Future<void> _eraseFile() async {
    try {
      await _storage?.close();
    } catch (_) {
      // An unreadable database can fail to close and still needs removing.
    }
    _storage = null;
    final file = await _file!();
    for (final suffix in ['-journal', '-wal', '-shm', '']) {
      try {
        await File('${file.path}$suffix').delete();
      } on PathNotFoundException {
        continue;
      }
    }
  }

  Future<void> close({bool erase = false}) async {
    _closed = true;
    await _tail;
    try {
      if (!erase) await _drain();
    } finally {
      _discard();
      if (erase && _file != null) {
        await _eraseFile();
      } else {
        await _storage?.close();
      }
      _enabled = false;
    }
  }
}
