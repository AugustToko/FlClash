import 'package:fl_clash/enum/enum.dart';

import 'common.dart';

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

class TrafficTotals {
  const TrafficTotals({required this.upload, required this.download});

  final int upload;
  final int download;
  int? get connections => null;
  int get total => upload + download;

  double shareOf(TrafficTotals parent, TrafficMetric metric) {
    final whole = metric.valueOf(parent);
    return whole == 0 ? 0 : metric.valueOf(this) / whole;
  }
}

extension TrafficValue on TrafficMetric {
  int valueOf(TrafficTotals totals) => switch (this) {
    TrafficMetric.total => totals.total,
    TrafficMetric.download => totals.download,
    TrafficMetric.upload => totals.upload,
    TrafficMetric.connections => totals.connections!,
  };
}

typedef TrafficKey = ({String host, String policy, String process});
typedef DailyTraffic = Map<TrafficKey?, RequestTraffic>;
typedef TrafficByDay = Map<int, DailyTraffic>;
typedef TrafficBreakdown = ({String? key, TrafficTotals totals});

const historyGroupLimit = 512;
const historyKeyLimit = 255;
const historyCursorLimit = 20000;

TrafficKey? trafficKeyOf(TrackerInfo? request) {
  if (request == null) return (host: '', policy: '', process: '');
  final host = TrafficDimension.host.keyOf(request);
  final policy = TrafficDimension.policy.keyOf(request);
  final process = TrafficDimension.process.keyOf(request);
  if (host.length > historyKeyLimit ||
      policy.length > historyKeyLimit ||
      process.length > historyKeyLimit) {
    return null;
  }
  return (host: host, policy: policy, process: process);
}

int trafficDate(DateTime date) =>
    date.year * 10000 + date.month * 100 + date.day;

int previousMonthStart(DateTime now) => now.month == 1
    ? (now.year - 1) * 10000 + 1201
    : now.year * 10000 + (now.month - 1) * 100 + 1;

extension TrafficRange on TrafficPeriod {
  ({int start, int end}) range(DateTime now) {
    final today = trafficDate(now);
    final first = today - now.day + 1;
    return switch (this) {
      TrafficPeriod.today => (start: today, end: today),
      TrafficPeriod.thisMonth => (start: first, end: today),
      TrafficPeriod.lastMonth => (
        start: previousMonthStart(now),
        end: trafficDate(DateTime.utc(now.year, now.month, 0)),
      ),
    };
  }
}

final class TrafficReport {
  const TrafficReport({
    required this.time,
    required this.totals,
    required this.groups,
  });

  final DateTime time;
  final TrafficTotals totals;
  final List<TrafficBreakdown> groups;
}
