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
  _Cursor(TrackerInfo? request, int upload, int download, DateTime received)
    : start = request?.start,
      firstReceipt = received,
      upload = max(0, upload),
      download = max(0, download),
      key = trafficKeyOf(request);

  DateTime? start;
  final DateTime firstReceipt;
  TrafficKey? key;
  int upload;
  int download;
  bool closed = false;

  DateTime get startedBy => start ?? firstReceipt;

  void describe(TrackerInfo info) {
    if (start == null) {
      start = info.start;
      key = trafficKeyOf(info);
      return;
    }
    final known = key;
    if (known == null) return;
    final policy = info.ruleMatch == null
        ? known.policy
        : TrafficDimension.policy.keyOf(info);
    final sourceIP = known.sourceIP.isEmpty
        ? TrafficDimension.sourceIP.keyOf(info)
        : known.sourceIP;
    if (policy == known.policy && sourceIP == known.sourceIP) return;
    key = policy.length > historyKeyLimit || sourceIP.length > historyKeyLimit
        ? null
        : (
            host: known.host,
            policy: policy,
            process: known.process,
            sourceIP: sourceIP,
          );
  }

  RequestTraffic advance(int up, int down) {
    // Each counter can arrive late independently of the other.
    final delta = (
      upload: max(up, upload) - upload,
      download: max(down, download) - download,
    );
    upload += delta.upload;
    download += delta.download;
    return delta;
  }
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
  final _named = <int, Set<TrafficKey>>{};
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
  int _availabilityRevision = 0;
  int _disabling = 0;
  bool _failed = false;
  bool _closed = false;

  bool get enabled => _enabled;
  bool get failed => _failed;
  bool get _recording =>
      _loaded && _enabled && _available && !_closed && _disabling == 0;

  @visibleForTesting
  int get cursorCount => _cursors.length;

  Future<T?> _queue<T>(Future<T> Function() action) {
    if (_closed) return Future.value();
    final operation = (_tail ?? Future<void>.value()).then<T?>((_) async {
      final before = (_enabled, _failed);
      try {
        final value = await action();
        _failed = false;
        return value;
      } catch (_) {
        _failed = true;
        return null;
      } finally {
        if (before != (_enabled, _failed)) notifyListeners();
      }
    });
    late final Future<void> tail;
    tail = operation.then<void>((_) {
      if (identical(_tail, tail)) _tail = null;
    });
    _tail = tail;
    return operation;
  }

  Future<void> start() => _loaded ? Future.value() : _queue<void>(_load);

  Future<void> _load() async {
    if (_loaded) return;
    final db = _storage ??= await TrafficHistoryStorage.existing(
      await _file!(),
    );
    if (db != null) {
      try {
        final active = await db.isEnabled();
        final now = _now();
        await db.prune(now);
        if (active) await _restoreGroups(db, trafficDate(now));
        _enabled = active;
        _scheduleExpiry();
      } catch (_) {
        // Drift remembers a failed migration on the connection.
        if (_file != null) await _closeFile();
        rethrow;
      }
    }
    _loaded = true;
    _resetBaselines();
  }

  Future<void> _restoreGroups(TrafficHistoryStorage db, int day) async {
    if (_named.containsKey(day)) return;
    final known = await db.namedGroups(day);
    _named[day] = known;
  }

  Duration get untilTomorrow => _untilMidnight();

  Duration _untilMidnight({bool nextMonth = false}) {
    final now = _now();
    final midnight = now.isUtc ? DateTime.utc : DateTime.new;
    final next = nextMonth
        ? midnight(now.year, now.month + 1)
        : midnight(now.year, now.month, now.day + 1);
    return next.difference(now);
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    if (_closed || _storage == null) return;
    _expiry = Timer(_untilMidnight(nextMonth: true), () {
      unawaited(
        _queue<void>(() async {
          _scheduleExpiry();
          final now = _now();
          _expire(now);
          await _storage?.prune(now);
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
    if (_closed || available == _available) return;
    _available = available;
    _availabilityRevision++;
    _resetBaselines();
    if (!available) unawaited(flush());
  }

  Future<void> setEnabled(
    bool value, {
    Iterable<TrackerInfo> baseline = const [],
  }) {
    if (_closed) return Future.value();
    final revision = _availabilityRevision;
    if (!value) _disabling++;
    return _queue<void>(() async {
      try {
        await _load();
        if (_enabled == value) return;
        await _saveSetting(value);
        _enabled = value;
        _resetBaselines();
        _scheduleExpiry();
        if (!value) {
          await _drain();
          _named.clear();
        } else if (_available && revision == _availabilityRevision) {
          for (final info in baseline) {
            if (info.isActive && _validId(info.id)) {
              _remember(
                info.id,
                _Cursor(info, info.upload, info.download, _since!),
              );
            }
          }
        }
      } finally {
        if (!value) {
          _disabling--;
          if (_enabled) _resetBaselines();
        }
      }
    });
  }

  Future<void> _saveSetting(bool value) async {
    final creating = _storage == null;
    try {
      final db = _storage ??= TrafficHistoryStorage.file(await _file!());
      if (value) await _restoreGroups(db, trafficDate(_now()));
      await db.setEnabled(value);
    } catch (_) {
      if (creating) {
        await _closeFile();
        _loaded = false;
      }
      rethrow;
    }
  }

  static bool _validId(String id) => id.isNotEmpty && id.length <= 128;

  void _remember(String id, _Cursor cursor) {
    if (_cursors.length >= historyCursorLimit && !_cursors.containsKey(id)) {
      final retired = _cursors.remove(_cursors.keys.first)!;
      final start = retired.startedBy;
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
    if (!_recording || !_validId(request.id)) return;
    final now = _now();
    _observe(
      request.id,
      (upload: request.upload, download: request.download),
      now,
      trafficDate(now),
      opening: request,
    );
    _scheduleFlush();
  }

  void changed(
    Map<String, RequestTraffic> changes, {
    TrackerInfo? Function(String id)? lookup,
  }) {
    if (!_recording) return;
    final now = _now();
    final day = trafficDate(now);
    for (final MapEntry(key: id, value: sample) in changes.entries) {
      if (!_validId(id)) continue;
      _observe(id, sample, now, day, lookup: lookup);
    }
    _scheduleFlush();
  }

  void _observe(
    String id,
    RequestTraffic sample,
    DateTime now,
    int day, {
    TrackerInfo? opening,
    TrackerInfo? Function(String id)? lookup,
  }) {
    final cursor = _cursors.remove(id);
    final needsInfo =
        cursor == null ||
        cursor.start == null ||
        cursor.closed ||
        sample.upload < cursor.upload ||
        sample.download < cursor.download;
    final info = opening ?? (needsInfo ? lookup?.call(id) : null);
    if (cursor == null ||
        info != null && info.start.isAfter(cursor.startedBy)) {
      final first = _Cursor(info, sample.upload, sample.download, now)
        ..closed = opening != null && !opening.isActive;
      if (_fresh(first.start)) {
        _add(day, first.key, first.upload, first.download);
      }
      _remember(id, first);
      return;
    }
    _cursors[id] = cursor;
    if (cursor.closed) return;
    if (info != null) {
      final start = cursor.start;
      if (start != null && info.start.isBefore(start)) return;
      cursor.describe(info);
      if (opening != null) cursor.closed = !opening.isActive;
    }
    final delta = cursor.advance(sample.upload, sample.download);
    _add(day, cursor.key, delta.upload, delta.download);
  }

  void closed(Iterable<String> ids) {
    if (!_recording) return;
    for (final id in ids) {
      _cursors[id]?.closed = true;
    }
  }

  void _expire(DateTime now) {
    final (:start, :end) = trafficRetention(now);
    _pending.removeWhere((day, _) => day < start || day > end);
    _named.removeWhere((day, _) => day < start || day > end);
  }

  void _add(int day, TrafficKey? key, int upload, int download) {
    if (upload <= 0 && download <= 0) return;
    if (_pending.isNotEmpty && !_pending.containsKey(day)) {
      _expire(_now());
    }
    final groups = _pending[day] ??= {};
    if (key != null) {
      final names = _named[day] ??= groups.keys.nonNulls.toSet();
      if (names.length < historyGroupLimit) {
        names.add(key);
      } else if (!names.contains(key)) {
        key = null;
      }
    }
    final old = groups[key];
    groups[key] = (
      upload: (old?.upload ?? 0) + upload,
      download: (old?.download ?? 0) + download,
    );
  }

  void _scheduleFlush({bool retry = false}) {
    if (_pending.isEmpty || _closed) return;
    _flushTimer ??= Timer(Duration(seconds: retry ? 60 : 15), () {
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
      if (!_loaded) await _load();
      final db = _storage;
      if (db == null) {
        _loaded = false;
        throw const FileSystemException('Traffic history is unavailable');
      }
      await db.append(changes, _now());
    } catch (_) {
      final received = _pending;
      _pending = changes;
      for (final MapEntry(key: day, value: groups) in received.entries) {
        if (!_pending.containsKey(day)) {
          _pending[day] = groups;
          continue;
        }
        for (final MapEntry(:key, :value) in groups.entries) {
          _add(day, key, value.upload, value.download);
        }
      }
      _expire(_now());
      _scheduleFlush(retry: true);
      rethrow;
    }
    final day = trafficDate(_now());
    _named.removeWhere((key, _) => key != day && !_pending.containsKey(key));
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
    _stop();
    final file = _file;
    if (file != null) {
      await _closeFile();
      _storage = await TrafficHistoryStorage.existing(await file());
    }
    try {
      await _storage?.clear();
    } catch (error) {
      if (file == null || !TrafficHistoryStorage.isDamaged(error)) {
        await _load();
        _scheduleFlush();
        rethrow;
      }
      await _eraseFile();
    }
    _pending.clear();
    _named.clear();
    await _load();
  });

  void _stop() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _expiry?.cancel();
    _expiry = null;
    _loaded = false;
    _enabled = false;
    _availabilityRevision++;
    _resetBaselines();
  }

  Future<void> _closeFile() async {
    try {
      await _storage?.close();
    } catch (_) {
      // An unreadable database can fail to close and still needs removing.
    }
    _storage = null;
  }

  Future<void> _eraseFile() async {
    await _closeFile();
    await TrafficHistoryStorage.erase(await _file!());
  }

  Future<void> close({bool erase = false}) async {
    _closed = true;
    await _tail;
    try {
      if (!erase) await _drain();
    } finally {
      _stop();
      _pending.clear();
      _named.clear();
      if (erase && _file != null) {
        await _eraseFile();
      } else {
        await _storage?.close();
      }
    }
  }
}
