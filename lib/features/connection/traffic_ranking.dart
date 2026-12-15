import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/models/traffic_history.dart';

typedef TrafficGroup = ({String key, TrafficSnapshot sample});

class TrafficSnapshot extends TrafficTotals {
  static const limit = maxRequestsLength;

  final List<TrackerInfo> requests;
  @override
  int get connections => requests.length;

  TrafficSnapshot._(List<TrackerInfo> rows)
    : requests = List.unmodifiable(rows),
      super(
        upload: rows.fold(0, (sum, row) => sum + row.upload),
        download: rows.fold(0, (sum, row) => sum + row.download),
      );

  factory TrafficSnapshot.capture(
    List<TrackerInfo> oldestFirst, {
    bool Function(TrackerInfo)? matches,
  }) {
    final seen = <String>{};
    final rows = <TrackerInfo>[];
    for (final row in oldestFirst.reversed) {
      if (!seen.add(row.id) || matches != null && !matches(row)) continue;
      rows.add(row);
      if (rows.length == limit) break;
    }
    return TrafficSnapshot._(rows);
  }

  List<TrafficGroup> rank(TrafficDimension dimension, TrafficMetric metric) {
    final buckets = <String, List<TrackerInfo>>{};
    for (final row in requests) {
      (buckets[dimension.keyOf(row)] ??= []).add(row);
    }
    return [
      for (final MapEntry(:key, :value) in buckets.entries)
        (key: key, sample: TrafficSnapshot._(value)),
    ]..sort((a, b) {
      final bySize = metric
          .valueOf(b.sample)
          .compareTo(metric.valueOf(a.sample));
      return bySize != 0 ? bySize : a.key.compareTo(b.key);
    });
  }
}
