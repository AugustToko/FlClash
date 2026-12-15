import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/common.dart';

extension TrafficGrouping on TrafficDimension {
  String keyOf(TrackerInfo request) {
    switch (this) {
      case TrafficDimension.host:
        final host = request.metadata.host.trim().toLowerCase();
        return host.isEmpty ? request.metadata.destinationIP : host;
      case TrafficDimension.policy:
        final target = request.ruleMatch?.target;
        if (target != null && target.isNotEmpty) return target;
        final forced = request.metadata.specialProxy;
        if (forced.isNotEmpty) return forced;
        // Mihomo lists the leaf first and the outer policy last.
        return request.chains.lastOrNull ?? '';
      case TrafficDimension.process:
        return request.metadata.process;
    }
  }
}

extension TrafficValue on TrafficMetric {
  int valueOf(TrafficSnapshot sample) => switch (this) {
    TrafficMetric.total => sample.total,
    TrafficMetric.download => sample.download,
    TrafficMetric.upload => sample.upload,
    TrafficMetric.connections => sample.requests.length,
  };
}

typedef TrafficGroup = ({String key, TrafficSnapshot sample});

class TrafficSnapshot {
  static const limit = maxRequestsLength;

  final List<TrackerInfo> requests;
  final int upload;
  final int download;
  int get total => upload + download;

  TrafficSnapshot._(List<TrackerInfo> rows)
    : requests = List.unmodifiable(rows),
      upload = rows.fold(0, (sum, row) => sum + row.upload),
      download = rows.fold(0, (sum, row) => sum + row.download);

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

  double shareOf(TrafficSnapshot parent, TrafficMetric metric) {
    final whole = metric.valueOf(parent);
    return whole == 0 ? 0 : metric.valueOf(this) / whole;
  }
}
